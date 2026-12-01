import Foundation

extension CivilDate {
    /// Non-throwing construction for calendar-derived components. Out-of-range input
    /// (which a real Calendar never produces) falls back to the Unix epoch date so no
    /// force unwrap or trap is needed anywhere in the app.
    init(uncheckedYear year: Int, month: Int, day: Int) {
        if let valid = try? CivilDate(year: year, month: month, day: day) {
            self = valid
        } else {
            self = CivilDate(uncheckedYear: 1970, month: 1, day: 1)
        }
    }

    /// Today's local civil date in the given calendar. Date-only: no time of day and no
    /// UTC conversion, so travel and clock changes cannot shift the value (Decisions 102-103).
    static func today(calendar: Calendar = .current) -> CivilDate {
        CivilDate(localDate: Date(), calendar: calendar)
    }

    /// The local civil date a DatePicker selection represents in the given calendar.
    init(localDate date: Date, calendar: Calendar = .current) {
        let components = calendar.dateComponents([.year, .month, .day], from: date)
        self.init(
            uncheckedYear: components.year ?? 1970,
            month: components.month ?? 1,
            day: components.day ?? 1
        )
    }

    /// A Date at the start of this civil day for SwiftUI DatePicker bindings.
    func dateForPicker(calendar: Calendar = .current) -> Date {
        calendar.date(from: DateComponents(year: year, month: month, day: day))
            ?? Date(timeIntervalSince1970: 0)
    }
}
