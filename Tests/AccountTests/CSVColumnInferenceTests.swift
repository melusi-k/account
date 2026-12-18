import Foundation
import Testing
@testable import Account

/// FIN-17: the importer maps a file itself before it asks anything. These tests pin what it can work
/// out from header names and from values, and what it must ask about instead of guessing.
struct CSVColumnInferenceTests {
    private func records(_ text: String) throws -> [CSVParsedRecord] {
        try CSVRecordParser.parse(Data(text.utf8))
    }

    @Test("Headers that name their columns map without a question")
    func mapsHeadersByName() throws {
        let source = """
        date,description,amount,category,currency
        2026-12-01,Coffee beans,-12.50,Groceries,ZAR
        2026-12-02,Salary,1500.00,,ZAR
        """
        let inference = CSVColumnInference.infer(try records(source))

        #expect(inference.mapping.hasHeaderRow)
        #expect(inference.mapping.skipLeadingRecords == 0)
        #expect(inference.mapping.columnByField[.date] == 0)
        #expect(inference.mapping.columnByField[.description] == 1)
        #expect(inference.mapping.columnByField[.amount] == 2)
        #expect(inference.mapping.columnByField[.category] == 3)
        #expect(inference.mapping.columnByField[.currency] == 4)
        #expect(inference.mapping.dateFormat == .isoYearMonthDay)
        #expect(inference.mapping.amountConvention == .signedAmount)
        #expect(inference.questions.isEmpty)
        #expect(inference.isComplete)
        #expect(inference.findings.contains { $0.field == .currency && $0.detail == "currency codes, ZAR" })
        #expect(inference.findings.contains { $0.field == .date && $0.detail == "date, yyyy-MM-dd" })
    }

    @Test("A file with no header row is mapped from its values")
    func mapsFromValuesWhenThereIsNoHeader() throws {
        let source = """
        2026-12-01,Coffee beans,-12.50
        2026-12-02,Salary,1500.00
        2026-12-03,Tea,-25.00
        """
        let inference = CSVColumnInference.infer(try records(source))

        #expect(!inference.mapping.hasHeaderRow)
        #expect(inference.mapping.skipLeadingRecords == 0)
        #expect(inference.mapping.columnByField[.date] == 0)
        #expect(inference.mapping.columnByField[.description] == 1)
        #expect(inference.mapping.columnByField[.amount] == 2)
        #expect(inference.questions.isEmpty)
        #expect(inference.isComplete)
    }

    @Test("Two numeric columns with no balance relation are asked about, not guessed")
    func asksAboutAnAmbiguousAmountColumn() throws {
        let source = """
        2026-12-01,Coffee beans,10.00,-25.00
        2026-12-02,Tea,-5.00,40.00
        """
        let inference = CSVColumnInference.infer(try records(source))

        #expect(inference.mapping.columnByField[.amount] == nil)
        #expect(inference.questions.contains(.amount))
        #expect(inference.notes[.amount] != nil)
        #expect(!inference.isComplete)
        #expect(inference.mapping.columnByField[.date] == 0)
        #expect(inference.mapping.columnByField[.description] == 1)
    }

    @Test("A statement with a preamble is read as a table, and the running balance is proven, not guessed")
    func readsAStatementShapedFile() throws {
        let source = """
        Statement Enquiry:
        Account Number :,0000000000
        Account Description :,Everyday
        Statement Number:,1
        01Mar2026,Coffee beans,-12.50,1200.00
        02Mar2026,Salary,1500.00,2700.00
        03Mar2026,Tea,-25.00,2675.00
        """
        let inference = CSVColumnInference.infer(try records(source))

        #expect(!inference.mapping.hasHeaderRow)
        #expect(inference.mapping.skipLeadingRecords == 4)
        #expect(inference.mapping.columnByField[.date] == 0)
        #expect(inference.mapping.dateFormat == .dayMonthNameYear)
        #expect(inference.mapping.columnByField[.amount] == 2)
        #expect(inference.mapping.columnByField[.description] == 1)
        #expect(inference.questions.isEmpty)
        #expect(inference.isComplete)

        // Inference does not invent what the account supplies: it leaves the currency to the chosen
        // account and the category to the mapping's default, which the screen sets before a preview.
        #expect(inference.mapping.defaultCurrencyCode == nil)
        #expect(inference.mapping.defaultCategoryLabel == nil)

        var mapping = inference.mapping
        mapping.defaultCurrencyCode = "ZAR"
        mapping.defaultCategoryLabel = "Uncategorised"
        let preview = try CSVImportPreviewBuilder.build(
            records: try records(source),
            mapping: mapping,
            resolveCategoryID: { label in label == "Uncategorised" ? UUID() : nil }
        )
        #expect(preview.rows.count == 3)
        #expect(preview.count(of: .valid) == 3)
        #expect(preview.rows[0].candidate?.date.iso8601 == "2026-03-01")
        #expect(preview.rows[0].candidate?.amount.canonicalValue == "12.5")
        #expect(preview.rows[1].candidate?.kind == .income)
    }

    @Test("A file of positive amounts with no type column is asked about, because direction is not in it")
    func asksAboutDirectionWhenEveryAmountIsPositive() throws {
        let source = """
        date,description,amount
        2026-12-01,Coffee beans,12.50
        2026-12-02,Tea,25.00
        """
        let inference = CSVColumnInference.infer(try records(source))

        #expect(inference.mapping.columnByField[.amount] == 2)
        #expect(inference.questions.contains(.kind))
        #expect(!inference.isComplete)
    }

    @Test("The only active account is chosen for the person; two accounts are a question")
    func preselectsTheOnlyAccount() {
        let only = UUID()
        #expect(CSVImportSetup.initialAccountID(choices: [only]) == only)
        #expect(CSVImportSetup.initialAccountID(choices: []) == nil)
        #expect(CSVImportSetup.initialAccountID(choices: [UUID(), UUID()]) == nil)
    }

    @Test("Every column is reported with what was found in it, and what was left alone")
    func reportsWhatWasFoundInEachColumn() throws {
        let source = """
        Statement Enquiry:
        Account Number :,0000000000
        Statement Number:,1
        01Mar2026,Coffee beans,-12.50,1200.00
        02Mar2026,Salary,1500.00,2700.00
        """
        let inference = CSVColumnInference.infer(try records(source))

        #expect(inference.findings.map(\.title) == ["Column 1", "Column 2", "Column 3", "Column 4"])
        #expect(inference.findings[0].field == .date)
        #expect(inference.findings[0].detail == "date, ddMMMyyyy")
        #expect(inference.findings[1].field == .description)
        #expect(inference.findings[1].detail == "description")
        #expect(inference.findings[2].field == .amount)
        #expect(inference.findings[2].detail == "signed amount")
        #expect(inference.findings[3].field == nil)
        #expect(inference.findings[3].detail == "numbers, left unmapped")
    }

    @Test("The statement's own account description is offered as a name, and the account number is never read")
    func readsOnlyTheAccountDescription() throws {
        let source = """
        Statement Enquiry:
        Account Number :,0000000000
        Account Description :,Everyday
        Statement Number:,1
        01Mar2026,Coffee beans,-12.50,1200.00
        """
        let parsed = try records(source)
        #expect(CSVStatementPreamble.accountDescription(in: parsed) == "Everyday")

        // The number beside it is not a name, and a file that states only a number suggests nothing.
        let numberOnly = try records("Account Number :,0000000000\n01Mar2026,Coffee,-12.50,1200.00")
        #expect(CSVStatementPreamble.accountDescription(in: numberOnly) == nil)

        let noPreamble = try records("01Mar2026,Coffee,-12.50,1200.00")
        #expect(CSVStatementPreamble.accountDescription(in: noPreamble) == nil)
    }

    @Test("The suggestion is a starting value in a field, and the inference keeps nothing from the preamble")
    func suggestionIsOnlyAStartingValue() throws {
        // Editing an existing account always starts from that account's own name.
        #expect(AccountForm.initialName(existing: "Everyday", suggested: "MiGoals") == "Everyday")
        #expect(AccountForm.initialName(existing: nil, suggested: "MiGoals") == "MiGoals")
        #expect(AccountForm.initialName(existing: nil, suggested: nil) == "")

        // Nothing from the statement's preamble travels with the mapping or the column findings, so
        // there is nothing from it to save, log or show later.
        let source = """
        Statement Enquiry:
        Account Number :,0000000000
        Account Description :,MiGoals
        Statement Number:,1
        01Mar2026,Coffee beans,-12.50,1200.00
        02Mar2026,Salary,1500.00,2700.00
        """
        let inference = CSVColumnInference.infer(try records(source))
        #expect(inference.findings.allSatisfy { !$0.detail.contains("MiGoals") })
        #expect(inference.findings.allSatisfy { !$0.detail.contains("0000000000") })
        #expect(inference.notes.values.allSatisfy { !$0.contains("MiGoals") })
    }

    @Test("An account created inside the import becomes the selection; an existing one is kept")
    func selectsTheAccountAfterTheForm() {
        let created = UUID()
        #expect(CSVImportSetup.accountAfterChoosing(choices: [created], current: nil) == created)
        let kept = UUID()
        #expect(CSVImportSetup.accountAfterChoosing(choices: [kept, UUID()], current: kept) == kept)
        #expect(CSVImportSetup.accountAfterChoosing(choices: [UUID(), UUID()], current: nil) == nil)
    }
}
