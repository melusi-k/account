import SwiftData
import SwiftUI

/// FIN-03 (issue #78): the income screen, reached from Settings. Three things live here, and the
/// screen keeps them visibly apart: where income is expected from (sources), what is expected
/// (events), and what actually arrived (receipts). An expected amount is shown as an expectation
/// and never added to received money, so a month can never look better than the bank does.
struct IncomeView: View {
    @Environment(\.modelContext) private var modelContext
    @AppStorage("accountingDay") private var accountingDay = 1
    @AppStorage("primaryCurrencyCode") private var primaryCurrencyCode = ""

    @Query(sort: [SortDescriptor(\IncomeSourceRecord.name)])
    private var sources: [IncomeSourceRecord]
    @Query(sort: [SortDescriptor(\ExpectedIncomeEventRecord.expectedDateISO)])
    private var events: [ExpectedIncomeEventRecord]
    @Query(sort: [SortDescriptor(\TransactionRecord.dateISO)])
    private var transactions: [TransactionRecord]

    @State private var showingSourceForm = false
    @State private var editingSource: IncomeSourceRecord?
    @State private var showingEventForm = false
    @State private var receiptForEvent: ExpectedIncomeEventRecord?
    @State private var showingUnlinkedReceipt = false
    @State private var editingEvent: ExpectedIncomeEventRecord?
    @State private var receiptToEdit: TransactionRecord?
    @State private var errorMessage: String?

    var body: some View {
        List {
            periodSection
            sourcesSection
            expectedSection
            receivedSection
        }
        .navigationTitle("Income")
        .navigationBarTitleDisplayMode(.inline)
        .onAppear {
            // An active source's own schedule is what the period expects, so the rows are brought
            // up to date when the screen opens. Nothing here is money and nothing is guessed: the
            // expectations carry the source's own amount, and a paused or ended source has no
            // next date to schedule from.
            guard let period = currentPeriod else { return }
            try? IncomeManagement.materialiseExpectations(
                for: period,
                accountingDay: accountingDay,
                in: modelContext
            )
        }
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Menu {
                    Button("Add income source") {
                        editingSource = nil
                        showingSourceForm = true
                    }
                    Button("Add expected receipt") {
                        showingEventForm = true
                    }
                    Button("Record income received") {
                        showingUnlinkedReceipt = true
                    }
                } label: {
                    Image(systemName: "plus")
                }
            }
        }
        .sheet(isPresented: $showingSourceForm) {
            IncomeSourceForm(source: editingSource, defaultCurrencyCode: preferredCurrency) { message in
                errorMessage = message
            }
        }
        .sheet(isPresented: $showingEventForm) {
            ExpectedIncomeEventForm(event: nil, defaultCurrencyCode: preferredCurrency) { message in
                errorMessage = message
            }
        }
        .sheet(item: $editingEvent) { event in
            ExpectedIncomeEventForm(event: event, defaultCurrencyCode: preferredCurrency) { message in
                errorMessage = message
            }
        }
        .sheet(item: $receiptForEvent) { event in
            IncomeReceiptForm(receipt: nil, event: event, defaultCurrencyCode: preferredCurrency) { message in
                errorMessage = message
            }
        }
        .sheet(isPresented: $showingUnlinkedReceipt) {
            IncomeReceiptForm(receipt: nil, event: nil, defaultCurrencyCode: preferredCurrency) { message in
                errorMessage = message
            }
        }
        .sheet(item: $receiptToEdit) { receipt in
            IncomeReceiptForm(receipt: receipt, event: nil, defaultCurrencyCode: preferredCurrency) { message in
                errorMessage = message
            }
        }
        .alert("Income", isPresented: showingError) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(errorMessage ?? "")
        }
    }

    // MARK: Sections

    @ViewBuilder
    private var periodSection: some View {
        if let period = currentPeriod {
            Section {
                LabeledContent("Period", value: "\(period.startDate.iso8601) to \(period.endDate.iso8601)")
                ForEach(expectedTotals.sorted(by: { $0.key < $1.key }), id: \.key) { code, expected in
                    LabeledContent("Expected (\(code))", value: money(expected, code))
                }
                ForEach(receivedTotals.sorted(by: { $0.key < $1.key }), id: \.key) { code, received in
                    LabeledContent("Received (\(code))", value: money(received, code))
                }
                if expectedTotals.isEmpty {
                    Text("Nothing is expected in this period yet.")
                        .foregroundStyle(.secondary)
                }
            } header: {
                Text("This period")
            } footer: {
                Text("Expected money is what you are waiting for. Received money is what actually arrived. The two are never added together: only received money counts as income.")
            }
        }
    }

    @ViewBuilder
    private var sourcesSection: some View {
        Section {
            if sources.isEmpty {
                Text("No income sources yet.")
                    .foregroundStyle(.secondary)
            }
            ForEach(sources) { source in
                sourceRow(source)
            }
        } header: {
            Text("Sources")
        } footer: {
            Text("A paused source keeps its history and stops producing expectations. Ending a source never deletes what already happened.")
        }
    }

    @ViewBuilder
    private var expectedSection: some View {
        Section {
            let rows = eventsInCurrentPeriod
            if rows.isEmpty {
                Text("Nothing expected in this period.")
                    .foregroundStyle(.secondary)
            }
            ForEach(rows) { event in
                eventRow(event)
            }
        } header: {
            Text("Expected")
        } footer: {
            Text("A late receipt is still a receipt. A missed expectation stays visible as a missed expectation: it is not quietly deleted, because the gap is the information.")
        }
    }

    @ViewBuilder
    private var receivedSection: some View {
        Section {
            let rows = receiptsInCurrentPeriod
            if rows.isEmpty {
                Text("No income received in this period.")
                    .foregroundStyle(.secondary)
            }
            ForEach(rows) { receipt in
                receiptRow(receipt)
            }
        } header: {
            Text("Received")
        }
    }

    // MARK: Rows

    private func sourceRow(_ source: IncomeSourceRecord) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack {
                Text(source.name)
                Spacer()
                Text(sourceStatus(source))
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            HStack(spacing: 6) {
                if let amount = source.expectedAmount {
                    Text(money(amount.decimalValue, amount.currencyCode))
                } else {
                    Text("Amount varies")
                }
                Text(frequencyLabel(source.frequency))
                if let next = source.nextExpectedDateISO {
                    Text("next \(next)")
                }
            }
            .font(.caption)
            .foregroundStyle(.secondary)
        }
        .contentShape(Rectangle())
        .onTapGesture {
            editingSource = source
            showingSourceForm = true
        }
        .swipeActions(edge: .trailing) {
            Button(role: .destructive) {
                guard let today = todayDate else { return }
                perform { try IncomeManagement.endSource(id: source.id, on: today, in: modelContext) }
            } label: {
                Label("End", systemImage: "xmark.circle")
            }
            Button {
                editingSource = source
                showingSourceForm = true
            } label: {
                Label("Edit", systemImage: "pencil")
            }
            .tint(.blue)
        }
        .swipeActions(edge: .leading) {
            if source.isPaused {
                Button {
                    guard let today = todayDate else { return }
                    perform { try IncomeManagement.resumeSource(id: source.id, nextExpectedDate: today, in: modelContext) }
                } label: {
                    Label("Resume", systemImage: "play.circle")
                }
                .tint(.green)
            } else if !source.isEnded {
                Button {
                    perform { try IncomeManagement.pauseSource(id: source.id, in: modelContext) }
                } label: {
                    Label("Pause", systemImage: "pause.circle")
                }
                .tint(.orange)
            }
        }
    }

    private func eventRow(_ event: ExpectedIncomeEventRecord) -> some View {
        let summary = todayDate.flatMap { today in
            try? IncomeManagement.summary(forEventID: event.id, today: today, in: modelContext)
        }
        return VStack(alignment: .leading, spacing: 2) {
            HStack {
                Text(event.expectedDateISO)
                Spacer()
                Text(stateLabel(summary?.state ?? .expected))
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            HStack(spacing: 6) {
                if let amount = event.expectedAmount {
                    Text("expected \(money(amount.decimalValue, amount.currencyCode))")
                } else {
                    Text("amount not set")
                }
                if let summary, summary.receiptCount > 0 {
                    ForEach(summary.receivedTotals.sorted(by: { $0.key < $1.key }), id: \.key) { code, total in
                        Text("received \(money(total, code))")
                    }
                }
            }
            .font(.caption)
            .foregroundStyle(.secondary)
            if let note = event.note, !note.isEmpty {
                Text(note)
                    .font(.caption)
            }
        }
        .contentShape(Rectangle())
        .onTapGesture {
            editingEvent = event
        }
        .swipeActions(edge: .trailing) {
            Button(role: .destructive) {
                perform { try IncomeManagement.deleteEvent(id: event.id, in: modelContext) }
            } label: {
                Label("Delete", systemImage: "trash")
            }
            Button {
                receiptForEvent = event
            } label: {
                Label("Record receipt", systemImage: "tray.and.arrow.down")
            }
            .tint(.green)
        }
    }

    private func receiptRow(_ receipt: TransactionRecord) -> some View {
        let timing = try? IncomeManagement.timing(of: receipt, in: modelContext)
        return VStack(alignment: .leading, spacing: 2) {
            HStack {
                Text(receipt.dateISO)
                Spacer()
                if let amount = receipt.amount {
                    Text(money(amount.decimalValue, amount.currencyCode))
                }
            }
            HStack(spacing: 6) {
                Text(receipt.linkedExpectedEventID == nil ? "Not expected" : timingLabel(timing ?? nil))
                if let note = receipt.note, !note.isEmpty {
                    Text(note)
                }
            }
            .font(.caption)
            .foregroundStyle(.secondary)
        }
        .contentShape(Rectangle())
        .onTapGesture {
            receiptToEdit = receipt
        }
        .swipeActions(edge: .trailing) {
            Button(role: .destructive) {
                perform { try IncomeManagement.deleteReceipt(id: receipt.id, in: modelContext) }
            } label: {
                Label("Delete", systemImage: "trash")
            }
        }
    }

    // MARK: Derived values

    private var todayDate: CivilDate? {
        IncomeDates.civil(from: .now)
    }

    private var currentPeriod: AccountingPeriod? {
        guard let today = IncomeDates.civil(from: .now) else { return nil }
        return try? AccountingCalendarEngine.period(containing: today, accountingDay: accountingDay)
    }

    private var expectedTotals: [String: Decimal] {
        guard let period = currentPeriod else { return [:] }
        return (try? IncomeManagement.expectedTotals(in: modelContext, period: period)) ?? [:]
    }

    private var receivedTotals: [String: Decimal] {
        guard let period = currentPeriod else { return [:] }
        return (try? IncomeManagement.receivedTotals(in: modelContext, period: period)) ?? [:]
    }

    private var eventsInCurrentPeriod: [ExpectedIncomeEventRecord] {
        guard let period = currentPeriod else { return [] }
        let start = period.startDate.iso8601
        return events.filter { $0.periodStartISO == start }
    }

    private var receiptsInCurrentPeriod: [TransactionRecord] {
        guard let period = currentPeriod else { return [] }
        let start = period.startDate.iso8601
        return transactions.filter {
            $0.kindRawValue == TransactionKind.income.rawValue && $0.periodStartISO == start
        }
    }

    private var preferredCurrency: String {
        if !primaryCurrencyCode.isEmpty { return primaryCurrencyCode }
        if let source = sources.first, let code = source.expectedCurrencyCode { return code }
        return "ZAR"
    }

    private var showingError: Binding<Bool> {
        Binding(
            get: { errorMessage != nil },
            set: { if !$0 { errorMessage = nil } }
        )
    }

    // MARK: Helpers

    private func perform(_ work: () throws -> Void) {
        do {
            try work()
        } catch {
            errorMessage = IncomeCopy.message(for: error)
        }
    }

    private func money(_ value: Decimal, _ currencyCode: String) -> String {
        value.formatted(.currency(code: currencyCode))
    }

    private func sourceStatus(_ source: IncomeSourceRecord) -> String {
        if source.isEnded { return "Ended" }
        if source.isPaused { return "Paused" }
        return "Active"
    }

    private func frequencyLabel(_ frequency: IncomeFrequency?) -> String {
        switch frequency {
        case .weekly: return "weekly"
        case .fortnightly: return "every two weeks"
        case .monthly: return "monthly"
        case .yearly: return "yearly"
        case .irregular: return "irregular"
        case nil: return "unknown frequency"
        }
    }

    private func stateLabel(_ state: ExpectedIncomeEventState) -> String {
        switch state {
        case .expected: return "Expected"
        case .partiallyReceived: return "Partly received"
        case .received: return "Received"
        case .overReceived: return "More than expected"
        case .missed: return "Missed"
        }
    }

    private func timingLabel(_ timing: ReceiptTiming?) -> String {
        switch timing {
        case .early: return "Arrived early"
        case .onTime: return "Arrived on time"
        case .late: return "Arrived late"
        case nil: return "Not expected"
        }
    }
}

// MARK: - Date bridge

enum IncomeDates {
    static func civil(from date: Date) -> CivilDate? {
        let parts = Calendar.current.dateComponents([.year, .month, .day], from: date)
        guard let year = parts.year, let month = parts.month, let day = parts.day else { return nil }
        return try? CivilDate(year: year, month: month, day: day)
    }

    static func date(from civil: CivilDate) -> Date {
        Calendar.current.date(
            from: DateComponents(year: civil.year, month: civil.month, day: civil.day)
        ) ?? Date(timeIntervalSince1970: 0)
    }

}

// MARK: - Forms

/// Add or edit an income source (FIN-02 section 5.1).
private struct IncomeSourceForm: View {
    @Environment(\.modelContext) private var modelContext
    @Environment(\.dismiss) private var dismiss

    let source: IncomeSourceRecord?
    let defaultCurrencyCode: String
    let onError: (String) -> Void

    @State private var name = ""
    @State private var amountText = ""
    @State private var currencyCode = ""
    @State private var frequency = IncomeFrequency.monthly
    @State private var hasNextDate = true
    @State private var nextDate = Date()
    @State private var loaded = false

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("Name", text: $name)
                    TextField("Expected amount", text: $amountText)
                        .keyboardType(.decimalPad)
                    Picker("Currency", selection: $currencyCode) {
                        ForEach(CurrencyPrecision.supportedCodes, id: \.self) { code in
                            Text(code).tag(code)
                        }
                    }
                    Picker("Frequency", selection: $frequency) {
                        ForEach(IncomeFrequency.allCases, id: \.self) { option in
                            Text(option.rawValue.capitalized).tag(option)
                        }
                    }
                } footer: {
                    Text("An irregular source may leave the amount blank, because what arrives varies. A repeating source needs an amount so the expectation is known.")
                }
                Section {
                    Toggle("Next expected date", isOn: $hasNextDate)
                    if hasNextDate {
                        DatePicker("Date", selection: $nextDate, displayedComponents: .date)
                    }
                } footer: {
                    Text("No next date means the source is paused: it keeps its history and stops producing expectations.")
                }
            }
            .navigationTitle(source == nil ? "New income source" : "Edit income source")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") { save() }
                }
            }
            .onAppear(perform: load)
        }
    }

    private func load() {
        guard !loaded else { return }
        loaded = true
        currencyCode = source?.expectedCurrencyCode ?? defaultCurrencyCode
        guard let source else { return }
        name = source.name
        amountText = source.expectedAmountCanonical ?? ""
        frequency = source.frequency ?? .monthly
        if let iso = source.nextExpectedDateISO, let civil = try? CivilDate(iso8601: iso) {
            hasNextDate = true
            nextDate = IncomeDates.date(from: civil)
        } else {
            hasNextDate = false
        }
    }

    private func save() {
        do {
            let amount = try IncomeCopy.amount(from: amountText, currencyCode: currencyCode)
            let nextCivil: CivilDate? = hasNextDate
                ? IncomeDates.civil(from: nextDate)
                : nil
            if hasNextDate, nextCivil == nil {
                onError("That date could not be read.")
                dismiss()
                return
            }
            if let source {
                try IncomeManagement.updateSource(
                    id: source.id,
                    name: name,
                    expectedAmount: amount,
                    frequency: frequency,
                    nextExpectedDate: nextCivil,
                    in: modelContext
                )
            } else {
                try IncomeManagement.createSource(
                    name: name,
                    expectedAmount: amount,
                    frequency: frequency,
                    nextExpectedDate: nextCivil,
                    in: modelContext
                )
            }
            dismiss()
        } catch {
            onError(IncomeCopy.message(for: error))
            dismiss()
        }
    }
}

/// Add an expected receipt, from a source or as a once-off (FIN-02 section 5.2).
private struct ExpectedIncomeEventForm: View {
    @Environment(\.modelContext) private var modelContext
    @Environment(\.dismiss) private var dismiss
    @AppStorage("accountingDay") private var accountingDay = 1
    @Query(sort: [SortDescriptor(\IncomeSourceRecord.name)])
    private var sources: [IncomeSourceRecord]

    let event: ExpectedIncomeEventRecord?
    let defaultCurrencyCode: String
    let onError: (String) -> Void

    @State private var sourceID: UUID?
    @State private var date = Date()
    @State private var amountText = ""
    @State private var currencyCode = ""
    @State private var note = ""
    @State private var loaded = false

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    if event == nil {
                        Picker("From", selection: $sourceID) {
                            Text("One-off").tag(UUID?.none)
                            ForEach(sources.filter { !$0.isEnded }) { source in
                                Text(source.name).tag(UUID?.some(source.id))
                            }
                        }
                    } else {
                        LabeledContent("From", value: eventSourceName)
                    }
                    DatePicker("Expected date", selection: $date, displayedComponents: .date)
                    TextField("Amount", text: $amountText)
                        .keyboardType(.decimalPad)
                    Picker("Currency", selection: $currencyCode) {
                        ForEach(CurrencyPrecision.supportedCodes, id: \.self) { code in
                            Text(code).tag(code)
                        }
                    }
                    TextField("Note", text: $note)
                } footer: {
                    Text("Leave the amount blank to use the source's expected amount. The expectation is recorded, not the money: only a receipt counts as received.")
                }
            }
            .navigationTitle(event == nil ? "Expected receipt" : "Edit expected receipt")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") { save() }
                }
            }
            .onAppear {
                guard !loaded else { return }
                loaded = true
                currencyCode = event?.currencyCode ?? defaultCurrencyCode
                guard let event else { return }
                sourceID = event.sourceID
                if let civil = event.expectedDate { date = IncomeDates.date(from: civil) }
                amountText = event.expectedAmountCanonical ?? ""
                note = event.note ?? ""
            }
        }
    }

    private var eventSourceName: String {
        guard let id = event?.sourceID else { return "One-off" }
        return sources.first { $0.id == id }?.name ?? "One-off"
    }

    private func save() {
        do {
            let amount = try IncomeCopy.amount(from: amountText, currencyCode: currencyCode)
            guard let civil = IncomeDates.civil(from: date) else {
                onError("That date could not be read.")
                dismiss()
                return
            }
            let trimmedNote = note.trimmingCharacters(in: .whitespacesAndNewlines)
            if let event {
                try IncomeManagement.updateEvent(
                    id: event.id,
                    expectedDate: civil,
                    amount: amount,
                    note: trimmedNote.isEmpty ? nil : trimmedNote,
                    accountingDay: accountingDay,
                    in: modelContext
                )
            } else {
                try IncomeManagement.createEvent(
                    sourceID: sourceID,
                    expectedDate: civil,
                    amount: amount,
                    note: trimmedNote.isEmpty ? nil : trimmedNote,
                    accountingDay: accountingDay,
                    in: modelContext
                )
            }
            dismiss()
        } catch {
            onError(IncomeCopy.message(for: error))
            dismiss()
        }
    }
}

/// #482: which branch the receipt save took, printed so a failing run names it instead of leaving
/// two causes to guess between.
///
/// The save either cannot parse what the field holds, or it parses and the store refuses the write.
/// The UI test can only see that the value did not change, two steps later, after XCTest has
/// dismissed the alert; this prints the branch at the moment it is taken.
///
/// Off unless a diagnostic run asks for it, the same shape as the typing trace: a launch argument or
/// an environment variable, and no workflow sets either.
private enum IncomeSaveTrace {
    static var isEnabled: Bool {
        ProcessInfo.processInfo.arguments.contains("-uiTestTraceIncomeSave")
            || ProcessInfo.processInfo.environment["INCOME_SAVE_TRACE"] == "1"
    }

    static func record(_ step: String) {
        guard isEnabled else { return }
        print("INCOME-SAVE \(step)")
    }
}

/// Record money that arrived, against an expectation or on its own.
private struct IncomeReceiptForm: View {
    @Environment(\.modelContext) private var modelContext
    @Environment(\.dismiss) private var dismiss
    @AppStorage("accountingDay") private var accountingDay = 1

    let receipt: TransactionRecord?
    let event: ExpectedIncomeEventRecord?
    let defaultCurrencyCode: String
    let onError: (String) -> Void

    @State private var amountText = ""
    @State private var currencyCode = ""
    @State private var date = Date()
    @State private var note = ""
    @State private var loaded = false

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("Amount received", text: $amountText)
                        .keyboardType(.decimalPad)
                    Picker("Currency", selection: $currencyCode) {
                        ForEach(CurrencyPrecision.supportedCodes, id: \.self) { code in
                            Text(code).tag(code)
                        }
                    }
                    DatePicker("Date received", selection: $date, displayedComponents: .date)
                    TextField("Note", text: $note)
                } footer: {
                    Text("This is money that actually arrived, so it counts as income. Part of an expectation is recorded by entering just the amount that arrived.")
                }
            }
            .navigationTitle(
                receipt == nil
                    ? (event == nil ? "Income received" : "Record receipt")
                    : "Edit income received"
            )
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") { save() }
                }
            }
            .onAppear {
                guard !loaded else { return }
                loaded = true
                if let receipt {
                    amountText = receipt.amountCanonical
                    currencyCode = receipt.currencyCode
                    if let civil = receipt.date { date = IncomeDates.date(from: civil) }
                    note = receipt.note ?? ""
                    return
                }
                currencyCode = event?.currencyCode ?? defaultCurrencyCode
            }
        }
    }

    private func save() {
        // #482: the branch this save takes is printed before anything else happens, so a failing run
        // says which of the two causes it was.
        IncomeSaveTrace.record("save-tapped text='\(amountText)' currency=\(currencyCode) editing=\(receipt != nil)")
        do {
            guard let amount = try IncomeCopy.amount(from: amountText, currencyCode: currencyCode) else {
                IncomeSaveTrace.record("parse-failed text='\(amountText)' currency=\(currencyCode)")
                onError("Enter the amount that arrived.")
                dismiss()
                return
            }
            IncomeSaveTrace.record("parse-ok amount=\(amount.canonicalValue) currency=\(amount.currencyCode)")
            guard let civil = IncomeDates.civil(from: date) else {
                onError("That date could not be read.")
                dismiss()
                return
            }
            let trimmedNote = note.trimmingCharacters(in: .whitespacesAndNewlines)
            if let receipt {
                try IncomeManagement.updateReceipt(
                    id: receipt.id,
                    amount: amount,
                    date: civil,
                    note: trimmedNote.isEmpty ? nil : trimmedNote,
                    accountingDay: accountingDay,
                    in: modelContext
                )
            } else if let event {
                try IncomeManagement.recordReceipt(
                    expectedEventID: event.id,
                    amount: amount,
                    date: civil,
                    note: trimmedNote.isEmpty ? nil : trimmedNote,
                    accountingDay: accountingDay,
                    in: modelContext
                )
            } else {
                try IncomeManagement.recordUnlinkedReceipt(
                    amount: amount,
                    date: civil,
                    note: trimmedNote.isEmpty ? nil : trimmedNote,
                    accountingDay: accountingDay,
                    in: modelContext
                )
            }
            IncomeSaveTrace.record("saved")
            dismiss()
        } catch {
            IncomeSaveTrace.record("save-threw \(error)")
            onError(IncomeCopy.message(for: error))
            dismiss()
        }
    }
}

// MARK: - Copy

enum IncomeCopy {
    /// Entered text to an amount. Blank stays absent, because a blank amount is a real answer for
    /// an irregular source, while "0" is an explicit zero the rules reject.
    static func amount(from text: String, currencyCode: String) throws -> DecimalAmount? {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        switch CurrencyPrecision.validate(trimmed, currencyCode: currencyCode) {
        case .success(let amount):
            return amount
        case .failure(.ambiguousSeparator):
            throw IncomeError.ambiguousAmountSeparator
        case .failure:
            throw IncomeError.invalidAmountText
        }
    }

    static func message(for error: Error) -> String {
        guard let error = error as? IncomeError else {
            return "That could not be saved. Nothing was changed."
        }
        switch error {
        case .nameRequired:
            return "Give the source a name."
        case .expectedAmountRequired:
            return "A repeating source needs an expected amount. Choose irregular if what arrives varies."
        case .amountNotPositive:
            return "Enter an amount greater than zero."
        case .ambiguousAmountSeparator:
            return CurrencyPrecision.ambiguousSeparatorGuidance
        case .invalidAmountText:
            return "Enter an amount like 1200.00 or 1200,00, with no currency symbol."
        case .sourceNotFound:
            return "That income source no longer exists."
        case .eventNotFound:
            return "That expected receipt no longer exists."
        case .receiptNotFound:
            return "That receipt no longer exists."
        case .sourceEnded:
            return "That source has ended. Add a new source instead."
        case .completedPeriodRequiresAmendment:
            return "That period already has a completed account, so it can only change through an amendment."
        case .notAnIncomeReceipt:
            return "That record is not income."
        case .eventHasReceipts:
            return "Money has already been recorded against this expectation, so it is history now."
        case .unsavedChangesMustBeSaved:
            return "Save or discard the current changes first."
        }
    }
}
