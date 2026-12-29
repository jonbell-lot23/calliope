import Foundation

/// Today's reading as visits on a day track: sessions from every device, joined when they run into each other
/// (a pause under two minutes, or the Mac and iPhone overlapping), glances under 20 seconds left out.
enum TodayTimeline {
    struct Visit: Equatable, Sendable {
        var start: Date
        var end: Date
        /// Active seconds.
        var seconds: Double
        var pages: Int
        var books: [String]
        var devices: [ActivityDevice]
        /// Still going (ended moments ago); it grows with the clock.
        var live = false
        /// The part of `seconds` spent listening, and when.
        var listenSeconds: Double = 0
        var listened: [ClosedRange<Date>] = []

        var listenShare: Double { seconds > 0 ? min(1, listenSeconds / seconds) : 0 }
    }

    static let joinGap = SittingSnapshot.joinGap
    static let minimumSeconds = SittingSnapshot.minimumSeconds

    /// The reading day an instant falls in, start to end (4am to 4am by default).
    static func bounds(_ day: Date, calendar c: Calendar) -> ClosedRange<Date> {
        let start = ReadingDay.start(of: ReadingDay.day(of: day, calendar: c), calendar: c)
        return start...(c.date(byAdding: .day, value: 1, to: start) ?? start.addingTimeInterval(86400))
    }

    /// The visits of the reading day `day` falls in. A session belongs to the day it started in.
    static func visits(_ sessions: [ReadingSession], day: Date, now: Date = .now, calendar c: Calendar) -> [Visit] {
        let b = bounds(day, calendar: c)
        let dayStart = b.lowerBound, dayEnd = b.upperBound
        let today = sessions.filter { $0.start >= dayStart && $0.start < dayEnd }.sorted { $0.start < $1.start }
        var out: [Visit] = []
        for s in today {
            let start = s.start, end = min(s.end, dayEnd)
            let title = s.bookTitle.map { [$0] } ?? []
            let listen = s.mode == .listen, heard = listen && end > start ? [start...end] : []
            if var last = out.last, start.timeIntervalSince(last.end) < joinGap {
                last.end = max(last.end, end)
                last.seconds += s.activeSeconds
                last.pages += s.pagesAdvanced
                if listen { last.listenSeconds += s.activeSeconds }
                last.listened += heard
                for t in title where !last.books.contains(t) { last.books.append(t) }
                if !last.devices.contains(s.device) { last.devices.append(s.device) }
                out[out.count - 1] = last
            } else {
                out.append(Visit(start: start, end: end, seconds: s.activeSeconds, pages: s.pagesAdvanced, books: title, devices: [s.device],
                                 listenSeconds: listen ? s.activeSeconds : 0, listened: heard))
            }
        }
        out = out.filter { $0.seconds >= minimumSeconds }
        if var last = out.last, b.contains(now), now.timeIntervalSince(last.end) < 90 {
            last.live = true
            last.end = max(last.end, now)
            out[out.count - 1] = last
        }
        return out
    }

    /// The whole reading day, boundary to boundary (4am to 4am by default), so late-night reading sits at the
    /// right-hand end rather than wrapping.
    static func range(_ visits: [Visit], day: Date, calendar c: Calendar) -> ClosedRange<Date> { bounds(day, calendar: c) }

    /// Where a time sits across a track `width` wide.
    static func x(_ t: Date, in r: ClosedRange<Date>, width: Double) -> Double {
        let span = r.upperBound.timeIntervalSince(r.lowerBound)
        guard span > 0 else { return 0 }
        return min(width, max(0, t.timeIntervalSince(r.lowerBound) / span * width))
    }

    /// Where the listening in a visit sits on the track, kept inside the visit's own frame.
    static func listenFrames(_ v: Visit, in r: ClosedRange<Date>, width: Double, minWidth: Double = 6) -> [(x: Double, width: Double)] {
        let f = frame(v, in: r, width: width, minWidth: minWidth)
        if v.listenShare >= 1 { return [f] }
        return v.listened.map { l in
            let a = min(max(f.x, x(l.lowerBound, in: r, width: width)), f.x + f.width)
            let b = min(max(a, x(l.upperBound, in: r, width: width)), f.x + f.width)
            return (a, b - a)
        }
    }

    /// A visit's place and width on the track; short visits keep `minWidth` so they stay visible.
    static func frame(_ v: Visit, in r: ClosedRange<Date>, width: Double, minWidth: Double = 6) -> (x: Double, width: Double) {
        let a = x(v.start, in: r, width: width), b = x(v.end, in: r, width: width)
        let w = max(minWidth, b - a)
        return (min(a, max(0, width - w)), w)
    }

    /// "4 sessions today · 37 min · longest 18 min", or a calm line for an empty day.
    static func summary(_ visits: [Visit], today: Bool = true) -> String {
        guard !visits.isEmpty else { return today ? "No reading yet today" : "No reading that day" }
        let total = visits.reduce(0) { $0 + $1.seconds }
        let longest = visits.map(\.seconds).max() ?? 0
        let n = visits.count
        var parts = ["\(n) \(n == 1 ? "session" : "sessions")" + (today ? " today" : ""), minutes(total)]
        if n > 1 { parts.append("longest " + minutes(longest)) }
        return parts.joined(separator: " · ")
    }

    /// "9:42–10:01 · Tomorrow, and Tomorrow, and Tomorrow · 19 min · 12 pages · iPhone"
    static func detail(_ v: Visit, calendar c: Calendar) -> String {
        let f = DateFormatter(); f.calendar = c; f.timeZone = c.timeZone; f.dateFormat = "h:mm"
        var parts = ["\(f.string(from: v.start))–\(v.live ? "now" : f.string(from: v.end))"]
        if !v.books.isEmpty { parts.append(v.books.joined(separator: ", ")) }
        parts.append(minutes(v.seconds))
        if v.pages > 0 { parts.append("\(v.pages) \(v.pages == 1 ? "page" : "pages")") }
        parts.append(v.devices.map { $0 == .mac ? "Mac" : "iPhone" }.joined(separator: " + "))
        return parts.joined(separator: " · ")
    }

    /// "22m", "1h 5m", "<1m": short enough to sit inside a block.
    static func minutesShort(_ seconds: Double) -> String {
        let m = Int((seconds / 60).rounded())
        if m < 1 { return "<1m" }
        return m < 60 ? "\(m)m" : (m % 60 == 0 ? "\(m / 60)h" : "\(m / 60)h \(m % 60)m")
    }

    static func minutes(_ seconds: Double) -> String {
        let m = Int((seconds / 60).rounded())
        if m < 1 { return "under a minute" }
        if m < 60 { return "\(m) min" }
        return m % 60 == 0 ? "\(m / 60) h" : "\(m / 60) h \(m % 60) min"
    }

    /// Hour labels for the track: 6a 9a noon 3p 6p 9p (and earlier ones if the track starts earlier).
    static func labels(in r: ClosedRange<Date>, calendar c: Calendar) -> [(Date, String)] {
        var out: [(Date, String)] = []
        var t = c.dateInterval(of: .hour, for: r.lowerBound)?.start ?? r.lowerBound
        while t < r.upperBound {
            let h = c.component(.hour, from: t)
            if h % 3 == 0 { out.append((t, h == 12 ? "noon" : h == 0 ? "12a" : h < 12 ? "\(h)a" : "\(h - 12)p")) }
            t = c.date(byAdding: .hour, value: 1, to: t)!
        }
        return out
    }
}

/// The year-of-reading grid starts where the reading data does: the weeks from the first day read to now,
/// or the most recent weeks that fit.
enum ReadingSpan {
    static func weeks(days: [String: ActivityTotals], today: Date = .now, calendar c: Calendar, fitting: Int) -> Int {
        let first = days.filter { $0.value.seconds > 0 }.keys.compactMap { Streaks.date($0, calendar: c) }.min()
        guard let first,
              let a = c.dateInterval(of: .weekOfYear, for: first)?.start,
              let b = c.dateInterval(of: .weekOfYear, for: ReadingDay.day(of: today, calendar: c))?.start else { return 1 }
        let n = (c.dateComponents([.weekOfYear], from: a, to: b).weekOfYear ?? 0) + 1
        return max(1, min(n, fitting))
    }
}

/// The four parts of a reading day, by the clock: morning 3am–noon, afternoon noon–5pm, evening 5–9pm, and
/// night 9pm–3am (night runs past midnight to 3am, as a reading day does).
enum DayPart: Int, CaseIterable, Sendable {
    case morning, afternoon, evening, night

    static func of(_ d: Date, calendar c: Calendar) -> DayPart {
        switch c.component(.hour, from: d) {
        case 3..<12: .morning
        case 12..<17: .afternoon
        case 17..<21: .evening
        default: .night
        }
    }

    var name: String {
        switch self {
        case .morning: "Morning"
        case .afternoon: "Afternoon"
        case .evening: "Evening"
        case .night: "Night"
        }
    }

    /// "3am–noon", for the part's heading.
    var hours: String {
        switch self {
        case .morning: "3am–noon"
        case .afternoon: "noon–5pm"
        case .evening: "5–9pm"
        case .night: "9pm–3am"
        }
    }

    /// The clock hours the part spans, from the start of its reading day's date (night runs to 27, 3am next day).
    var span: (from: Int, to: Int) {
        switch self {
        case .morning: (3, 12)
        case .afternoon: (12, 17)
        case .evening: (17, 21)
        case .night: (21, 27)
        }
    }

    /// The part's stretch of time on the reading day `day` (any instant inside that day).
    func range(on day: Date, calendar c: Calendar) -> ClosedRange<Date> {
        let date = ReadingDay.day(of: day, calendar: c)
        let a = c.date(byAdding: .hour, value: span.from, to: date) ?? date
        let b = c.date(byAdding: .hour, value: span.to, to: date) ?? date
        return a...b
    }

    /// A day's visits by part, in day order; parts with no reading are left out.
    static func split(_ visits: [TodayTimeline.Visit], calendar c: Calendar) -> [(part: DayPart, visits: [TodayTimeline.Visit])] {
        let groups = Dictionary(grouping: visits) { of($0.start, calendar: c) }
        return allCases.compactMap { p in groups[p].map { (p, $0.sorted { $0.start < $1.start }) } }
    }
}
