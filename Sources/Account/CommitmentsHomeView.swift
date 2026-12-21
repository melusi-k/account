import SwiftData
import SwiftUI
import UserNotifications

extension CommitmentSortPreference {
    var storageKey: String {
        switch self {
        case .alphabetical: return "alphabetical"
        case .dueDate: return "dueDate"
        case .recentlyAdded: return "recentlyAdded"
        }
    }

    init?(storageKey: String) {
        switch storageKey {
        case "alphabetical": self = .alphabetical
        case "dueDate": self = .dueDate
        case "recentlyAdded": self = .recentlyAdded
        default: return nil
        }
    }
}

/// The home surface: the active commitment list with grouping, search, filters,
/// sorting and its empty states (AC-005, AC-048; PRD-001 §4, §6).
struct CommitmentsHomeView: View {
    @Environment(\.modelContext) private var modelContext
    @Query private var commitments: [CommitmentRecord]
    @Query private var categories: [CategoryRecord]
    @Query private var pauses: [CommitmentPauseIntervalRecord]

    @AppStorage("listGroupingEnabled") private var groupingEnabled = true
    @AppStorage("listSortPreference") private var sortStorageKey = "alphabetical"
    @AppStorage("accountingDay") private var accountingDay = 1
    @AppStorage("primaryCurrencyCode") private var primaryCurrencyCode = ""
    /// #88: the hypothetical scenario sheet.
    @State private var showingScenario = false

    @State private var searchText = ""
    @State private var statusFilter: CommitmentStatusFilter = .active
    @State private var kindFilter: CommitmentKindFilter = .all
    @State private var categoryFilter: UUID? = nil
    @State private var showingAdd = false
    @State private var showingCategories = false
    @State private var captureOffers: [UUID: CommitmentCaptureOffer] = [:]
    /// #284: the setup checklist. `isReopened` is the person's explicit request from the list-options
    /// menu; it changes what is shown, never the lifecycle facts.
    @State private var checklistReopened = false
    @State private var checklistPresentation: SetupChecklistPresentation?
    @State private var notificationPermissionGranted = false
    @State private var showingReminderSettingsHint = false
    /// #285: the due line, read from the same model the weekly digest uses.
    @State private var dueThisWeek: DueThisWeekSummary?
    @State private var dueOccurrences: [DueOccurrence] = []

    /// #284: asks the root shell to open Settings at the existing due-morning reminder control.
    var onOpenReminderSettings: () -> Void = {}

    private var sortPreference: CommitmentSortPreference {
        CommitmentSortPreference(storageKey: sortStorageKey) ?? .alphabetical
    }

    private var sortBinding: Binding<CommitmentSortPreference> {
        Binding(
            get: { sortPreference },
            set: { sortStorageKey = $0.storageKey }
        )
    }

    private var allItems: [CommitmentListItem] {
        CommitmentListQueryEngine.makeItems(commitments: commitments, categories: categories)
    }

    private var query: CommitmentListQuery {
        CommitmentListQuery(
            searchText: searchText,
            categoryID: categoryFilter,
            kindFilter: kindFilter,
            statusFilter: statusFilter,
            groupingEnabled: groupingEnabled,
            sort: sortPreference
        )
    }

    private var visibleItems: [CommitmentListItem] {
        CommitmentListQueryEngine.filteredItems(allItems, query: query)
    }

    private var orderedCategories: [CategoryRecord] {
        // Starters in canonical order, then customs A to Z.
        categories.sorted { lhs, rhs in
            let lhsIndex = lhs.canonicalKey.flatMap { StarterCategories.order.firstIndex(of: $0) }
            let rhsIndex = rhs.canonicalKey.flatMap { StarterCategories.order.firstIndex(of: $0) }
            switch (lhsIndex, rhsIndex) {
            case let (l?, r?):
                if l != r { return l < r }
                return lhs.id.uuidString < rhs.id.uuidString
            case (_?, nil): return true
            case (nil, _?): return false
            case (nil, nil):
                let byName = lhs.name.compare(rhs.name, options: [.caseInsensitive])
                if byName != .orderedSame { return byName == .orderedAscending }
                return lhs.id.uuidString < rhs.id.uuidString
            }
        }
    }

    private var showsOverview: Bool {
        !commitments.isEmpty && !query.hasActiveFilters
    }

    private var overviewRefreshKey: String {
        let latest = commitments.map(\.updatedAt).max()?.timeIntervalSince1970 ?? 0
        return "\(commitments.count)|\(pauses.count)|\(latest)|\(accountingDay)"
    }

    var body: some View {
        List {
            if let dueThisWeek {
                DueThisWeekLine(summary: dueThisWeek, occurrences: dueOccurrences)
            }
            if let presentation = checklistPresentation, presentation.isVisible {
                SetupChecklistView(
                    tasks: presentation.tasks,
                    onAddCommitment: { showingAdd = true },
                    onOpenReminder: {
                        onOpenReminderSettings()
                    },
                    onDismiss: dismissChecklist
                )
            }
            if showsOverview {
                OverviewSectionView(refreshKey: overviewRefreshKey)
            }
            if groupingEnabled {
                ForEach(CommitmentListQueryEngine.grouped(visibleItems, categories: orderedCategories)) { group in
                    Section(group.name) {
                        ForEach(group.items) { item in
                            row(for: item)
                        }
                    }
                }
            } else {
                ForEach(visibleItems) { item in
                    row(for: item)
                }
            }
            // #284/#319: the empty states are rows in the list, not an overlay on it.
            //
            // They used to be a `.overlay` on the List, which drew them over whatever the list
            // already held. With no commitments the list still holds the setup checklist, so the two
            // occupied the same space and the empty state landed on top of the card: the title over
            // the household row, "Not now" on the same line as "No commitments yet", and the
            // description running through the card's bottom edge. A row cannot do that. The list
            // stacks it under the checklist at any text size, because that is what a list does.
            if commitments.isEmpty {
                emptyStateRow(
                    title: "No commitments yet",
                    systemImage: "checklist",
                    message: "Record a commitment and it will appear here.",
                    actionTitle: "Add commitment",
                    identifier: "CommitmentsEmptyState"
                ) {
                    showingAdd = true
                }
            } else if visibleItems.isEmpty, query.hasActiveFilters {
                emptyStateRow(
                    title: "No matching commitments",
                    systemImage: "magnifyingglass",
                    message: "Nothing matches the current search or filters.",
                    actionTitle: "Clear search and filters",
                    identifier: "CommitmentsFilteredEmptyState"
                ) {
                    searchText = ""
                    categoryFilter = nil
                    kindFilter = .all
                    statusFilter = .active
                }
            }
        }
        .navigationTitle("Commitments")
        .searchable(text: $searchText, prompt: "Search commitments")
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button {
                    showingAdd = true
                } label: {
                    Image(systemName: "plus")
                }
                .accessibilityLabel("Add commitment")
                .accessibilityIdentifier("AddCommitmentToolbar")
            }
            ToolbarItem(placement: .topBarLeading) {
                Menu {
                    Toggle("Group by category", isOn: $groupingEnabled)
                    Picker("Sort by", selection: sortBinding) {
                        Text("Alphabetical").tag(CommitmentSortPreference.alphabetical)
                        Text("Due date").tag(CommitmentSortPreference.dueDate)
                        Text("Recently added").tag(CommitmentSortPreference.recentlyAdded)
                    }
                    Picker("Status", selection: $statusFilter) {
                        Text("Active").tag(CommitmentStatusFilter.active)
                        Text("Ended").tag(CommitmentStatusFilter.ended)
                        Text("All").tag(CommitmentStatusFilter.all)
                    }
                    Picker("Type", selection: $kindFilter) {
                        Text("All types").tag(CommitmentKindFilter.all)
                        Text("Once-off").tag(CommitmentKindFilter.onceOff)
                        Text("Recurring").tag(CommitmentKindFilter.recurring)
                    }
                    Picker("Category", selection: $categoryFilter) {
                        Text("All categories").tag(UUID?.none)
                        ForEach(orderedCategories) { category in
                            Text(category.name).tag(UUID?.some(category.id))
                        }
                    }
                    Divider()
                    Button("Setup checklist") {
                        reopenChecklist()
                    }
                    .accessibilityIdentifier("SetupChecklistReopen")
                    Button("What would this cost?") {
                        showingScenario = true
                    }
                    .accessibilityIdentifier("AffordabilityScenario")
                    Button("Manage categories") {
                        showingCategories = true
                    }
                } label: {
                    Image(systemName: "line.3.horizontal.decrease.circle")
                }
                .accessibilityLabel("List options")
                .accessibilityIdentifier("CommitmentsListOptions")
            }
        }
        .sheet(isPresented: $showingAdd) {
            NavigationStack {
                CommitmentFormView(mode: .add)
            }
        }
        .sheet(isPresented: $showingCategories) {
            NavigationStack {
                CategoryManagementView()
            }
        }
        .sheet(isPresented: $showingScenario) {
            // #88: nothing here is saved. The sheet reads the period and states figures only.
            AffordabilityScenarioView(currencyCode: primaryCurrencyCode.isEmpty ? "ZAR" : primaryCurrencyCode)
        }
        .task {
            try? CommitmentManagement.seedStarterCategoriesIfNeeded(in: modelContext)
        }
        .task(id: captureRefreshKey) {
            refreshCaptureOffers()
        }
        .task {
            await refreshNotificationPermission()
            refreshChecklist()
            refreshDueLine()
        }
        .task(id: checklistRefreshKey) {
            refreshChecklist()
            refreshDueLine()
        }
    }

    // MARK: - Empty states

    /// One empty state, as a row.
    ///
    /// It carries an identifier so a test can ask where it actually is: the fault this replaced was a
    /// layout fault, and a layout fault needs a rectangle to check, not a string to look for.
    private func emptyStateRow(
        title: String,
        systemImage: String,
        message: String,
        actionTitle: String,
        identifier: String,
        action: @escaping () -> Void
    ) -> some View {
        VStack(spacing: 12) {
            Image(systemName: systemImage)
                .font(.largeTitle)
                .foregroundStyle(.secondary)
                .accessibilityHidden(true)
            Text(title)
                .font(.title3.weight(.semibold))
                .multilineTextAlignment(.center)
            Text(message)
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
            Button(actionTitle, action: action)
                .buttonStyle(.bordered)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 24)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier(identifier)
        .listRowBackground(Color.clear)
    }

    // MARK: - #284 setup checklist

    /// SETUP-14: changes made anywhere in the app reach the checklist without a return journey, because
    /// the derived state is recomputed whenever the records it reads change.
    private var checklistRefreshKey: String {
        let latest = commitments.map(\.updatedAt).max()?.timeIntervalSince1970 ?? 0
        let ended = commitments.filter { $0.effectiveEndDateISO != nil }.count
        return "\(commitments.count)|\(ended)|\(latest)|\(notificationPermissionGranted)|\(checklistReopened)"
    }

    /// The facts the checklist derives from. Nothing here is checklist state.
    private var checklistInputs: SetupChecklistInputs {
        let preferences = ReminderPreferences.load()
        return SetupChecklistInputs(
            commitments: commitments.map { record in
                SetupChecklistCommitment(
                    kind: CommitmentKind(rawValue: record.kindRawValue) ?? .onceOff,
                    dueDateISO: record.dueDateISO,
                    activationDateISO: record.activationDateISO,
                    recurrenceFrequencyRawValue: record.recurrenceFrequencyRawValue,
                    recurrenceInterval: record.recurrenceInterval,
                    recurrenceAnchorISO: record.recurrenceAnchorISO,
                    isEnded: isEnded(record)
                )
            },
            dueMorningEnabled: preferences.dueMorningEnabled,
            dueMorningTime: preferences.dueMorningTime,
            notificationPermissionGranted: notificationPermissionGranted,
            // SETUP-13: there is no household model yet, so the row is informational and cannot block
            // closure. This becomes true when FIN-15 ships its approved model.
            householdAvailable: false,
            householdOwnedByCurrentUser: false
        )
    }

    private func isEnded(_ record: CommitmentRecord) -> Bool {
        guard let iso = record.effectiveEndDateISO, let end = try? CivilDate(iso8601: iso) else {
            return false
        }
        let today = CivilDate.today()
        return end < today
    }

    private func refreshChecklist() {
        let record = SetupChecklistStore.enrollIfNeeded(
            hasCompletedFirstLaunchSetup: FirstLaunchSetup.hasCompletedSetup(),
            commitmentCount: commitments.count
        )
        let presentation = SetupChecklistStore.evaluate(
            lifecycle: record,
            isReopened: checklistReopened,
            inputs: checklistInputs
        )
        SetupChecklistStore.save(presentation.lifecycle)
        checklistPresentation = presentation
    }

    /// SETUP-15: "Not now" hides the panel. The guide stays reachable from the list-options menu.
    private func dismissChecklist() {
        guard let presentation = checklistPresentation else { return }
        let record = SetupChecklistStore.recordDismissal(presentation.lifecycle)
        SetupChecklistStore.save(record)
        checklistReopened = false
        checklistPresentation = SetupChecklistStore.evaluate(
            lifecycle: record,
            isReopened: false,
            inputs: checklistInputs
        )
    }

    /// SETUP-15, SETUP-17: the explicit reopen entry. It never restarts the first week.
    private func reopenChecklist() {
        checklistReopened = true
        refreshChecklist()
    }

    /// #285: the week's next due occurrence, or nil when there is nothing to say, in which case the
    /// line disappears rather than showing a zero.
    private func refreshDueLine() {
        let occurrences = (try? DueThisWeekReader.occurrences(
            in: modelContext,
            from: CivilDate.today(),
            accountingDay: accountingDay
        )) ?? []
        // #285: the line names the first occurrence, and tapping it opens every occurrence the window
        // holds, so the list is kept rather than only the summary.
        dueOccurrences = occurrences
        dueThisWeek = DueThisWeekReader.summary(from: occurrences)
    }

    /// SETUP-10: permission is read, never requested, from this surface.
    private func refreshNotificationPermission() async {
        let settings = await UNUserNotificationCenter.current().notificationSettings()
        notificationPermissionGranted = settings.authorizationStatus == .authorized
            || settings.authorizationStatus == .provisional
    }

    private func row(for item: CommitmentListItem) -> some View {
        HStack(spacing: 12) {
            NavigationLink(destination: CommitmentDetailView(commitmentID: item.id)) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(item.name)
                    Text(subtitle(for: item))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                .accessibilityElement(children: .combine)
            }
            if let offer = captureOffers[item.id] {
                CommitmentCaptureControl(offer: offer, onRecorded: refreshCaptureOffers)
            }
        }
    }

    /// #158: the row offers an answer only for an occurrence that has arrived and is still open, so
    /// the list of offers is rebuilt from the same ledger the detail uses whenever the records change.
    private var captureRefreshKey: String {
        let latest = commitments.map(\.updatedAt).max()?.timeIntervalSince1970 ?? 0
        return "\(commitments.count)|\(pauses.count)|\(latest)|\(accountingDay)"
    }

    private func refreshCaptureOffers() {
        captureOffers = (try? CommitmentCapture.offers(
            commitments: commitments,
            accountingDay: accountingDay,
            today: CivilDate.today(),
            in: modelContext
        )) ?? [:]
    }

    private func subtitle(for item: CommitmentListItem) -> String {
        var parts: [String] = []
        if item.isEnded {
            parts.append("Ended")
        } else if let timing = nextDueText(for: item) {
            parts.append(timing)
        }
        if let amount = item.amountCanonical, let currency = item.currencyCode {
            parts.append("\(currency) \(amount)")
        }
        if item.kind == .recurring, let frequency = item.frequency {
            parts.append(frequencyLabel(frequency))
        }
        return parts.joined(separator: " · ")
    }

    private func frequencyLabel(_ frequency: RecurrenceFrequency) -> String {
        switch frequency {
        case .weekly: return "Weekly"
        case .fortnightly: return "Fortnightly"
        case .monthly: return "Monthly"
        case .yearly: return "Yearly"
        }
    }

    private func nextDueText(for item: CommitmentListItem) -> String? {
        guard let record = commitments.first(where: { $0.id == item.id }) else { return nil }
        if record.kindRawValue == CommitmentKind.onceOff.rawValue {
            guard let due = item.dueDate else { return nil }
            return "Due \(format(due))"
        }
        let pauseValues: [PauseIntervalValue] = pauses
            .filter { $0.commitmentID == record.id }
            .compactMap { pause in
                guard let start = try? CivilDate(iso8601: pause.startDateISO) else { return nil }
                let end = pause.endDateISO.flatMap { try? CivilDate(iso8601: $0) }
                return try? PauseIntervalValue(id: pause.id, startDate: start, endDate: end)
            }
        guard let schedule = CommitmentManagement.scheduleValue(for: record, pauses: pauseValues) else {
            return nil
        }
        let today = CivilDate.today()
        guard var period = try? AccountingCalendarEngine.period(containing: today, accountingDay: accountingDay) else {
            return nil
        }
        for _ in 0..<4 {
            let dates = (try? CommitmentEligibilityEngine.eligibleOccurrenceDates(for: schedule, in: period)) ?? []
            if let next = dates.first(where: { $0 >= today }) {
                return "Next due \(format(next))"
            }
            guard let following = try? AccountingCalendarEngine.nextPeriod(after: period, accountingDay: accountingDay) else {
                return nil
            }
            period = following
        }
        return "No upcoming dates"
    }

    private func format(_ date: CivilDate) -> String {
        date.dateForPicker().formatted(date: .abbreviated, time: .omitted)
    }
}
