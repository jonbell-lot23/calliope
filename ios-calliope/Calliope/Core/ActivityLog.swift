import Foundation
import Observation

/// How much reading happened on each local calendar day. Platform-neutral so the iPhone can adopt it later.
struct ActivityLog: Codable, Equatable, Sendable {
    struct Day: Codable, Equatable, Sendable {
        /// Time reading on screen (Read mode, window in front, recent input).
        var readSeconds: Double = 0
        /// Time the narrator played.
        var listenSeconds: Double = 0
        /// How far the reading place moved forward, in words.
        var words: Int = 0
        var total: Double { readSeconds + listenSeconds }
    }

    var version = 1
    /// "yyyy-MM-dd" in the local calendar → that day's activity.
    var days: [String: Day] = [:]
    /// The first day this device kept a log, so the app can say honestly when streaks started counting.
    var startedOn: String?
    /// When each book (by id) last had reading or listening counted. Opening a book alone doesn't count.
    var lastRead: [String: Date]? = [:]
}

/// Streak arithmetic, kept pure so every rule is a unit test.
enum Streaks {
    /// A day counts toward a streak at five minutes or more.
    static let qualifyingSeconds: Double = 5 * 60
    static let milestones = [3, 7, 14, 30, 60, 100]

    static func key(_ date: Date, calendar: Calendar = .current) -> String {
        let c = calendar.dateComponents([.year, .month, .day], from: date)
        return String(format: "%04d-%02d-%02d", c.year ?? 0, c.month ?? 0, c.day ?? 0)
    }

    static func date(_ key: String, calendar: Calendar = .current) -> Date? {
        let p = key.split(separator: "-").compactMap { Int($0) }
        guard p.count == 3 else { return nil }
        return calendar.date(from: DateComponents(year: p[0], month: p[1], day: p[2]))
    }

    static func qualifies(_ d: ActivityLog.Day?) -> Bool { (d?.total ?? 0) >= qualifyingSeconds }

    /// The run of qualifying days ending today, or ending yesterday while today hasn't counted yet:
    /// not having read yet today never breaks a streak.
    static func current(_ log: ActivityLog, today: Date = .now, calendar: Calendar = .current) -> Int {
        var day = calendar.startOfDay(for: today)
        if !qualifies(log.days[key(day, calendar: calendar)]) {
            guard let y = calendar.date(byAdding: .day, value: -1, to: day) else { return 0 }
            day = y
        }
        var n = 0
        while qualifies(log.days[key(day, calendar: calendar)]) {
            n += 1
            guard let prev = calendar.date(byAdding: .day, value: -1, to: day) else { break }
            day = prev
        }
        return n
    }

    static func todayCounts(_ log: ActivityLog, today: Date = .now, calendar: Calendar = .current) -> Bool {
        qualifies(log.days[key(today, calendar: calendar)])
    }

    static func longest(_ log: ActivityLog, calendar: Calendar = .current) -> Int {
        let dates = log.days.filter { qualifies($0.value) }.keys.compactMap { date($0, calendar: calendar) }.sorted()
        var best = 0, run = 0
        var prev: Date?
        for d in dates {
            if let p = prev, calendar.dateComponents([.day], from: p, to: d).day == 1 { run += 1 } else { run = 1 }
            best = max(best, run)
            prev = d
        }
        return best
    }

    static func nextMilestone(after streak: Int) -> Int? { milestones.first { $0 > streak } }

    /// "3 more days to your first 7-day streak", or nil past the last milestone.
    static func nextGoal(streak: Int, longest: Int) -> String? {
        guard let m = nextMilestone(after: streak) else { return nil }
        let left = m - streak
        let days = left == 1 ? "1 more day" : "\(left) more days"
        return longest >= m ? "\(days) to a \(m)-day streak again" : "\(days) to your first \(m)-day streak"
    }

    /// What reading today would do: "Read today to make it 5", or what today already did.
    static func todayLine(streak: Int, todayCounts: Bool) -> String {
        if todayCounts { return streak == 1 ? "You read today. Come back tomorrow to make it 2." : "You read today. Come back tomorrow to make it \(streak + 1)." }
        if streak == 0 { return "Read 5 minutes today to start a streak." }
        return "Read today to make it \(streak + 1)."
    }
}

/// Loads and saves the log at Application Support/Calliope/activity.json.
@MainActor @Observable
final class ActivityStore {
    private(set) var log = ActivityLog()
    @ObservationIgnored private let url: URL
    @ObservationIgnored private var dirty = false

    init(paths: AppPaths) {
        url = paths.root.appendingPathComponent("activity.json")
        if let d = try? Data(contentsOf: url), let l = try? JSONDecoder().decode(ActivityLog.self, from: d) { log = l }
        if log.startedOn == nil { log.startedOn = Streaks.key(.now); dirty = true; save() }
    }

    func lastRead(_ book: UUID) -> Date? { log.lastRead?[book.uuidString] }

    func add(read: Double = 0, listen: Double = 0, words: Int = 0, book: UUID? = nil, on date: Date = .now) {
        if let book { log.lastRead = (log.lastRead ?? [:]).merging([book.uuidString: date]) { $1 } }
        let k = Streaks.key(date)
        var d = log.days[k] ?? .init()
        d.readSeconds += read
        d.listenSeconds += listen
        d.words += max(0, words)
        log.days[k] = d
        dirty = true
    }

    func save() {
        guard dirty else { return }
        dirty = false
        let data = try? JSONEncoder.iso.encode(log)
        try? data?.write(to: url, options: .atomic)
    }
}
