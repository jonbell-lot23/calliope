import Foundation

/// When a reading day ends. Reading at half past midnight belongs to the evening before, so a day runs from
/// this hour to the same hour next morning (4am by default; Settings › Day ends at). Every day total, streak,
/// record, chart and timeline goes through here.
enum ReadingDay {
    static let key = "dayEndsAtHour"
    static let defaultHour = 4
    static let choices = [0, 2, 3, 4, 5]

    /// Tests run with midnight days unless a test sets this; nil means "use the setting".
    nonisolated(unsafe) static var testHour: Int? = 0

    static var endsAtHour: Int {
        if NSClassFromString("XCTestCase") != nil, let t = testHour { return t }
        let d = UserDefaults.standard
        return d.object(forKey: key) == nil ? defaultHour : min(23, max(0, d.integer(forKey: key)))
    }

    /// An instant moved back by the boundary, so the ordinary calendar day it lands in is its reading day.
    static func shift(_ d: Date, hour: Int = endsAtHour) -> Date { d.addingTimeInterval(-Double(hour) * 3600) }

    /// The reading day an instant belongs to, as a day key ("2026-12-21").
    static func key(_ d: Date, calendar: Calendar, hour: Int = endsAtHour) -> String { Streaks.key(shift(d, hour: hour), calendar: calendar) }

    /// When a reading day starts (its date's calendar day, plus the boundary).
    static func start(of day: Date, calendar: Calendar, hour: Int = endsAtHour) -> Date {
        calendar.date(byAdding: .hour, value: hour, to: calendar.startOfDay(for: day)) ?? day
    }

    /// The reading day `d` falls in, as the calendar date of that day (midnight).
    static func day(of d: Date, calendar: Calendar, hour: Int = endsAtHour) -> Date { calendar.startOfDay(for: shift(d, hour: hour)) }

    static func label(_ hour: Int) -> String { hour == 0 ? "Midnight" : "\(hour)am" }
}
