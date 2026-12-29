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
        var day = ReadingDay.day(of: today, calendar: calendar)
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
        qualifies(log.days[ReadingDay.key(today, calendar: calendar)])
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

/// Reading history on this device: sessions in Application Support/Calliope/activity/YYYY-MM.jsonl, with a
/// derived summary cached in activity/summary.json. The old activity.json daily totals are migrated once as
/// estimated sessions and otherwise left alone. Platform-neutral so the iPhone can adopt it as is.
@MainActor @Observable
final class ActivityStore {
    private(set) var summary = ActivitySummary()
    /// Daily totals in the shape the streak rules read.
    var log: ActivityLog { summary.log(startedOn: startedOn) }

    @ObservationIgnored let journal: ActivityJournal
    @ObservationIgnored let device: ActivityDevice
    @ObservationIgnored private let cacheURL: URL
    @ObservationIgnored private let legacyURL: URL
    @ObservationIgnored private let migratedMarker: URL
    /// nil until first needed: a current summary cache means launch doesn't read the journal at all.
    @ObservationIgnored private var byID: [UUID: ReadingSession]?
    @ObservationIgnored private var legacyLastRead: [String: Date] = [:]
    @ObservationIgnored private var startedOn: String?
    @ObservationIgnored private var cacheDirty = false
    /// Sessions recorded on other devices (synced), re-keyed to this device's books. Never written to this
    /// device's journal, so they can't echo back.
    @ObservationIgnored private var remote: [UUID: ReadingSession] = [:]
    /// Called when a session that finished its book is recorded here or arrives from another device.
    @ObservationIgnored var onFinishedSession: (() -> Void)?

    struct Cache: Codable { var fingerprint: String; var summary: ActivitySummary }

    init(paths: AppPaths, device: ActivityDevice = .current, timeZone: TimeZone = .current) {
        self.device = device
        let dir = paths.root.appendingPathComponent("activity", isDirectory: true)
        journal = ActivityJournal(dir: dir)
        cacheURL = dir.appendingPathComponent("summary.json")
        legacyURL = paths.root.appendingPathComponent("activity.json")
        migratedMarker = dir.appendingPathComponent("migrated-activity-json")

        let legacy = (try? Data(contentsOf: legacyURL)).flatMap { try? JSONDecoder.iso.decode(ActivityLog.self, from: $0) }
        legacyLastRead = legacy?.lastRead ?? [:]
        startedOn = legacy?.startedOn

        journal.compact()
        // Migrate the old daily totals, again only if the file has changed since (an older build may still
        // write it). Ids are stable per day and mode, so a re-run supersedes rather than adds.
        let attrs = try? FileManager.default.attributesOfItem(atPath: legacyURL.path)
        let stamp = "\((attrs?[.size] as? NSNumber)?.intValue ?? -1):\((attrs?[.modificationDate] as? Date)?.timeIntervalSince1970 ?? 0)"
        if (try? String(contentsOf: migratedMarker, encoding: .utf8)) != stamp {
            for s in ActivitySeed.migrate(legacy ?? ActivityLog(), device: device, timeZone: timeZone) { try? journal.append(s) }
            try? Data(stamp.utf8).write(to: migratedMarker, options: .atomic)
        }
        if let d = try? Data(contentsOf: cacheURL), let c = try? JSONDecoder.iso.decode(Cache.self, from: d),
           c.fingerprint == cacheKey {
            summary = c.summary
        } else {
            rebuild()
            cacheDirty = true
            save()
        }
        if startedOn == nil { startedOn = summary.days.keys.min() }
        // The widgets read a snapshot; refresh it at launch even when the summary came from the cache.
        SittingShare.schedule { [weak self] in self?.sessions ?? [] }
    }

    /// Every session, latest version of each, oldest first.
    var sessions: [ReadingSession] { merged().values.sorted { $0.start < $1.start } }

    /// Replaces the sessions known from other devices.
    func setRemote(_ sessions: [ReadingSession]) {
        let next = Dictionary(sessions.map { ($0.id, $0) }, uniquingKeysWith: { a, b in a.end >= b.end ? a : b })
        guard next != remote else { return }
        remote = next
        rebuild()
        if sessions.contains(where: \.finishedBook) { onFinishedSession?() }
    }

    private func merged() -> [UUID: ReadingSession] {
        ActivitySeed.withoutRepeats(loaded().merging(remote) { mine, _ in mine })
    }

    /// When the book was last read or listened to on this device.
    func lastRead(_ book: UUID) -> Date? {
        [summary.lastRead[book.uuidString], legacyLastRead[book.uuidString]].compactMap { $0 }.max()
    }

    /// Writes a session (a checkpoint or a closed one) and refreshes the summary.
    func record(_ s: ReadingSession) {
        try? journal.append(s)
        var all = loaded()
        all[s.id] = s
        byID = all
        rebuild()
        cacheDirty = true
        if s.closed { save() }
        if s.finishedBook { onFinishedSession?() }
    }

    /// The journal, the day boundary (changing it rebuilds every day total), and the counting rules' version.
    private var cacheKey: String { journal.fingerprint() + "@\(ReadingDay.endsAtHour)#2" }

    /// Writes the summary cache if it changed.
    func save() {
        guard cacheDirty else { return }
        cacheDirty = false
        let c = Cache(fingerprint: cacheKey, summary: summary)
        if let d = try? JSONEncoder.iso.encode(c) { try? d.write(to: cacheURL, options: .atomic) }
    }

    /// Adds estimated history from other devices' library.json copies (read-only). A day already covered by
    /// a measured session for the same book on this device is skipped, and an estimate never shrinks one
    /// already written. Returns how many sessions were added or grew.
    @discardableResult
    func seed(fromOtherDevices dir: URL, books: [Book], timeZone: TimeZone = .current) -> Int {
        let files = ((try? FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil)) ?? [])
            .filter { $0.pathExtension == "json" }
        let all = loaded()
        var measured = Set<String>()
        for s in all.values where !s.estimated { for k in s.days.keys { measured.insert("\(s.bookID?.uuidString ?? "")|\(k)") } }
        var n = 0
        for f in files {
            guard let d = try? Data(contentsOf: f), let lib = PlaceSync.decode(d) else { continue }
            let source = f.deletingPathExtension().lastPathComponent
            for s in ActivitySeed.fromOtherDevice(lib, source: source, books: books, timeZone: timeZone) {
                if s.days.keys.contains(where: { measured.contains("\(s.bookID?.uuidString ?? "")|\($0)") }) { continue }
                if let old = all[s.id], old.activeSeconds + 1 >= s.activeSeconds { continue }
                // Already here under another day's name, because this device's time zone has changed since.
                if all.values.contains(where: { ActivitySeed.isRepeat($0, s) && $0.activeSeconds + 1 >= s.activeSeconds }) { continue }
                record(s)
                n += 1
            }
        }
        return n
    }

    func csv() -> String { ActivityExport.csv(sessions) }

    private func loaded() -> [UUID: ReadingSession] {
        if let byID { return byID }
        let all = journal.loadAll()
        byID = all
        return all
    }

    private func rebuild() {
        summary = ActivitySummary.build(Array(merged().values), device: device)
        SittingShare.schedule { [weak self] in self?.sessions ?? [] }
    }

    /// Recounts every day, after the day boundary changed (Settings › Day ends at).
    func recountDays() {
        rebuild()
        cacheDirty = true
        save()
    }
}
