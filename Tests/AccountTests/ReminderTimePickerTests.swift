import Foundation
import Testing
@testable import Account

/// Stage 3 evidence (AC-001): the picker transport between the stored canonical
/// wall-clock time and the Date a DatePicker edits does not drift or impose a time.
struct ReminderTimePickerTests {
    @Test
    func anUnsetTimeStartsTheNewPickerAtEighteenHundred() {
        let date = ReminderTimePicker.displayDate(for: "")
        #expect(ReminderTimePicker.canonicalString(for: date) == "18:00")
    }

    @Test
    func aChosenTimeRoundTripsThroughThePicker() {
        for time in ["00:00", "07:30", "12:05", "23:59"] {
            let date = ReminderTimePicker.displayDate(for: time)
            #expect(ReminderTimePicker.canonicalString(for: date) == time)
        }
    }
}
