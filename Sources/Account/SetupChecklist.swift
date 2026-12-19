import Foundation

/// #284 — first-week setup checklist: the decision layer.
///
/// The contract in `docs/SETUP-CHECKLIST-CONTRACT.md` splits this work into pure decisions and a
/// presentation layer. This file is the decision layer. It answers four questions and nothing else:
/// is this install enrolled, has the first-week window elapsed, what lifecycle state is showing, and
/// which of the four tasks are complete. It holds no view, no store and no clock of its own, so every
/// rule can be tested directly (SETUP-01 to SETUP-18).
///
/// Task completion is derived from the records the app already keeps (SETUP-07). Nothing here stores
/// a task boolean, and nothing here writes a commitment, a due date, a reminder or a household.
enum SetupChecklist {
    /// One namespaced `UserDefaults` record carries the lifecycle (contract §4.2). Task completion is
    /// never stored beside it.
    static let lifecycleKey = "setupChecklistLifecycle"

    /// Seven local calendar dates, inclusive of the launch date (SETUP-02). The checklist expires at
    /// the start of the eighth date.
    static let windowLengthInDays = 7
}

/// The persisted lifecycle record (SETUP-07, SETUP-15, contract §4.2).
///
/// It carries only lifecycle facts: whether the install is enrolled, when it was first used, the time
/// zone captured with that first use, the greatest wall-clock instant observed since, and the moment a
/// dismissal, automatic closure or expiry happened.
struct SetupChecklistLifecycle: Codable, Equatable, Sendable {
    /// SETUP-05: an existing install is recorded as `notEnrolled` rather than left absent, so a later
    /// launch cannot mistake missing metadata for a fresh install.
    enum Disposition: String, Codable, Equatable, Sendable {
        case enrolled
        case notEnrolled
    }

    var disposition: Disposition
    /// SETUP-04: immutable. No code path moves this value.
    var firstUseAt: Date
    /// SETUP-03: captured with the first use so a later device time-zone change cannot restart or
    /// extend the window.
    var timeZoneIdentifier: String
    /// SETUP-04: the greatest wall-clock instant observed. Effective time never moves backwards.
    var lastObservedAt: Date
    var dismissedAt: Date?
    var autoClosedAt: Date?
    var expiredAt: Date?

    init(
        disposition: Disposition,
        firstUseAt: Date,
        timeZoneIdentifier: String,
        lastObservedAt: Date,
        dismissedAt: Date? = nil,
        autoClosedAt: Date? = nil,
        expiredAt: Date? = nil
    ) {
        self.disposition = disposition
        self.firstUseAt = firstUseAt
        self.timeZoneIdentifier = timeZoneIdentifier
        self.lastObservedAt = lastObservedAt
        self.dismissedAt = dismissedAt
        self.autoClosedAt = autoClosedAt
        self.expiredAt = expiredAt
    }
}

/// Which lifecycle state the surface is in (contract §4.1). `reopened` is presentation only: it does
/// not change the first-use date, the expiry date or any closure fact.
enum SetupChecklistState: Equatable, Sendable {
    case notEnrolled
    case active
    case dismissed
    case autoClosed
    case expired
    case reopened
}

/// The four plain-language steps (contract §1).
enum SetupChecklistTask: String, CaseIterable, Equatable, Sendable {
    case addCommitments
    case setDueDays
    case dueMorningReminder
    case household
}

/// One task's derived state. `isApplicable` false means the task does not block closure (SETUP-13).
struct SetupChecklistTaskState: Equatable, Sendable {
    let task: SetupChecklistTask
    let isApplicable: Bool
    let isComplete: Bool
}

/// The commitment facts the checklist reads. A projection of `CommitmentRecord`, so the decision layer
/// stays testable without a model container.
struct SetupChecklistCommitment: Equatable, Sendable {
    let kind: CommitmentKind
    let dueDateISO: String?
    let activationDateISO: String?
    let recurrenceFrequencyRawValue: String?
    let recurrenceInterval: Int?
    let recurrenceAnchorISO: String?
    /// SETUP-08: a commitment with an effective end date in the past is ended, and an ended
    /// commitment no longer counts as one the person holds.
    let isEnded: Bool

    init(
        kind: CommitmentKind,
        dueDateISO: String?,
        activationDateISO: String? = nil,
        recurrenceFrequencyRawValue: String? = nil,
        recurrenceInterval: Int? = nil,
        recurrenceAnchorISO: String? = nil,
        isEnded: Bool = false
    ) {
        self.kind = kind
        self.dueDateISO = dueDateISO
        self.activationDateISO = activationDateISO
        self.recurrenceFrequencyRawValue = recurrenceFrequencyRawValue
        self.recurrenceInterval = recurrenceInterval
        self.recurrenceAnchorISO = recurrenceAnchorISO
        self.isEnded = isEnded
    }
}

/// Everything the checklist derives from, gathered by the caller from the existing stores and
/// preferences. No value here is checklist state.
struct SetupChecklistInputs: Equatable, Sendable {
    var commitments: [SetupChecklistCommitment]
    var dueMorningEnabled: Bool
    var dueMorningTime: LocalTimeOfDay?
    var notificationPermissionGranted: Bool
    /// SETUP-13: false until FIN-15 ships an approved household model.
    var householdAvailable: Bool
    /// SETUP-12: true only when a real household record exists and the current user is an authorised
    /// owner or admin of it.
    var householdOwnedByCurrentUser: Bool

    init(
        commitments: [SetupChecklistCommitment] = [],
        dueMorningEnabled: Bool = false,
        dueMorningTime: LocalTimeOfDay? = nil,
        notificationPermissionGranted: Bool = false,
        householdAvailable: Bool = false,
        householdOwnedByCurrentUser: Bool = false
    ) {
        self.commitments = commitments
        self.dueMorningEnabled = dueMorningEnabled
        self.dueMorningTime = dueMorningTime
        self.notificationPermissionGranted = notificationPermissionGranted
        self.householdAvailable = householdAvailable
        self.householdOwnedByCurrentUser = householdOwnedByCurrentUser
    }
}

// MARK: - Enrollment and the first-week window

extension SetupChecklist {
    /// SETUP-05: decides whether this launch enrols, and returns the lifecycle record to persist.
    ///
    /// An install that already carries a record keeps it, with `lastObservedAt` advanced and never
    /// moved backwards. An install with completed first-launch setup or with commitment data is
    /// recorded as `notEnrolled`, which covers a restore into a fresh install (contract §4.3). Only a
    /// genuinely empty install with setup unfinished enrols.
    static func enroll(
        existingLifecycle: SetupChecklistLifecycle?,
        hasCompletedFirstLaunchSetup: Bool,
        commitmentCount: Int,
        now: Date,
        timeZoneIdentifier: String
    ) -> SetupChecklistLifecycle {
        if var existing = existingLifecycle {
            existing.lastObservedAt = max(existing.lastObservedAt, now)
            return existing
        }

        let isExistingInstall = hasCompletedFirstLaunchSetup || commitmentCount > 0
        return SetupChecklistLifecycle(
            disposition: isExistingInstall ? .notEnrolled : .enrolled,
            firstUseAt: now,
            timeZoneIdentifier: timeZoneIdentifier,
            lastObservedAt: now
        )
    }

    /// SETUP-04: effective time never moves backwards, so a clock rollback cannot extend the window.
    /// A deliberate forward jump cannot be told apart from elapsed time on an offline device; that
    /// limitation is recorded in the contract rather than papered over here.
    static func effectiveNow(_ now: Date, lifecycle: SetupChecklistLifecycle) -> Date {
        max(now, lifecycle.lastObservedAt)
    }

    /// SETUP-02, SETUP-03: the civil date the checklist stops being automatic, evaluated in the time
    /// zone captured at first use. That is the start of the eighth local date.
    static func expiryDate(for lifecycle: SetupChecklistLifecycle) -> CivilDate? {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: lifecycle.timeZoneIdentifier) ?? .current

        let firstUseDay = calendar.dateComponents([.year, .month, .day], from: lifecycle.firstUseAt)
        guard let firstUseDate = calendar.date(from: firstUseDay),
              let expiry = calendar.date(
                byAdding: .day,
                value: windowLengthInDays,
                to: firstUseDate
              ) else {
            return nil
        }
        let expiryDay = calendar.dateComponents([.year, .month, .day], from: expiry)
        guard let year = expiryDay.year, let month = expiryDay.month, let day = expiryDay.day else {
            return nil
        }
        return try? CivilDate(year: year, month: month, day: day)
    }

    /// Whether the first-week window has elapsed by `now`, measured in the captured time zone.
    static func hasExpired(_ lifecycle: SetupChecklistLifecycle, now: Date) -> Bool {
        guard lifecycle.disposition == .enrolled else { return true }
        if lifecycle.expiredAt != nil { return true }
        guard let expiry = expiryDate(for: lifecycle) else { return false }

        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: lifecycle.timeZoneIdentifier) ?? .current
        let effective = effectiveNow(now, lifecycle: lifecycle)
        let todayParts = calendar.dateComponents([.year, .month, .day], from: effective)
        guard let year = todayParts.year, let month = todayParts.month, let day = todayParts.day,
              let today = try? CivilDate(year: year, month: month, day: day) else {
            return false
        }
        return today >= expiry
    }
}

// MARK: - Lifecycle state

extension SetupChecklist {
    /// SETUP-14 to SETUP-17: which state the surface is in. Closure is monotonic: once auto-closed or
    /// expired, the checklist never returns on its own.
    ///
    /// `isReopened` is the person's explicit request through the Commitments list-options entry, so it
    /// wins over a dismissal, an automatic closure or an expiry, and changes none of them.
    static func state(
        lifecycle: SetupChecklistLifecycle,
        now: Date,
        isReopened: Bool = false,
        inputs: SetupChecklistInputs = SetupChecklistInputs()
    ) -> SetupChecklistState {
        if lifecycle.disposition == .notEnrolled { return .notEnrolled }
        if isReopened { return .reopened }
        if lifecycle.autoClosedAt != nil { return .autoClosed }
        if hasExpired(lifecycle, now: now) { return .expired }
        if lifecycle.dismissedAt != nil { return .dismissed }
        if isComplete(taskStates(inputs: inputs)) {
            // SETUP-14: every applicable task is done, so this presentation closes itself. The caller
            // records `autoClosedAt`; the state is reported here so the surface can hide in the same
            // frame rather than waiting for the next launch.
            return .autoClosed
        }
        return .active
    }

    /// Whether the checklist is shown without the person asking for it. A reopened guide is shown
    /// because they asked, so the surface checks `state` for `.reopened` separately.
    static func isAutomaticallyVisible(_ state: SetupChecklistState) -> Bool {
        state == .active
    }
}

// MARK: - Derived task completion

extension SetupChecklist {
    /// SETUP-07, SETUP-08, SETUP-09, SETUP-10, SETUP-12, SETUP-13: every task's state, derived fresh
    /// from the records on each evaluation.
    static func taskStates(inputs: SetupChecklistInputs) -> [SetupChecklistTaskState] {
        let active = inputs.commitments.filter { !$0.isEnded }
        return [
            SetupChecklistTaskState(
                task: .addCommitments,
                isApplicable: true,
                isComplete: !active.isEmpty
            ),
            SetupChecklistTaskState(
                task: .setDueDays,
                isApplicable: true,
                // Due days cannot be set before there is a commitment to set them on.
                isComplete: !active.isEmpty && active.allSatisfy(isDueDayConfigured)
            ),
            SetupChecklistTaskState(
                task: .dueMorningReminder,
                isApplicable: true,
                isComplete: inputs.dueMorningEnabled
                    && inputs.dueMorningTime != nil
                    && inputs.notificationPermissionGranted
            ),
            SetupChecklistTaskState(
                task: .household,
                isApplicable: inputs.householdAvailable,
                isComplete: inputs.householdAvailable && inputs.householdOwnedByCurrentUser
            )
        ]
    }

    /// SETUP-14: closure looks only at applicable tasks, so an unavailable household never blocks it.
    static func isComplete(_ states: [SetupChecklistTaskState]) -> Bool {
        states.allSatisfy { !$0.isApplicable || $0.isComplete }
    }

    /// SETUP-09: a once-off commitment is configured when its due date parses. A recurring one is
    /// configured when its frequency and interval are valid and its first-due anchor parses, with the
    /// activation date also parsing when it is present. Paused commitments stay in scope because their
    /// schedule still exists; month-end clamping stays the recurrence engine's job.
    static func isDueDayConfigured(_ commitment: SetupChecklistCommitment) -> Bool {
        guard let dueDateISO = commitment.dueDateISO,
              (try? CivilDate(iso8601: dueDateISO)) != nil else {
            return false
        }

        if let activation = commitment.activationDateISO,
           (try? CivilDate(iso8601: activation)) == nil {
            return false
        }

        switch commitment.kind {
        case .onceOff:
            return true
        case .recurring:
            guard let frequency = commitment.recurrenceFrequencyRawValue,
                  RecurrenceFrequency(rawValue: frequency) != nil else {
                return false
            }
            if let interval = commitment.recurrenceInterval, interval < 1 {
                return false
            }
            if let anchor = commitment.recurrenceAnchorISO,
               (try? CivilDate(iso8601: anchor)) == nil {
                return false
            }
            return true
        }
    }

    /// SETUP-08: the task the person can act on next, in the contract's order, skipping the household
    /// row until it is applicable.
    static func nextIncompleteTask(_ states: [SetupChecklistTaskState]) -> SetupChecklistTask? {
        states.first { $0.isApplicable && !$0.isComplete }?.task
    }
}
