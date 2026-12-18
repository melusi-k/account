import Foundation
import Testing
@testable import Account

/// FIN-17 (#92): a bank export of the shape the owner sent on 18 December. CRLF line endings, a quoted
/// header row, a time column beside the date, a "Type" column that says "Card purchase" rather than
/// income or expense, a quoted description containing commas, six columns, ISO dates, signed amounts,
/// and no currency or category column.
///
/// These prove the reader and the inference read it as it is written, and that the one question it
/// leaves (no category) is answered once for every expense row rather than row by row.
struct CSVBankStatementShapeTests {
    private let groceriesID = UUID()

    /// The file as it arrives: quoted headers, CRLF, a time column, and one description with commas.
    private func statement(rows: Int = 88) -> String {
        var lines = ["\"Value Date\",\"Value Time\",\"Type\",\"Description\",\"Beneficiary or CardHolder\",\"Amount\""]
        for index in 1...rows {
            let day = String(format: "%02d", (index % 28) + 1)
            // Every fifth movement is money in, so the file carries both signs.
            let sign = index.isMultiple(of: 5) ? "" : "-"
            let amount = "\(sign)\(100 + index).50"
            let description = index == 1
                ? "\"Card purchase, Cape Town, ZA, 4471\""
                : "\"Card purchase \(index)\""
            lines.append("\"2026-12-\(day)\",\"10:21:47\",\"Card purchase\",\(description),\"Shop \(index)\",\"\(amount)\"")
        }
        return lines.joined(separator: "\r\n") + "\r\n"
    }

    private func records(_ text: String) throws -> [CSVParsedRecord] {
        try CSVRecordParser.parse(Data(text.utf8))
    }

    private func preview(
        _ parsed: [CSVParsedRecord],
        mapping: CSVColumnMapping,
        overrides: [Int: [CSVImportField: String]] = [:]
    ) throws -> CSVImportPreview {
        try CSVImportPreviewBuilder.build(
            records: parsed,
            mapping: mapping,
            expectedCurrencyCode: "ZAR",
            overrides: overrides,
            resolveCategoryID: { $0 == "Groceries" ? self.groceriesID : nil }
        )
    }

    @Test("CRLF line endings leave no carriage return on the last field, and a quoted description keeps its commas")
    func crlfAndQuotedFieldsReadCleanly() throws {
        let parsed = try records(statement())
        #expect(parsed.count == 89)
        #expect(parsed.allSatisfy { $0.fields.count == 6 })
        // No field carries the carriage return that ended its line.
        #expect(parsed.allSatisfy { record in record.fields.allSatisfy { !$0.contains("\r") } })
        #expect(parsed[0].fields[0] == "Value Date")
        #expect(parsed[0].fields[5] == "Amount")
        // The quoted description with commas is one field, not three.
        #expect(parsed[1].fields[3] == "Card purchase, Cape Town, ZA, 4471")
        #expect(parsed[1].fields[5] == "-101.50")
    }

    @Test("The quoted headers map by name, and a type column that is not a movement type is left unmapped")
    func headersMapByNameAndTypeColumnIsLeftAlone() throws {
        let parsed = try records(statement())
        let inference = CSVColumnInference.infer(parsed)

        #expect(inference.mapping.hasHeaderRow)
        #expect(inference.mapping.columnByField[.date] == 0)
        #expect(inference.mapping.columnByField[.description] == 3)
        #expect(inference.mapping.columnByField[.amount] == 5)
        #expect(inference.mapping.dateFormat == .isoYearMonthDay)
        #expect(inference.mapping.amountConvention == .signedAmount)
        // The time column, the beneficiary column and the type column are none of them mapped.
        #expect(inference.mapping.columnByField[.kind] == nil)
        #expect(inference.mapping.columnByField[.currency] == nil)
        #expect(inference.mapping.columnByField[.category] == nil)
        #expect(inference.findings.first { $0.column == 1 }?.field == nil)
        #expect(inference.findings.first { $0.column == 2 }?.field == nil)
        #expect(inference.findings.first { $0.column == 4 }?.field == nil)
        // Nothing is in question: the file says its own date, description and amount.
        #expect(inference.questions.isEmpty)
    }

    @Test("With no category column every expense row asks for one, and one action covers them all")
    func oneCategoryCoversEveryExpenseRow() throws {
        let parsed = try records(statement())
        let inference = CSVColumnInference.infer(parsed)
        var mapping = inference.mapping
        mapping.defaultCurrencyCode = "ZAR"

        let before = try preview(parsed, mapping: mapping)
        #expect(before.rows.count == 88)
        // A row with an open issue carries no candidate, so the two groups are told apart by the issue
        // it reports: an expense asks for a category, money in needs none and is ready.
        let expenses = before.rows.filter { row in
            row.issues.contains { issue in
                if case .missingCategory(kind: .expense) = issue { return true }
                return false
            }
        }
        let incomes = before.rows.filter { $0.status == .valid }
        #expect(expenses.count == 71)
        #expect(incomes.count == 17)
        #expect(expenses.allSatisfy { $0.status == .needsReview })
        #expect(expenses.allSatisfy { $0.issues == [.missingCategory(kind: .expense)] })
        #expect(incomes.allSatisfy { $0.candidate?.kind == .income })
        #expect(before.canCommit == false)

        // One action covers exactly those rows.
        let missing = CSVRowRepairs.rowsMissingCategory(in: before)
        #expect(missing.count == 71)
        let overrides = CSVRowRepairs.applying(categoryLabel: "Groceries", to: missing, overrides: [:])
        let after = try preview(parsed, mapping: mapping, overrides: overrides)
        #expect(after.rows.allSatisfy { $0.status == .valid })
        #expect(after.canCommit)
        #expect(after.writeSet.count == 88)
    }
}
