import SwiftUI

/// Settings tab (Decision 101). Holds the accounting-day preference that drives the
/// monthly period boundaries, the primary display currency (Decision 21): it
/// defaults from the device region on first launch and can be changed at any time —
/// and the local reminders (BL-06, Decisions 24–26, 90). Conversion of totals into
/// the primary currency arrives with the Stage 4 currency work; amounts are always
/// stored in their own currency.
/// Where the Settings tab can be opened straight to. The root view owns the path so a notice elsewhere in
/// the app can land on a screen rather than on the list (#437).
enum SettingsRoute: Hashable {
    case backupAndRestore
}

struct SettingsView: View {
    @AppStorage("accountingDay") private var accountingDay = 1
    @AppStorage("primaryCurrencyCode") private var primaryCurrencyCode = ""
    @AppStorage(ReminderPreferences.monthEndEnabledKey) private var monthEndEnabled = true
    @AppStorage(ReminderPreferences.monthEndTimeKey) private var monthEndTime = ""
    @AppStorage(ReminderPreferences.midMonthNudgeEnabledKey) private var midMonthNudgeEnabled = false
    @AppStorage(ReminderPreferences.dueMorningEnabledKey) private var dueMorningEnabled = false
    @AppStorage(ReminderPreferences.dueMorningTimeKey) private var dueMorningTime = ""
    @AppStorage(ReminderPreferences.weeklyDigestEnabledKey) private var weeklyDigestEnabled = false
    @AppStorage(ReminderPreferences.weeklyDigestTimeKey) private var weeklyDigestTime = ""
    @AppStorage(ReminderPreferences.weeklyDigestWeekdayKey) private var weeklyDigestWeekday = 1
    /// #197: turns on the walkthrough's timing signposts. Off unless someone asks for them, and
    /// reachable from inside the app because a sideloaded build cannot be given a launch argument.
    @AppStorage(WalkthroughSignposts.defaultsKey) private var walkthroughSignposts = false

    @Environment(AppLockCoordinator.self) private var appLock
    @Environment(\.modelContext) private var modelContext
    /// #383: the row's own value. It has to be state rather than a read straight from the defaults,
    /// because writing a preference that no @AppStorage watches does not redraw the row: the switch
    /// would keep showing its old value after a tap.
    @State private var hideNames = HideNamesSetting()
    @AppStorage(AppLockPreferences.enabledKey) private var appLockEnabled = false
    @AppStorage(AppLockTimeout.storageKey) private var appLockTimeout = AppLockTimeout.immediately.rawValue
    @State private var showingLockUnavailable = false

    @State private var liveActivitiesEnabled = LiveActivityPreferences.isEnabled(in: .standard)
    @State private var liveActivitiesAvailable = true
    @State private var showingLiveActivityInfo = false

    @State private var permissionState: NotificationPermissionState = .notDetermined

    private let scheduler = ReminderEnvironment.makeScheduler()

    private var deviceRegionCurrency: String? {
        FirstLaunchSetup.deviceRegionCurrency()
    }

    /// The reminder time picker shows the stored time, or 18:00 as a starting
    /// position when none is stored yet; the value is only stored once the user
    /// picks it (Decision 24: no universal default time is imposed).
    private var reminderTimeBinding: Binding<Date> {
        Binding(
            get: { ReminderTimePicker.displayDate(for: monthEndTime) },
            set: { monthEndTime = ReminderTimePicker.canonicalString(for: $0) }
        )
    }

    /// #158: the due-morning reminder keeps its own time. Turning it on with no time stored yet
    /// stores the morning the picker already shows, so the reminder is never silently unscheduled
    /// by a switch that looks on.
    private var dueMorningTimeBinding: Binding<Date> {
        Binding(
            get: { ReminderTimePicker.displayDate(for: dueMorningTime, defaultHour: 8) },
            set: { dueMorningTime = ReminderTimePicker.canonicalString(for: $0) }
        )
    }

    private var dueMorningToggleBinding: Binding<Bool> {
        Binding(
            get: { dueMorningEnabled },
            set: { newValue in
                dueMorningEnabled = newValue
                if newValue, dueMorningTime.isEmpty {
                    dueMorningTime = "08:00"
                }
            }
        )
    }

    /// #159: the weekly digest keeps its own time and weekday. Turning it on with no time stored
    /// yet stores the morning the picker already shows, so it is never silently unscheduled.
    private var weeklyDigestTimeBinding: Binding<Date> {
        Binding(
            get: { ReminderTimePicker.displayDate(for: weeklyDigestTime, defaultHour: 7) },
            set: { weeklyDigestTime = ReminderTimePicker.canonicalString(for: $0) }
        )
    }

    private var weeklyDigestToggleBinding: Binding<Bool> {
        Binding(
            get: { weeklyDigestEnabled },
            set: { newValue in
                weeklyDigestEnabled = newValue
                if newValue, weeklyDigestTime.isEmpty {
                    weeklyDigestTime = "07:30"
                }
            }
        )
    }

    /// Monday first, matching the numbering the digest rules use (Monday 1 ... Sunday 7).
    private static let weekdayNames = [
        "Monday", "Tuesday", "Wednesday", "Thursday", "Friday", "Saturday", "Sunday"
    ]

    /// #383: names on the lock screen. The stored value is an override, so the answer follows app
    /// lock until the person chooses for themselves; the toggle writes that choice.
    private var hidesNamesBinding: Binding<Bool> {
        Binding(
            get: { hideNames.value },
            set: { newValue in
                hideNames.set(newValue)
                // The snapshot carries the answer to the widget and the Watch, and reminders are
                // rebuilt from it, so both are refreshed now rather than at the next launch.
                republishLockScreenSurfaces()
            }
        )
    }

    /// Pushes the current lock-screen answer to the places that show it without the app in front:
    /// the snapshot the widget and the Watch read, and the pending reminder set.
    private func republishLockScreenSurfaces() {
        let day = UserDefaults.standard.object(forKey: "accountingDay") as? Int ?? 1
        SharedSnapshotPublisher.publish(in: modelContext, accountingDay: day)
        resyncReminders()
    }

    private var appLockBinding: Binding<Bool> {
        Binding(
            get: { appLockEnabled },
            set: { newValue in
                if newValue {
                    if appLock.canEnable {
                        appLockEnabled = true
                    } else {
                        showingLockUnavailable = true
                        return
                    }
                } else {
                    appLockEnabled = false
                }
                // The lock-screen answer follows app lock until it is chosen, so switching the lock
                // on or off changes what the widget, the Watch and the pending reminders may show.
                // Both are refreshed here rather than at the next publish (#383).
                republishLockScreenSurfaces()
            }
        )
    }

    /// The toggle routes through the coordinator so switching off ends the current activity at
    /// once and switching on restarts it for a live session (Decisions 70, 71, 95).
    private var liveActivityBinding: Binding<Bool> {
        Binding(
            get: { liveActivitiesEnabled },
            set: { newValue in
                liveActivitiesEnabled = newValue
                let session = currentLiveActivitySession()
                LiveActivityEnvironment.coordinator.preferenceChanged(
                    enabled: newValue,
                    sessionID: session?.id,
                    content: session?.content
                )
            }
        )
    }

    private func currentLiveActivitySession() -> (id: UUID, content: LiveActivityContent)? {
        guard let overview = try? MonthlyAccountStore.currentPeriodOverview(
            accountingDay: accountingDay,
            in: modelContext
        ), let id = overview.workingAccountID else { return nil }
        return (
            id,
            LiveActivityContent(
                periodLabel: overview.label,
                status: .inProgress,
                answered: overview.answeredCount,
                total: overview.entryCount
            )
        )
    }

    var body: some View {
        Form {
            Section {
                Picker("Accounting day", selection: $accountingDay) {
                    ForEach(1...31, id: \.self) { day in
                        Text("\(day)").tag(day)
                    }
                }
            } footer: {
                Text("Each accounting period runs from this day to the day before it next month. Changing it takes effect from the next period; the current period stays as it is.")
            }
            Section {
                Picker("Primary display currency", selection: $primaryCurrencyCode) {
                    if let device = deviceRegionCurrency {
                        Text("Device region (\(device))").tag("")
                    } else {
                        Text("Not set").tag("")
                    }
                    ForEach(CurrencyPrecision.supportedCodes, id: \.self) { code in
                        Text(code).tag(code)
                    }
                }
            } footer: {
                Text("New commitments default to this currency. Totals converted into this currency arrive with the later currency stage; every amount stays stored in its own currency.")
            }
            Section {
                Toggle("Month-end reminder", isOn: $monthEndEnabled)
                if monthEndEnabled {
                    DatePicker(
                        "Reminder time",
                        selection: reminderTimeBinding,
                        displayedComponents: .hourAndMinute
                    )
                    reminderStatus
                }
                Toggle("Mid-month nudge", isOn: $midMonthNudgeEnabled)
                Toggle("Reminder on the morning it is due", isOn: dueMorningToggleBinding)
                if dueMorningEnabled {
                    DatePicker(
                        "Due reminder time",
                        selection: dueMorningTimeBinding,
                        displayedComponents: .hourAndMinute
                    )
                }
                Toggle("Weekly summary", isOn: weeklyDigestToggleBinding)
                if weeklyDigestEnabled {
                    Picker("Day", selection: $weeklyDigestWeekday) {
                        ForEach(1...7, id: \.self) { day in
                            Text(Self.weekdayNames[day - 1]).tag(day)
                        }
                    }
                    DatePicker(
                        "Weekly summary time",
                        selection: weeklyDigestTimeBinding,
                        displayedComponents: .hourAndMinute
                    )
                }
            } header: {
                Text("Reminders")
            } footer: {
                Text("The month-end reminder arrives on the last day of the accounting month, only for a month that has commitments. The optional mid-month nudge asks once, halfway through the month. The due reminder arrives on the morning an occurrence is due, only when that occurrence is still open: a paused, skipped or already paid one is not reminded. The weekly summary says what is due in the next seven days, what is behind and what income is still unallocated, and sends nothing on a week with none of those. No notification is ever scheduled without your explicit turn-on.")
            }
            Section {
                Toggle("Live Activities", isOn: liveActivityBinding)
                Button {
                    showingLiveActivityInfo = true
                } label: {
                    LiveActivityPreview()
                }
                .buttonStyle(.plain)
            } header: {
                Text("Live Activities")
            } footer: {
                if liveActivitiesAvailable {
                    Text("While you work through a monthly account, the Lock Screen can show its period, status and progress count. Never amounts or notes.")
                } else {
                    Text("Live Activities are off for account in iOS Settings, so nothing appears on the Lock Screen. Monthly accounting in the app is unaffected.")
                }
            }
            Section {
                NavigationLink("Financial categories") {
                    FinancialCategoriesView()
                }
                NavigationLink("Income") {
                    IncomeView()
                }
                NavigationLink("Budget") {
                    BudgetView()
                }
                NavigationLink("Accounts") {
                    AccountsView()
                }
                NavigationLink("Transactions") {
                    TransactionsView()
                }
                NavigationLink("Savings goals") {
                    SavingsGoalsView()
                }
            } header: {
                Text("Money")
            } footer: {
                Text("Categories label spending, income and savings for budgets and transactions. Transactions is the register of money that actually moved: income, expenses, refunds and transfers, recorded by hand with no bank connection. Archiving keeps a category's past labels and reporting; a category that has been used can be archived but not deleted.")
            }
            Section {
                NavigationLink("Backup and restore", value: SettingsRoute.backupAndRestore)
            } footer: {
                Text("A backup is a file you control. Save it and open it with the Files app; iCloud Drive is used when it is available.")
            }
            Section {
                Toggle("App lock", isOn: appLockBinding)
                if appLockEnabled {
                    Picker("Lock after", selection: $appLockTimeout) {
                        ForEach(AppLockTimeout.allCases) { option in
                            Text(option.label).tag(option.rawValue)
                        }
                    }
                }
                // #383: the widget, the Live Activity and reminders can be seen without unlocking
                // the phone, so the names in them are a separate choice from the app lock itself.
                Toggle("Hide names on lock screen", isOn: hidesNamesBinding)
                    .onAppear { hideNames.syncFromPreferences() }
                    .onChange(of: appLockEnabled) { _, _ in hideNames.syncFromPreferences() }
            } header: {
                Text("Privacy")
            } footer: {
                Text("account always hides its contents in the app switcher. App lock also asks for Face ID, Touch ID or your device passcode when you come back after the selected time, and when the app starts. Hide names on lock screen keeps commitment names and amounts out of widgets and reminders while the phone is locked; it is on by default while app lock is on.")
            }
            Section {
                Toggle("Log walkthrough timings", isOn: $walkthroughSignposts)
                // Always reachable, not only while logging is on: a person has to be able to see
                // that nothing has been recorded without turning recording on just to look.
                NavigationLink("Walkthrough timings") {
                    WalkthroughTimingsView()
                }
            } header: {
                Text("Diagnostics")
            } footer: {
                Text("Off by default. When it is on, answering an entry records how long each step took, both in the system log and in a file this screen can hand out, so a slow walkthrough can be diagnosed from the device that showed it. It changes nothing about what the app does, and it records no amounts, names or notes.")
            }
        }
        .navigationTitle("Settings")
        .alert("App lock is unavailable", isPresented: $showingLockUnavailable) {
            Button("OK", role: .cancel) {}
        } message: {
            Text("Set a device passcode in iOS Settings first. account uses your device passcode or biometrics and never has a passcode of its own.")
        }
        .onChange(of: weeklyDigestEnabled) { _, _ in resyncReminders() }
        .onChange(of: weeklyDigestTime) { _, _ in resyncReminders() }
        .onChange(of: weeklyDigestWeekday) { _, _ in resyncReminders() }
        .task {
            permissionState = await scheduler.authorizationState()
            liveActivitiesAvailable = ActivityKitLiveActivityDriver().isAvailable
        }
        .sheet(isPresented: $showingLiveActivityInfo) {
            LiveActivityInfoView()
        }
        .onChange(of: walkthroughSignposts) { _, isOn in
            // The stop line is written with the flag already off, so it is written unconditionally:
            // it is the one line that has to survive the flag going off, or a file could end in the
            // middle of a session with nothing to say it stopped.
            WalkthroughTimingsLog.mark(
                isOn ? WalkthroughSignposts.Marker.loggingEnabled : WalkthroughSignposts.Marker.loggingDisabled,
                enabled: true
            )
            // #197: the first publish happened at launch, before this switch could be on. Its number
            // is written now, so a device run carries both the cold cost and the warm ones.
            if isOn { WalkthroughSignposts.flushFirstPublishIfNeeded() }
            // #197: the stall probe runs only while the diagnostic flag is on, so turning logging off
            // stops measuring as well as writing.
            if isOn {
                MainThreadStallProbe.startIfEnabled()
            } else {
                MainThreadStallProbe.stop()
            }
        }
    }

    /// #159: turning the digest on, or moving its day or time, rebuilds the pending set at once
    /// rather than waiting for the next launch.
    private func resyncReminders() {
        Task {
            await ReminderCoordinator.synchronizeReminders(
                in: modelContext,
                scheduler: scheduler
            )
        }
    }

    @ViewBuilder
    private var reminderStatus: some View {
        switch permissionState {
        case .granted:
            Text("Reminders are on.")
                .foregroundStyle(.secondary)
        case .notDetermined:
            Text("iOS asks for notification permission only after you turn reminders on here.")
                .foregroundStyle(.secondary)
            Button("Turn on reminders") {
                Task {
                    permissionState = await scheduler.requestAuthorization()
                }
            }
        case .denied:
            Text("Reminders are unavailable because notifications are off for account. Turn them on in iOS Settings to receive the month-end reminder.")
                .foregroundStyle(.secondary)
            Button("Open iOS Settings") {
                if let url = URL(string: UIApplication.openSettingsURLString) {
                    UIApplication.shared.open(url)
                }
            }
        }
    }
}

/// Shared conversion between the stored canonical reminder time and the Date value
/// a picker edits (BL-06). Date is only a picker transport here; the stored value
/// stays a wall-clock time with no time-zone policy.
enum ReminderTimePicker {
    static func displayDate(for canonical: String, defaultHour: Int = 18) -> Date {
        let time = LocalTimeOfDay(canonical: canonical) ?? (try? LocalTimeOfDay(hour: defaultHour, minute: 0))
        var components = DateComponents()
        components.year = 2000
        components.month = 1
        components.day = 1
        components.hour = time?.hour ?? defaultHour
        components.minute = time?.minute ?? 0
        return Calendar.current.date(from: components) ?? Date(timeIntervalSince1970: 0)
    }

    static func canonicalString(for date: Date) -> String {
        let components = Calendar.current.dateComponents([.hour, .minute], from: date)
        let hour = components.hour ?? 18
        let minute = components.minute ?? 0
        return String(format: "%02d:%02d", hour, minute)
    }
}

#Preview {
    NavigationStack {
        SettingsView()
    }
}
