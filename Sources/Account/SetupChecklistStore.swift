import Foundation

/// #284 — carries the checklist lifecycle to and from storage, and evaluates the surface's state.
///
/// The rules stay in `SetupChecklist`; this type only reads the record, hands the decision layer the
/// facts it needs, and writes back the lifecycle facts that changed. Task completion is never written:
/// it is derived on every evaluation (SETUP-07).
enum SetupChecklistStore {
    static func load(from defaults: UserDefaults = .standard) -> SetupChecklistLifecycle? {
        guard let data = defaults.data(forKey: SetupChecklist.lifecycleKey) else { return nil }
        return try? JSONDecoder().decode(SetupChecklistLifecycle.self, from: data)
    }

    static func save(_ lifecycle: SetupChecklistLifecycle, to defaults: UserDefaults = .standard) {
        guard let data = try? JSONEncoder().encode(lifecycle) else { return }
        defaults.set(data, forKey: SetupChecklist.lifecycleKey)
    }

    /// SETUP-01, SETUP-05: records the first successful launch, or records that this install is an
    /// existing one, and returns the record the surface should read.
    @discardableResult
    static func enrollIfNeeded(
        hasCompletedFirstLaunchSetup: Bool,
        commitmentCount: Int,
        now: Date = .now,
        timeZoneIdentifier: String = TimeZone.current.identifier,
        defaults: UserDefaults = .standard
    ) -> SetupChecklistLifecycle {
        let record = SetupChecklist.enroll(
            existingLifecycle: load(from: defaults),
            hasCompletedFirstLaunchSetup: hasCompletedFirstLaunchSetup,
            commitmentCount: commitmentCount,
            now: now,
            timeZoneIdentifier: timeZoneIdentifier
        )
        save(record, to: defaults)
        return record
    }

    /// SETUP-15: "Not now". Hides the checklist without completing anything and without touching the
    /// first-use date.
    static func recordDismissal(
        _ lifecycle: SetupChecklistLifecycle,
        now: Date = .now
    ) -> SetupChecklistLifecycle {
        var updated = lifecycle
        updated.lastObservedAt = max(updated.lastObservedAt, now)
        if updated.dismissedAt == nil { updated.dismissedAt = now }
        return updated
    }

    /// SETUP-14: every applicable task is complete, so the presentation closes itself for good.
    static func recordAutoClose(
        _ lifecycle: SetupChecklistLifecycle,
        now: Date = .now
    ) -> SetupChecklistLifecycle {
        var updated = lifecycle
        updated.lastObservedAt = max(updated.lastObservedAt, now)
        if updated.autoClosedAt == nil { updated.autoClosedAt = now }
        return updated
    }

    /// SETUP-16: the first week elapsed, so the automatic panel stops appearing.
    static func recordExpiry(
        _ lifecycle: SetupChecklistLifecycle,
        now: Date = .now
    ) -> SetupChecklistLifecycle {
        var updated = lifecycle
        updated.lastObservedAt = max(updated.lastObservedAt, now)
        if updated.expiredAt == nil { updated.expiredAt = now }
        return updated
    }
}

extension SetupChecklistStore {
    /// UI tests share one installed app and its defaults, so a launch can ask for a known cohort. This
    /// writes the same lifecycle record a real first launch writes; it changes no rule.
    static func prepareForUITestsIfRequested(
        arguments: [String] = ProcessInfo.processInfo.arguments,
        defaults: UserDefaults = .standard
    ) {
        // Debug builds only: this writes a lifecycle record a real first launch would have written, and
        // a shipping binary must not be able to be told to. The rest of the UI-test hooks in this app
        // (the CSV capture fixture, the app-lock stubs, the notification stub) are fenced the same way.
        #if DEBUG
        let disposition: SetupChecklistLifecycle.Disposition
        if arguments.contains("-uiTestSetupChecklistFresh") {
            disposition = .enrolled
        } else if arguments.contains("-uiTestSetupChecklistExisting") {
            disposition = .notEnrolled
        } else {
            return
        }
        defaults.removeObject(forKey: SetupChecklist.lifecycleKey)
        let now = Date()
        save(
            SetupChecklistLifecycle(
                disposition: disposition,
                firstUseAt: now,
                timeZoneIdentifier: TimeZone.current.identifier,
                lastObservedAt: now
            ),
            to: defaults
        )
        #endif
    }
}

/// The state to show and the lifecycle record that goes with it.
struct SetupChecklistPresentation: Equatable, Sendable {
    let state: SetupChecklistState
    let lifecycle: SetupChecklistLifecycle
    let tasks: [SetupChecklistTaskState]

    /// Whether the panel is on screen. An explicit reopen shows it whatever the lifecycle says, because
    /// the person asked for it (SETUP-15, SETUP-17).
    var isVisible: Bool {
        state == .active || state == .reopened
    }
}

extension SetupChecklistStore {
    /// SETUP-14 to SETUP-17: evaluates the surface, recording the closure or expiry fact the first time
    /// it applies so the checklist never reappears on its own.
    ///
    /// `isReopened` is the person's explicit request through the Commitments menu. It changes what is
    /// shown, never the dates or the closure facts.
    static func evaluate(
        lifecycle: SetupChecklistLifecycle,
        now: Date = .now,
        isReopened: Bool,
        inputs: SetupChecklistInputs
    ) -> SetupChecklistPresentation {
        let tasks = SetupChecklist.taskStates(inputs: inputs)
        var record = lifecycle
        record.lastObservedAt = max(record.lastObservedAt, now)

        let state = SetupChecklist.state(
            lifecycle: record,
            now: now,
            isReopened: isReopened,
            inputs: inputs
        )

        switch state {
        case .autoClosed where record.autoClosedAt == nil:
            record = recordAutoClose(record, now: now)
        case .expired where record.expiredAt == nil:
            record = recordExpiry(record, now: now)
        default:
            break
        }

        return SetupChecklistPresentation(state: state, lifecycle: record, tasks: tasks)
    }
}
