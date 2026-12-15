import SwiftData
import SwiftUI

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

    @State private var searchText = ""
    @State private var statusFilter: CommitmentStatusFilter = .active
    @State private var kindFilter: CommitmentKindFilter = .all
    @State private var categoryFilter: UUID? = nil
    @State private var showingAdd = false
    @State private var showingCategories = false
    @State private var captureOffers: [UUID: CommitmentCaptureOffer] = [:]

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
                    Button("Manage categories") {
                        showingCategories = true
                    }
                } label: {
                    Image(systemName: "line.3.horizontal.decrease.circle")
                }
                .accessibilityLabel("List options")
            }
        }
        .overlay {
            if commitments.isEmpty {
                ContentUnavailableView {
                    Label("No commitments yet", systemImage: "checklist")
                } description: {
                    Text("Record a commitment and it will appear here.")
                } actions: {
                    Button("Add commitment") {
                        showingAdd = true
                    }
                }
            } else if visibleItems.isEmpty, query.hasActiveFilters {
                ContentUnavailableView {
                    Label("No matching commitments", systemImage: "magnifyingglass")
                } description: {
                    Text("Nothing matches the current search or filters.")
                } actions: {
                    Button("Clear search and filters") {
                        searchText = ""
                        categoryFilter = nil
                        kindFilter = .all
                        statusFilter = .active
                    }
                }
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
        .task {
            try? CommitmentManagement.seedStarterCategoriesIfNeeded(in: modelContext)
        }
        .task(id: captureRefreshKey) {
            refreshCaptureOffers()
        }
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
