import Foundation
import Testing
@testable import Account

struct CSVRecordParserTests {
    @Test("CSV parser handles headers, commas, escaped quotes and UTF-8")
    func parsesHeaderedCSVAndEscapedFields() throws {
        let source = "date,description,amount,currency\r\n2026-12-01,\"Coffee, beans\",12.50,ZAR\r\n2026-12-02,\"He said \"\"hello\"\" ☕\",-4.25,ZAR"
        let records = try CSVRecordParser.parse(Data(source.utf8))

        #expect(records.count == 3)
        #expect(records[0].sourceRecordNumber == 1)
        #expect(records[1].fields == ["2026-12-01", "Coffee, beans", "12.50", "ZAR"])
        #expect(records[2].fields == ["2026-12-02", "He said \"hello\" ☕", "-4.25", "ZAR"])
    }

    @Test("CSV parser retains embedded line breaks inside quoted fields")
    func retainsEmbeddedLineBreaks() throws {
        let source = "date,description\n2026-12-01,\"first line\r\nsecond line\"\n"
        let records = try CSVRecordParser.parse(Data(source.utf8))

        #expect(records.count == 2)
        #expect(records[1].fields == ["2026-12-01", "first line\r\nsecond line"])
        #expect(records[1].sourceRecordNumber == 2)
    }

    @Test("CSV parser strips a UTF-8 BOM and supports LF")
    func stripsBOMAndSupportsLF() throws {
        let source = "\u{FEFF}a,b\n1,2\n"
        let records = try CSVRecordParser.parse(Data(source.utf8))
        #expect(records.map(\.fields) == [["a", "b"], ["1", "2"]])
    }

    @Test("CSV parser reports malformed quoting with logical record and column")
    func reportsMalformedQuotes() throws {
        #expect(throws: CSVParserError.unexpectedQuote(record: 1, column: 1)) {
            try CSVRecordParser.parse(Data("ab\"cd,ef".utf8))
        }
        #expect(throws: CSVParserError.unexpectedCharacterAfterQuote(record: 1, column: 1)) {
            try CSVRecordParser.parse(Data("\"abc\"x".utf8))
        }
        #expect(throws: CSVParserError.unterminatedQuotedField(record: 1, column: 1)) {
            try CSVRecordParser.parse(Data("\"abc".utf8))
        }
    }

    @Test("CSV parser enforces file, record, column and field limits")
    func enforcesLimits() throws {
        #expect(throws: CSVParserError.fileTooLarge(maximumBytes: 2)) {
            try CSVRecordParser.parse(Data("a,b".utf8), limits: CSVParserLimits(
                maximumFileBytes: 2, maximumRecords: 2, maximumColumns: 2, maximumFieldBytes: 2
            ))
        }
        #expect(throws: CSVParserError.tooManyRecords(maximum: 1)) {
            try CSVRecordParser.parse(Data("a\nb".utf8), limits: CSVParserLimits(
                maximumFileBytes: 20, maximumRecords: 1, maximumColumns: 2, maximumFieldBytes: 10
            ))
        }
        #expect(throws: CSVParserError.tooManyColumns(record: 1, maximum: 1)) {
            try CSVRecordParser.parse(Data("a,b".utf8), limits: CSVParserLimits(
                maximumFileBytes: 20, maximumRecords: 2, maximumColumns: 1, maximumFieldBytes: 10
            ))
        }
        #expect(throws: CSVParserError.fieldTooLarge(record: 1, column: 1, maximumBytes: 2)) {
            try CSVRecordParser.parse(Data("abc".utf8), limits: CSVParserLimits(
                maximumFileBytes: 20, maximumRecords: 2, maximumColumns: 2, maximumFieldBytes: 2
            ))
        }
    }

    @Test("CSV parser rejects invalid UTF-8 and bare carriage returns")
    func rejectsInvalidEncodingAndBareCarriageReturn() throws {
        #expect(throws: CSVParserError.invalidUTF8) {
            try CSVRecordParser.parse(Data([0x61, 0x2C, 0xFF]))
        }
        #expect(throws: CSVParserError.bareCarriageReturn(record: 1, column: 1)) {
            try CSVRecordParser.parse(Data([0x61, 0x0D, 0x62]))
        }
    }

    @Test("CSV parser preserves empty fields and final records")
    func preservesEmptyFieldsAndFinalRecords() throws {
        let records = try CSVRecordParser.parse(Data("a,,c\n1,2,".utf8))
        #expect(records.map(\.fields) == [["a", "", "c"], ["1", "2", ""]])
    }
}
