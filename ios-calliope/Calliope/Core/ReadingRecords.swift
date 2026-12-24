import Foundation

/// Your reading records and how close today, this week and this year are to beating them. Pure, from the
/// activity summary, so every rule is a unit test.
struct ReadingRecords: Equatable, Sendable {
    enum Unit: Equatable, Sendable { case minutes, days, pages, books }

    struct Record: Equatable, Sendable, Identifiable {
        var id: String
        var title: String
        /// The best before the current period (today, this week, this run, this year).
        var best: Double
        /// The current period so far.
        var current: Double
        var unit: Unit
        /// When the best was set ("12 Nov"), if known.
        var bestOn: String?
        /// The current period has beaten the record.
        var broken: Bool { current > best && current > 0 }
        var progress: Double { best > 0 ? min(1, current / best) : (current > 0 ? 1 : 0) }
        var toGo: Double { max(0, best - current) }
    }

    struct Point: Equatable, Sendable { var day: Int; var value: Double }

    var today = 0.0
    var bestDay = 0.0
    var bestDayOn: String?
    var records: [Record] = []
    /// Minutes for each day of this week and last, first weekday first.
    var thisWeek: [Double] = Array(repeating: 0, count: 7)
    var lastWeek: [Double] = Array(repeating: 0, count: 7)
    var weekdayLabels: [String] = []
    /// Pages read so far this year, by day of the year (1-based), cumulative.
    var pagesThisYear: [Point] = []
    /// Last year's pages by the same day, for the pace line, and its total.
    var lastYearPages = 0.0
    var daysInYear = 365
    var dayOfYear = 1
    var hasAnyReading = false

    static func build(summary: ActivitySummary, log: ActivityLog, sittings: [Sitting] = [], today now: Date = .now,
                      calendar c: Calendar, finishedElsewhere: [FinishedElsewhere] = [],
                      finishedNow: [Date]? = nil) -> ReadingRecords {
        var r = ReadingRecords()
        let instant = now
        // Days are reading days (ending at 4am by default): work from the moment moved back by that much.
        let now = ReadingDay.shift(instant)
        let todayKey = Streaks.key(now, calendar: c)
        let days = summary.days
        r.hasAnyReading = days.values.contains { $0.seconds > 0 }
        let df = DateFormatter(); df.calendar = c; df.timeZone = c.timeZone; df.dateFormat = "d MMM"
        func label(_ key: String) -> String? { Streaks.date(key, calendar: c).map(df.string) }

        // Longest day (minutes) and most pages in a day: today against every day before it.
        r.today = (days[todayKey]?.seconds ?? 0) / 60
        let before = days.filter { $0.key < todayKey }
        if let best = before.max(by: { $0.value.seconds < $1.value.seconds }) {
            r.bestDay = best.value.seconds / 60; r.bestDayOn = label(best.key)
        }
        r.records.append(Record(id: "day", title: "Longest day", best: r.bestDay, current: r.today, unit: .minutes, bestOn: r.bestDayOn))

        // Longest session: today's longest sitting against every one before today.
        let startOfToday = c.startOfDay(for: now)
        let earlier = sittings.filter { $0.start < startOfToday }
        let longest = earlier.max { $0.seconds < $1.seconds }
        r.records.append(Record(id: "sitting", title: "Longest session", best: (longest?.seconds ?? 0) / 60,
                                current: (sittings.filter { $0.start >= startOfToday }.map(\.seconds).max() ?? 0) / 60,
                                unit: .minutes, bestOn: longest.map { df.string(from: $0.start) }))

        let streak = Double(Streaks.current(log, today: instant, calendar: c))
        // The longest run that isn't the one going on now.
        var pastLog = log
        if streak > 0 {
            // The run ends today, or yesterday when today hasn't counted yet.
            let end = Streaks.todayCounts(log, today: instant, calendar: c) ? c.startOfDay(for: now)
                : (c.date(byAdding: .day, value: -1, to: c.startOfDay(for: now)) ?? now)
            for i in 0..<Int(streak) {
                if let d = c.date(byAdding: .day, value: -i, to: end) { pastLog.days[Streaks.key(d, calendar: c)] = nil }
            }
        }
        r.records.append(Record(id: "streak", title: "Longest streak", best: Double(Streaks.longest(pastLog, calendar: c)),
                                current: streak, unit: .days))

        let pagesBest = before.max { $0.value.pages < $1.value.pages }
        r.records.append(Record(id: "pages", title: "Most pages in a day", best: Double(pagesBest?.value.pages ?? 0),
                                current: Double(days[todayKey]?.pages ?? 0), unit: .pages,
                                bestOn: (pagesBest?.value.pages ?? 0) > 0 ? pagesBest.flatMap { label($0.key) } : nil))

        // Best week: this week so far against every earlier week.
        func weekStart(_ d: Date) -> Date { c.dateInterval(of: .weekOfYear, for: d)?.start ?? c.startOfDay(for: d) }
        let thisWeekStart = weekStart(now)
        var weeks: [Date: Double] = [:]
        for (k, t) in days { if let d = Streaks.date(k, calendar: c) { weeks[weekStart(d), default: 0] += t.seconds / 60 } }
        let pastWeeks = weeks.filter { $0.key < thisWeekStart }
        let bestWeek = pastWeeks.max { $0.value < $1.value }
        r.records.append(Record(id: "week", title: "Best week", best: bestWeek?.value ?? 0, current: weeks[thisWeekStart] ?? 0,
                                unit: .minutes, bestOn: bestWeek.map { "week of " + df.string(from: $0.key) }))

        // Books finished this year against the best earlier year.
        let year = c.component(.year, from: now)
        var byYear: [Int: Int] = [:]
        // From what's finished now (so un-finishing a book takes it out), else from the sessions.
        if let finishedNow {
            for d in finishedNow { byYear[c.component(.year, from: d), default: 0] += 1 }
        } else {
            for b in summary.books.values {
                if let f = b.finishedOn, let d = Streaks.date(f, calendar: c) { byYear[c.component(.year, from: d), default: 0] += 1 }
            }
        }
        // Books finished outside Calliope count too.
        for f in finishedElsewhere { byYear[c.component(.year, from: f.finishedOn), default: 0] += 1 }
        let bestYear = byYear.filter { $0.key < year }.max { $0.value < $1.value }
        r.records.append(Record(id: "books", title: "Books finished this year", best: Double(bestYear?.value ?? 0),
                                current: Double(byYear[year] ?? 0), unit: .books, bestOn: bestYear.map { "in \($0.key)" }))

        // This week and last, day by day.
        r.weekdayLabels = (0..<7).map { i in
            let d = c.date(byAdding: .day, value: i, to: thisWeekStart) ?? thisWeekStart
            return String(d.formatted(.dateTime.weekday(.abbreviated)).prefix(3))
        }
        for i in 0..<7 {
            if let d = c.date(byAdding: .day, value: i, to: thisWeekStart) { r.thisWeek[i] = (days[Streaks.key(d, calendar: c)]?.seconds ?? 0) / 60 }
            if let d = c.date(byAdding: .day, value: i - 7, to: thisWeekStart) { r.lastWeek[i] = (days[Streaks.key(d, calendar: c)]?.seconds ?? 0) / 60 }
        }

        // Pages this year, cumulative, and last year's total for the pace line.
        let jan1 = c.date(from: DateComponents(year: year, month: 1, day: 1)) ?? now
        r.daysInYear = c.range(of: .day, in: .year, for: now)?.count ?? 365
        r.dayOfYear = c.ordinality(of: .day, in: .year, for: now) ?? 1
        var total = 0.0
        for i in 0..<r.dayOfYear {
            guard let d = c.date(byAdding: .day, value: i, to: jan1) else { continue }
            total += Double(days[Streaks.key(d, calendar: c)]?.pages ?? 0)
            r.pagesThisYear.append(Point(day: i + 1, value: total))
        }
        r.lastYearPages = Double(days.filter { $0.key.hasPrefix("\(year - 1)-") }.values.reduce(0) { $0 + $1.pages })
        return r
    }

    /// "56 min to a new record", "New record!", or how to start.
    var heroLine: String {
        if !hasAnyReading { return "Read for 5 minutes to set your first record." }
        if bestDay == 0 { return today > 0 ? "Your first day: every minute is a record." : "Read today to set your first record." }
        if today > bestDay { return "A new record. Every minute from here adds to it." }
        let left = Int((bestDay - today).rounded(.up))
        return "\(left) min to beat your best day."
    }
}

/// This year's books, in Calliope and elsewhere: how many started and how many finished, each counted once.
enum YearBooks {
    static func counts(summary: ActivitySummary, mind: MindList, year: Int, calendar c: Calendar,
                       finishedNow: [(title: String, on: Date)]? = nil) -> (started: Int, finished: Int) {
        func key(_ t: String) -> String { MindList.key(title: t, author: "") }
        var started = Set<String>(), finished = Set<String>()
        for b in summary.books.values {
            if let f = b.firstRead, c.component(.year, from: f) == year { started.insert(key(b.title)) }
            if finishedNow == nil, let f = b.finishedOn, let d = Streaks.date(f, calendar: c), c.component(.year, from: d) == year {
                finished.insert(key(b.title)); started.insert(key(b.title))
            }
        }
        for f in finishedNow ?? [] where c.component(.year, from: f.on) == year {
            finished.insert(key(f.title)); started.insert(key(f.title))
        }
        for e in mind.elsewhere ?? [] where c.component(.year, from: e.recordedOn) == year { started.insert(key(e.title)) }
        for f in mind.finished ?? [] where c.component(.year, from: f.finishedOn) == year {
            finished.insert(key(f.title)); started.insert(key(f.title))
        }
        return (started.count, finished.count)
    }
}
