import Foundation

/// One imported movement, as the suggestion rules see it.
///
/// A value, not a record: the caller reads the register and hands this in, which is what keeps the
/// rules independent of the store.
struct SuggestableMovement: Equatable, Sendable, Identifiable {
    let id: UUID
    let amountCanonical: String
    let currencyCode: String
    let date: CivilDate
    /// The text the statement carried, if any. Used only to recognise a commitment's name.
    let description: String
    /// Set when the movement already names a commitment. Such a movement is never suggested.
    let linkedCommitmentID: UUID?
}

/// One commitment occurrence a movement could belong to.
struct SuggestableOccurrence: Equatable, Sendable, Identifiable {
    let commitmentID: UUID
    let commitmentName: String
    let occurrenceDate: CivilDate
    let amountCanonical: String
    let currencyCode: String

    /// Stable inside one movement's suggestion list.
    var id: String { "\(commitmentID.uuidString)-\(occurrenceDate.iso8601)" }
}

/// Why a suggestion was made. Named facts, never a score (AC-1).
enum SuggestionReason: Equatable, Sendable {
    /// The amount is the same.
    case sameAmount
    /// The movement sits within the date window of the occurrence, with how many days away it is.
    case nearDate(daysApart: Int)
    /// The statement text carries the commitment's name.
    case descriptionNamesCommitment
}

/// How sure the rule is, in a word (AC-1). Never a number: a score invites treating a guess as a fact.
enum SuggestionConfidence: String, Equatable, Sendable {
    /// The amount matches and at least one other fact agrees.
    case likely
    /// The amount matches and nothing else does.
    case possible
}

/// One suggestion, ready to be shown and confirmed.
struct CommitmentSuggestion: Equatable, Sendable, Identifiable {
    let occurrence: SuggestableOccurrence
    let reasons: [SuggestionReason]
    let confidence: SuggestionConfidence

    var id: String { occurrence.id }

    /// The reason in a line, for the row that shows it.
    var reasonText: String {
        reasons.map { reason in
            switch reason {
            case .sameAmount:
                return "the same amount"
            case .nearDate(let days):
                return days == 0 ? "due that day" : "due \(days) day\(days == 1 ? "" : "s") away"
            case .descriptionNamesCommitment:
                return "the description names it"
            }
        }.joined(separator: ", ")
    }
}

/// Which commitment an imported movement might belong to (FIN-399, issue #399).
///
/// Values in, suggestions out: no store reads, no clock, no writing. The caller hands in the
/// movement, the occurrences that could match it and what the person has already ignored for that
/// movement, and gets back at most a few suggestions, each saying why and how sure it is.
///
/// Nothing here links anything. A suggestion is confirmed by the person and then goes through the
/// same path a manual link does, which is why this type never touches the store (AC-2).
enum CommitmentSuggestionRules {
    /// The most suggestions one movement gets. More than a few is a list to read, not a choice.
    static let maximumSuggestions = 3

    /// How far from the occurrence date a movement may sit and still be suggested on the date.
    static let dayWindow = 5

    /// A commitment name shorter than this is not looked for in a description: two letters appear in
    /// almost any statement line.
    static let minimumNameLengthForDescriptionMatch = 3

    /// The suggestions for one movement, best first. Empty when nothing fits, which the caller says
    /// in words rather than showing an empty list (AC-3).
    static func suggestions(
        for movement: SuggestableMovement,
        among occurrences: [SuggestableOccurrence],
        ignoring ignoredCommitmentIDs: Set<UUID> = []
    ) -> [CommitmentSuggestion] {
        // A movement that already names a commitment is not guessed at (AC-1, AC-7).
        guard movement.linkedCommitmentID == nil else { return [] }

        let candidates = occurrences.compactMap { occurrence -> CommitmentSuggestion? in
            guard occurrence.currencyCode == movement.currencyCode,
                  occurrence.amountCanonical == movement.amountCanonical,
                  !ignoredCommitmentIDs.contains(occurrence.commitmentID)
            else { return nil }

            var reasons: [SuggestionReason] = [.sameAmount]

            let daysApart = distanceInDays(from: movement.date, to: occurrence.occurrenceDate)
            if daysApart <= dayWindow {
                reasons.append(.nearDate(daysApart: daysApart))
            }

            if namesCommitment(movement.description, occurrence.commitmentName) {
                reasons.append(.descriptionNamesCommitment)
            }

            let confidence: SuggestionConfidence = reasons.count > 1 ? .likely : .possible
            return CommitmentSuggestion(occurrence: occurrence, reasons: reasons, confidence: confidence)
        }

        // Likely before possible, then the closest date, then the name, so the order is stable and a
        // person sees the same list twice.
        let ordered = candidates.sorted { lhs, rhs in
            if lhs.confidence != rhs.confidence { return lhs.confidence == .likely }
            let lhsDays = daysFromMovement(lhs, movement)
            let rhsDays = daysFromMovement(rhs, movement)
            if lhsDays != rhsDays { return lhsDays < rhsDays }
            return lhs.occurrence.commitmentName.localizedStandardCompare(rhs.occurrence.commitmentName) == .orderedAscending
        }

        return Array(ordered.prefix(maximumSuggestions))
    }

    // MARK: - The facts

    /// Whole days between two dates, ignoring direction. A movement a day early and a day late are
    /// equally near, because a statement's posting date is not the day the money moved.
    static func distanceInDays(from first: CivilDate, to second: CivilDate) -> Int {
        abs(dayNumber(first) - dayNumber(second))
    }

    /// True when the statement text carries the commitment's name, ignoring case, punctuation and
    /// spacing. A name too short to be distinctive is never matched.
    static func namesCommitment(_ description: String, _ commitmentName: String) -> Bool {
        let name = normalised(commitmentName)
        guard name.count >= minimumNameLengthForDescriptionMatch else { return false }
        return normalised(description).contains(name)
    }

    // MARK: - Pure helpers

    private static func daysFromMovement(_ suggestion: CommitmentSuggestion, _ movement: SuggestableMovement) -> Int {
        distanceInDays(from: movement.date, to: suggestion.occurrence.occurrenceDate)
    }

    /// Letters and digits only, lowercased. "Checkers 67" and "CHECKERS-67" are the same name.
    private static func normalised(_ text: String) -> String {
        text.lowercased().unicodeScalars.filter { CharacterSet.alphanumerics.contains($0) }.map(String.init).joined()
    }

    /// Days since 1970-01-01 for a civil date, so two dates can be compared without a calendar, a
    /// time zone or a clock. Howard Hinnant's civil-from-days algorithm, inverted.
    private static func dayNumber(_ date: CivilDate) -> Int {
        var year = date.year
        let month = date.month
        let day = date.day
        year -= month <= 2 ? 1 : 0
        let era = (year >= 0 ? year : year - 399) / 400
        let yearOfEra = year - era * 400
        let monthIndex = (month + 9) % 12
        let dayOfYear = (153 * monthIndex + 2) / 5 + day - 1
        let dayOfEra = yearOfEra * 365 + yearOfEra / 4 - yearOfEra / 100 + dayOfYear
        return era * 146_097 + dayOfEra - 719_468
    }
}
