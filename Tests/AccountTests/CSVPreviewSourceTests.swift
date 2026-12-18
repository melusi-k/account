import Foundation
import Testing
@testable import Account

struct CSVPreviewSourceTests {
    private func withFixture(
        _ data: Data,
        run: (URL) async throws -> Void
    ) async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let original = directory.appendingPathComponent("fixture.csv")
        try data.write(to: original)
        try await run(original)
        #expect(try Data(contentsOf: original) == data)
        #expect(try FileManager.default.contentsOfDirectory(atPath: directory.path) == ["fixture.csv"])
    }

    @Test("An open-in-place read leaves the original file intact and preserves every logical record")
    func readsWithoutCopyingOrChangingOriginal() async throws {
        let data = Data("date,description,amount\r\n2026-12-17,\"Coffee\nand tea\",-12.50\r\n2026-12-18,Pay,25\r\n".utf8)
        try await withFixture(data) { url in
            let records = try await CSVPreviewSource.read(url).records
            #expect(records.map(\.sourceRecordNumber) == [1, 2, 3])
            #expect(records[1].fields == ["2026-12-17", "Coffee\nand tea", "-12.50"])
        }
    }

    @Test("A statement-shaped file reads from disk and previews once its preamble is skipped")
    func readsAStatementShapedFile() async throws {
        let data = Data("""
        Statement Enquiry:
        Account Number :,0000000000
        Account Description :,Everyday
        Statement Number:,1
        01Mar2026,Coffee beans,-12.50,1200.00
        16Dec2026,Salary,1500.00,2700.00
        """.utf8)
        try await withFixture(data) { url in
            let records = try await CSVPreviewSource.read(url).records
            #expect(records.map(\.sourceRecordNumber) == [1, 2, 3, 4, 5, 6])
            var statement = CSVColumnMapping()
            statement.hasHeaderRow = false
            statement.skipLeadingRecords = 4
            statement.dateFormat = .dayMonthNameYear
            statement.defaultCurrencyCode = "ZAR"
            statement.defaultCategoryLabel = "Uncategorised"
            statement.columnByField = [.date: 0, .description: 1, .amount: 2]
            let preview = try CSVImportPreviewBuilder.build(
                records: records,
                mapping: statement,
                resolveCategoryID: { label in label == "Uncategorised" ? UUID() : nil }
            )
            #expect(preview.rows.map(\.sourceRecordNumber) == [5, 6])
            #expect(preview.count(of: .valid) == 2)
            #expect(preview.canCommit)
        }
    }

    @Test("A file above the byte ceiling is refused without changing the original")
    func refusesOverLimitFile() async throws {
        let data = Data("a,b,c\n1,2,3\n".utf8)
        try await withFixture(data) { url in
            var limits = CSVParserLimits.standard
            limits.maximumFileBytes = data.count - 1
            do {
                _ = try await CSVPreviewSource.read(url, limits: limits)
                Issue.record("An over-limit file was accepted")
            } catch let error as CSVParserError {
                #expect(error == .fileTooLarge(maximumBytes: data.count - 1))
                #expect(CSVPreviewSource.message(for: error).contains("Choose a smaller CSV"))
            }
        }
    }

    @Test("A file at the exact byte ceiling is supported without an off-by-one rejection")
    func readsAtLimit() async throws {
        let data = Data("date,description,amount\n2026-12-17,Pay,1\n".utf8)
        try await withFixture(data) { url in
            var limits = CSVParserLimits.standard
            limits.maximumFileBytes = data.count
            let records = try await CSVPreviewSource.read(url, limits: limits).records
            #expect(records.count == 2)
        }
    }

    @Test("An invalid file exposes the record and column without leaking cells or paths")
    func redactsFileErrors() async throws {
        let data = Data("date,description,amount\n2026-12-17,\"private value\"invalid,5\n".utf8)
        try await withFixture(data) { url in
            do {
                _ = try await CSVPreviewSource.read(url)
                Issue.record("Invalid quoted text was accepted")
            } catch let error as CSVParserError {
                let message = CSVPreviewSource.message(for: error)
                #expect(message.contains("record 2, column 2"))
                #expect(!message.contains("private value"))
                #expect(!message.contains(url.path))
            }
        }
    }

    @Test("Preview keeps every row and flags existing matches, invalid values, and wrong account currency")
    func mapsAndPreviewsWithoutTreatingFlagsAsWrites() throws {
        let fixture = """
        date,description,amount,currency
        2026-12-17,Pay,50,ZAR
        2026-12-17,Pay,50,ZAR
        2026-12-18,Pay,oops,ZAR
        2026-12-19,Pay,1,EUR
        2026-12-20,Pay,50,ZAR
        """
        let rows = try CSVRecordParser.parse(Data(fixture.utf8))
        let header = try #require(rows.first)
        let matchingRecord = UUID()
        let preview = try CSVImportPreviewBuilder.build(
            records: rows,
            mapping: CSVColumnMapping.suggested(headers: header.fields),
            expectedCurrencyCode: "ZAR",
            existingDuplicateIDs: { $0.date.iso8601 == "2026-12-17" ? [matchingRecord] : [] }
        )
        #expect(preview.rows.map(\.sourceRecordNumber) == [2, 3, 4, 5, 6])
        #expect(preview.rows.map(\.status) == [.possibleDuplicate, .possibleDuplicate, .invalid, .invalid, .valid])
        #expect(preview.rows[0].duplicateIDs == [matchingRecord])
        #expect(preview.rows[3].issues == [.currencyDoesNotMatchAccount(expected: "ZAR")])
        #expect(!preview.canCommit)
    }

    @Test("An invalid row blocks the write-set review until corrected or explicitly excluded")
    func invalidRowRequiresReview() throws {
        let source = try CSVRecordParser.parse(Data("date,description,amount,currency\n2026-12-17,Pay,not-a-number,ZAR\n2026-12-18,Pay,25,ZAR\n".utf8))
        let fields = try #require(source.first).fields
        let mapping = CSVColumnMapping.suggested(headers: fields)
        let original = try CSVImportPreviewBuilder.build(records: source, mapping: mapping)
        #expect(original.unresolvedRows.map(\.sourceRecordNumber) == [2])
        #expect(!original.canCommit)

        let edited = try CSVImportPreviewBuilder.build(records: source, mapping: mapping, overrides: [2: [.amount: "150"]])
        #expect(edited.canCommit)
        #expect(edited.writeSet.map(\.sourceRecordNumber) == [2, 3])
        #expect(edited.rows[0].candidate?.amount.canonicalValue == "150")
        #expect(edited.rows[0].rawFields[2] == "not-a-number")
        #expect(source[1].fields[2] == "not-a-number")

        let excluded = try CSVImportPreviewBuilder.build(records: source, mapping: mapping, excludedRecordNumbers: [2])
        #expect(excluded.canCommit)
        #expect(excluded.writeSet.map(\.sourceRecordNumber) == [3])
        #expect(excluded.rows[0].status == .excluded)
    }
}
