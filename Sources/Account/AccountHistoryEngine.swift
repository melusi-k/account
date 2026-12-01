import Foundation

/// The version states every history surface must distinguish (BL-05 contract section 1).
/// "Current" alone is never used for an unfinished amendment.
enum AccountVersionState: Equatable, Sendable {
    case latestCompleted(version: Int)
    case previousCompleted(version: Int)
    case amendmentInProgress(version: Int)

    var label: String {
        switch self {
        case .latestCompleted(let version):
            return "Latest completed · Version \(version)"
        case .previousCompleted(let version):
            return "Previous completed · Version \(version)"
        case .amendmentInProgress(let version):
            return "Amendment in progress · Version \(version)"
        }
    }
}

/// One field-level before/after change in an amendment event (contract section 3).
/// A nil before or after is explicit absence, e.g. "No note". The frozen commitment
/// name rides on every change so history stays unambiguous when several commitments
/// change in one amendment.
struct AmendmentFieldChange: Codable, Equatable, Sendable {
    let fieldKey: String
    let fieldLabel: String
    let commitmentName: String
    let before: String?
    let after: String?

    init(fieldKey: String, fieldLabel: String, commitmentName: String, before: String?, after: String?) {
        self.fieldKey = fieldKey
        self.fieldLabel = fieldLabel
        self.commitmentName = commitmentName
        self.before = before
        self.after = after
    }

    // Events stored before changes carried the commitment name still decode; the name
    // falls back to a neutral label because stored events are never rewritten or erased
    // (contract section 3).
    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        fieldKey = try container.decode(String.self, forKey: .fieldKey)
        fieldLabel = try container.decode(String.self, forKey: .fieldLabel)
        commitmentName = try container.decodeIfPresent(String.self, forKey: .commitmentName) ?? "Commitment"
        before = try container.decodeIfPresent(String.self, forKey: .before)
        after = try container.decodeIfPresent(String.self, forKey: .after)
    }
}

/// Versioned envelope for the typed change payload; never an untyped dictionary
/// (domain contract section 2.10).
struct AmendmentFieldChangesV1: Codable, Equatable, Sendable {
    let formatVersion: Int
    let changes: [AmendmentFieldChange]
}

enum AccountHistoryEngineError: Error, Equatable {
    case encodingFailed
}

/// Pure history/amendment rules: version authority, field-level diffs and the
/// deterministic Codable event payload. No SwiftUI, no SwiftData.
enum AccountHistoryEngine {
    static let fieldChangesFormatVersion = 1

    /// The latest completed version is authoritative and shown by default; an unfinished
    /// amendment never replaces it (Decision 27, AC-025).
    static func latestCompletedVersion(_ versionNumbers: [Int]) -> Int? {
        versionNumbers.max()
    }

    static func stateLabel(completedVersion: Int, latestCompletedVersion: Int) -> String {
        if completedVersion == latestCompletedVersion {
            return AccountVersionState.latestCompleted(version: completedVersion).label
        }
        return AccountVersionState.previousCompleted(version: completedVersion).label
    }

    /// The answer/note diff between a completed snapshot's entries and the amendment's
    /// current working entries, keyed by original commitment id. Answer and note are the
    /// amendable snapshot fields in Phase 1; source-commitment edits are never presented
    /// as changes to completed history (wireframe refinement brief).
    static func diff(
        snapshotEntries: [(commitmentID: UUID, name: String, answer: AccountAnswer, note: String?)],
        workingEntries: [(commitmentID: UUID, answer: AccountAnswer?, note: String?)]
    ) -> [AmendmentFieldChange] {
        let beforeByID = Dictionary(uniqueKeysWithValues: snapshotEntries.map {
            ($0.commitmentID, (name: $0.name, answer: $0.answer, note: $0.note))
        })
        var changes: [AmendmentFieldChange] = []
        for working in workingEntries {
            guard let before = beforeByID[working.commitmentID] else { continue }
            if let afterAnswer = working.answer, afterAnswer != before.answer {
                changes.append(AmendmentFieldChange(
                    fieldKey: "entry.\(working.commitmentID.uuidString).answer",
                    fieldLabel: "Answer",
                    commitmentName: before.name,
                    before: answerLabel(before.answer),
                    after: answerLabel(afterAnswer)
                ))
            }
            if working.note != before.note {
                changes.append(AmendmentFieldChange(
                    fieldKey: "entry.\(working.commitmentID.uuidString).note",
                    fieldLabel: "Note",
                    commitmentName: before.name,
                    before: before.note,
                    after: working.note
                ))
            }
        }
        // Deterministic order: field, then commitment id.
        return changes.sorted { $0.fieldKey < $1.fieldKey }
    }

    static func encodeFieldChanges(_ changes: [AmendmentFieldChange]) throws -> String {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        let payload = AmendmentFieldChangesV1(formatVersion: fieldChangesFormatVersion, changes: changes)
        let data = try encoder.encode(payload)
        guard let json = String(data: data, encoding: .utf8) else {
            throw AccountHistoryEngineError.encodingFailed
        }
        return json
    }

    static func decodeFieldChanges(_ json: String) throws -> [AmendmentFieldChange] {
        guard let data = json.data(using: .utf8) else {
            throw AccountHistoryEngineError.encodingFailed
        }
        let payload = try JSONDecoder().decode(AmendmentFieldChangesV1.self, from: data)
        return payload.changes
    }

    static func answerLabel(_ answer: AccountAnswer) -> String {
        switch answer {
        case .kept: return "Kept"
        case .notKept: return "Not kept"
        case .partlyKept: return "Partly kept"
        }
    }
}
