import Foundation

// Sittings: how long each stretch of reading lasts. Streaks count days; this counts minutes per sitting, so the
// number to grow is the length of each one. Foundation only, and free of the app's types: the apps write a
// snapshot (SittingShare), the widgets read it.

/// One unbroken stretch of reading (or listening), on any device.
struct Sitting: Codable, Equatable, Sendable {
    var start: Date
    var end: Date
    /// Active seconds: idle stretches are already left out by the recorder.
    var seconds: Double
    var listening: Bool
    var book: String?

    var minutes: Double { seconds / 60 }
}

/// What the apps hand the widgets: recent sittings, newest last.
struct SittingSnapshot: Codable, Equatable, Sendable {
    var v = 1
    var updated: Date
    var sittings: [Sitting]

    /// Sittings shorter than this are a glance at the app, not reading.
    static let minimumSeconds: Double = 20
    /// Sessions this close together are one sitting: a book or mode switch, or a short pause.
    static let joinGap: Double = 120
    /// How far back the snapshot reaches: sixteen weeks, for the trend.
    static let keepDays = 16 * 7
}

/// The numbers the widgets show, for one choice of what counts.
struct SittingStats: Sendable {
    let all: [Sitting]
    let now: Date
    let calendar: Calendar

    init(_ snapshot: SittingSnapshot, includeListening: Bool, now: Date = Date(), calendar: Calendar = .current) {
        all = snapshot.sittings.filter { includeListening || !$0.listening }.sorted { $0.start < $1.start }
        self.now = now
        self.calendar = calendar
    }

    var isEmpty: Bool { all.isEmpty }
    var last: Sitting? { all.last }

    /// Sittings that started in the last `days` days, ending `offset` days ago.
    func window(days: Int, offset: Int = 0) -> [Sitting] {
        let end = now.addingTimeInterval(-Double(offset) * 86400)
        let start = end.addingTimeInterval(-Double(days) * 86400)
        return all.filter { $0.start > start && $0.start <= end }
    }

    static func mean(_ s: [Sitting]) -> Double? { s.isEmpty ? nil : s.map(\.minutes).reduce(0, +) / Double(s.count) }

    static func median(_ s: [Sitting]) -> Double? {
        guard !s.isEmpty else { return nil }
        let m = s.map(\.minutes).sorted()
        return m.count % 2 == 1 ? m[m.count / 2] : (m[m.count / 2 - 1] + m[m.count / 2]) / 2
    }

    /// Average minutes per sitting this week, and the week before.
    var weekAverage: Double? { Self.mean(window(days: 7)) }
    var priorWeekAverage: Double? { Self.mean(window(days: 7, offset: 7)) }
    var weekMedian: Double? { Self.median(window(days: 7)) }
    var weekCount: Int { window(days: 7).count }
    var weekLongest: Sitting? { window(days: 7).max { $0.seconds < $1.seconds } }

    /// Sittings this week that reached the goal.
    func weekReached(goal: Double) -> Int { window(days: 7).filter { $0.minutes >= goal }.count }

    /// The most recent `n` sittings, oldest first.
    func recent(_ n: Int) -> [Sitting] { Array(all.suffix(n)) }

    /// Average minutes per sitting for each of the last `weeks` weeks (Monday-start), oldest first; nil where
    /// there was no reading.
    func weekly(_ weeks: Int) -> [Double?] {
        var cal = calendar
        cal.firstWeekday = 2
        guard let thisWeek = cal.dateInterval(of: .weekOfYear, for: now)?.start else { return [] }
        return (0..<weeks).reversed().map { back in
            let start = cal.date(byAdding: .weekOfYear, value: -back, to: thisWeek)!
            let end = cal.date(byAdding: .weekOfYear, value: 1, to: start)!
            return Self.mean(all.filter { $0.start >= start && $0.start < end })
        }
    }

    /// Bucket edges in minutes for the shape of the last 30 days.
    static let buckets: [(label: String, from: Double, to: Double)] = [
        ("<2", 0, 2), ("2–5", 2, 5), ("5–10", 5, 10), ("10–20", 10, 20), ("20–40", 20, 40), ("40+", 40, .infinity),
    ]

    func shape(days: Int = 30) -> [Int] {
        let w = window(days: days)
        return Self.buckets.map { b in w.filter { $0.minutes >= b.from && $0.minutes < b.to }.count }
    }

    /// A next sitting to aim for: a little past the recent typical sitting, never past the goal, in whole minutes.
    func nextTarget(goal: Double) -> Double {
        let typical = Self.median(recent(10)) ?? 0
        let step = max(typical * 1.25, typical + 1)
        return min(goal, max(2, step.rounded(.up)))
    }
}

/// Minutes as people say them: "45s", "4m", "12m", "1h 05m".
enum SittingFormat {
    static func short(_ minutes: Double) -> String {
        let s = Int((minutes * 60).rounded())
        if s < 60 { return "\(s)s" }
        if s < 3600 {
            let m = Double(s) / 60
            return m < 10 ? String(format: "%.1fm", m).replacingOccurrences(of: ".0m", with: "m") : "\(Int(m.rounded()))m"
        }
        return String(format: "%dh %02dm", s / 3600, (s % 3600) / 60)
    }

    /// The big number alone, without its unit: "4.5", "12", "1:05".
    static func number(_ minutes: Double) -> String {
        if minutes >= 60 { let m = Int(minutes.rounded()); return String(format: "%d:%02d", m / 60, m % 60) }
        if minutes < 10 { return String(format: "%.1f", minutes).replacingOccurrences(of: ".0", with: "") }
        return "\(Int(minutes.rounded()))"
    }

    static func unit(_ minutes: Double) -> String { minutes >= 60 ? "h" : "min" }
}

/// Where the snapshot lives: the app group the app and its widgets share. The Mac group carries the team
/// prefix, which macOS accepts without a registered group.
enum SittingFile {
    #if os(iOS)
    static let group = "group.com.lot23.calliope"
    #else
    static let group = "P53TP5M578.com.lot23.calliope"
    #endif

    static var url: URL? {
        FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: group)?
            .appendingPathComponent("sittings.json")
    }

    private static var decoder: JSONDecoder { let d = JSONDecoder(); d.dateDecodingStrategy = .iso8601; return d }
    private static var encoder: JSONEncoder { let e = JSONEncoder(); e.dateEncodingStrategy = .iso8601; return e }

    static func load() -> SittingSnapshot? {
        guard let url, let d = try? Data(contentsOf: url) else { return nil }
        return try? decoder.decode(SittingSnapshot.self, from: d)
    }

    /// Writes the snapshot if it changed. Returns whether it did.
    @discardableResult
    static func save(_ s: SittingSnapshot) -> Bool {
        guard let url else { return false }
        if let old = load(), old.sittings == s.sittings { return false }
        do {
            try encoder.encode(s).write(to: url, options: .atomic)
            return true
        } catch {
            print("[sittings] save failed: \(error)")
            return false
        }
    }
}
