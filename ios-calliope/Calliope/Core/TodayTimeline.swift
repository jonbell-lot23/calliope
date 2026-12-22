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
    }

    static let joinGap = SittingSnapshot.joinGap
    static let minimumSeconds = SittingSnapshot.minimumSeconds

    static func visits(_ sessions: [ReadingSession], day: Date, now: Date = .now, calendar c: Calendar) -> [Visit] {
        let dayStart = c.startOfDay(for: day)
        guard let dayEnd = c.date(byAdding: .day, value: 1, to: dayStart) else { return [] }
        let today = sessions.filter { $0.end > dayStart && $0.start < dayEnd }.sorted { $0.start < $1.start }
        var out: [Visit] = []
        for s in today {
            let start = max(s.start, dayStart), end = min(s.end, dayEnd)
            let title = s.bookTitle.map { [$0] } ?? []
            if var last = out.last, start.timeIntervalSince(last.end) < joinGap {
                last.end = max(last.end, end)
                last.seconds += s.activeSeconds
                last.pages += s.pagesAdvanced
                for t in title where !last.books.contains(t) { last.books.append(t) }
                if !last.devices.contains(s.device) { last.devices.append(s.device) }
                out[out.count - 1] = last
            } else {
                out.append(Visit(start: start, end: end, seconds: s.activeSeconds, pages: s.pagesAdvanced, books: title, devices: [s.device]))
            }
        }
        out = out.filter { $0.seconds >= minimumSeconds }
        if var last = out.last, c.isDate(now, inSameDayAs: dayStart), now.timeIntervalSince(last.end) < 90 {
            last.live = true
            last.end = max(last.end, now)
            out[out.count - 1] = last
        }
        return out
    }

    /// 6am to midnight, stretched to whole hours to take in anything earlier.
    static func range(_ visits: [Visit], day: Date, calendar c: Calendar) -> ClosedRange<Date> {
        let dayStart = c.startOfDay(for: day)
        var lo = c.date(byAdding: .hour, value: 6, to: dayStart)!
        let hi = c.date(byAdding: .day, value: 1, to: dayStart)!
        if let first = visits.map(\.start).min(), first < lo {
            lo = c.dateInterval(of: .hour, for: first)?.start ?? first
        }
        return lo...hi
    }

    /// Where a time sits across a track `width` wide.
    static func x(_ t: Date, in r: ClosedRange<Date>, width: Double) -> Double {
        let span = r.upperBound.timeIntervalSince(r.lowerBound)
        guard span > 0 else { return 0 }
        return min(width, max(0, t.timeIntervalSince(r.lowerBound) / span * width))
    }

    /// A visit's place and width on the track; short visits keep `minWidth` so they stay visible.
    static func frame(_ v: Visit, in r: ClosedRange<Date>, width: Double, minWidth: Double = 6) -> (x: Double, width: Double) {
        let a = x(v.start, in: r, width: width), b = x(v.end, in: r, width: width)
        let w = max(minWidth, b - a)
        return (min(a, max(0, width - w)), w)
    }

    /// "4 sessions today · 37 min · longest 18 min", or a calm line for an empty day.
    static func summary(_ visits: [Visit]) -> String {
        guard !visits.isEmpty else { return "No reading yet today" }
        let total = visits.reduce(0) { $0 + $1.seconds }
        let longest = visits.map(\.seconds).max() ?? 0
        let n = visits.count
        var parts = ["\(n) \(n == 1 ? "session" : "sessions") today", minutes(total)]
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
              let b = c.dateInterval(of: .weekOfYear, for: today)?.start else { return 1 }
        let n = (c.dateComponents([.weekOfYear], from: a, to: b).weekOfYear ?? 0) + 1
        return max(1, min(n, fitting))
    }
}
