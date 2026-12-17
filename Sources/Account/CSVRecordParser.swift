import Foundation

/// One logical CSV record. The source number is 1-based and counts logical records,
/// not physical lines (quoted fields may contain line breaks).
struct CSVParsedRecord: Equatable, Sendable {
    let sourceRecordNumber: Int
    let fields: [String]
}

struct CSVParserLimits: Equatable, Sendable {
    var maximumFileBytes: Int = 5 * 1_024 * 1_024
    var maximumRecords: Int = 50_000
    var maximumColumns: Int = 128
    var maximumFieldBytes: Int = 16_384

    static let standard = CSVParserLimits()
}

enum CSVParserError: Error, Equatable {
    case invalidLimits
    case fileTooLarge(maximumBytes: Int)
    case invalidUTF8
    case unexpectedQuote(record: Int, column: Int)
    case unexpectedCharacterAfterQuote(record: Int, column: Int)
    case unterminatedQuotedField(record: Int, column: Int)
    case bareCarriageReturn(record: Int, column: Int)
    case tooManyRecords(maximum: Int)
    case tooManyColumns(record: Int, maximum: Int)
    case fieldTooLarge(record: Int, column: Int, maximumBytes: Int)
}

/// A small RFC-4180-style parser with explicit resource limits. It supports UTF-8 (including
/// an optional BOM), comma delimiters, escaped double quotes and embedded CRLF/LF in quoted
/// fields. It does not guess delimiters, headers, dates, decimals or transaction meaning.
enum CSVRecordParser {
    static func parse(
        _ data: Data,
        limits: CSVParserLimits = .standard
    ) throws -> [CSVParsedRecord] {
        guard limits.maximumFileBytes >= 0,
              limits.maximumRecords >= 0,
              limits.maximumColumns > 0,
              limits.maximumFieldBytes >= 0 else {
            throw CSVParserError.invalidLimits
        }
        guard data.count <= limits.maximumFileBytes else {
            throw CSVParserError.fileTooLarge(maximumBytes: limits.maximumFileBytes)
        }
        guard var text = String(data: data, encoding: .utf8) else {
            throw CSVParserError.invalidUTF8
        }
        if text.unicodeScalars.first?.value == 0xFEFF {
            text.removeFirst()
        }

        let bytes = Array(text.utf8)
        guard !bytes.isEmpty else { return [] }

        enum State {
            case fieldStart
            case unquoted
            case quoted
            case afterQuote
        }

        var state = State.fieldStart
        var records: [CSVParsedRecord] = []
        var fields: [String] = []
        var fieldBytes: [UInt8] = []
        var recordNumber = 1
        var index = 0

        func currentColumn() -> Int { fields.count + 1 }

        func appendByte(_ byte: UInt8) throws {
            fieldBytes.append(byte)
            guard fieldBytes.count <= limits.maximumFieldBytes else {
                throw CSVParserError.fieldTooLarge(
                    record: recordNumber,
                    column: currentColumn(),
                    maximumBytes: limits.maximumFieldBytes
                )
            }
        }

        func finishField() throws {
            guard let value = String(bytes: fieldBytes, encoding: .utf8) else {
                throw CSVParserError.invalidUTF8
            }
            fields.append(value)
            fieldBytes.removeAll(keepingCapacity: true)
            guard fields.count <= limits.maximumColumns else {
                throw CSVParserError.tooManyColumns(record: recordNumber, maximum: limits.maximumColumns)
            }
            state = .fieldStart
        }

        func finishRecord() throws {
            try finishField()
            records.append(CSVParsedRecord(sourceRecordNumber: recordNumber, fields: fields))
            guard records.count <= limits.maximumRecords else {
                throw CSVParserError.tooManyRecords(maximum: limits.maximumRecords)
            }
            fields.removeAll(keepingCapacity: true)
            recordNumber += 1
        }

        func consumeNewline(at offset: Int) throws -> Int {
            if bytes[offset] == 0x0D {
                guard offset + 1 < bytes.count, bytes[offset + 1] == 0x0A else {
                    throw CSVParserError.bareCarriageReturn(record: recordNumber, column: currentColumn())
                }
                return offset + 2
            }
            return offset + 1
        }

        var nextCancellationCheck = 0
        while index < bytes.count {
            if index >= nextCancellationCheck {
                try Task.checkCancellation()
                nextCancellationCheck = index + 4_096
            }
            let byte = bytes[index]
            switch state {
            case .fieldStart:
                if byte == 0x22 {
                    state = .quoted
                    index += 1
                } else if byte == 0x2C {
                    try finishField()
                    index += 1
                } else if byte == 0x0A || byte == 0x0D {
                    let nextIndex = try consumeNewline(at: index)
                    try finishRecord()
                    index = nextIndex
                } else {
                    try appendByte(byte)
                    state = .unquoted
                    index += 1
                }

            case .unquoted:
                if byte == 0x2C {
                    try finishField()
                    index += 1
                } else if byte == 0x0A || byte == 0x0D {
                    let nextIndex = try consumeNewline(at: index)
                    try finishRecord()
                    index = nextIndex
                } else if byte == 0x22 {
                    throw CSVParserError.unexpectedQuote(record: recordNumber, column: currentColumn())
                } else {
                    try appendByte(byte)
                    index += 1
                }

            case .quoted:
                if byte == 0x22 {
                    if index + 1 < bytes.count, bytes[index + 1] == 0x22 {
                        try appendByte(0x22)
                        index += 2
                    } else {
                        state = .afterQuote
                        index += 1
                    }
                } else {
                    // CRLF and LF are retained exactly inside quoted values.
                    try appendByte(byte)
                    index += 1
                }

            case .afterQuote:
                if byte == 0x2C {
                    try finishField()
                    index += 1
                } else if byte == 0x0A || byte == 0x0D {
                    let nextIndex = try consumeNewline(at: index)
                    try finishRecord()
                    index = nextIndex
                } else {
                    throw CSVParserError.unexpectedCharacterAfterQuote(
                        record: recordNumber,
                        column: currentColumn()
                    )
                }
            }
        }

        if case .quoted = state {
            throw CSVParserError.unterminatedQuotedField(record: recordNumber, column: currentColumn())
        }

        // A trailing line break has already closed the preceding record. Otherwise the final
        // record (including a final empty field after a comma) still needs to be emitted.
        if !(bytes.last == 0x0A || bytes.last == 0x0D) || !fields.isEmpty || !fieldBytes.isEmpty {
            try finishRecord()
        }

        return records
    }
}
