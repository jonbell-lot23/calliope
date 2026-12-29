import CryptoKit
import Foundation

// Session-based reading and listening history. Platform-neutral (Foundation only) so the iPhone can adopt
// the same records, recorder and files later.

enum ActivityDevice: String, Codable, Sendable {
    case mac, iphone
    static var current: ActivityDevice {
        #if os(iOS)
        .iphone
        #else
        .mac
        #endif
    }
}

enum ActivityMode: String, Codable, Sendable { case read, listen }

/// What one session did on one local calendar day.
struct ActivitySlice: Codable, Equatable, Sendable {
    var seconds: Double = 0
    var words: Int = 0
    var pages: Int = 0
    var audioSeconds: Double = 0
}

/// One sitting with one book in one mode on one device. Written to the journal as it goes (checkpoints) and
/// once more when it closes; the last line for an id wins.
struct ReadingSession: Codable, Equatable, Identifiable, Sendable {
    var v = 1
    var id: UUID
    var bookID: UUID?
    var bookTitle: String?
    var device: ActivityDevice
    var mode: ActivityMode
    var start: Date
    var end: Date
    /// The time zone the session started in. Day slices are keyed in the zone each moment happened in.
    var timeZone: String
    /// Seconds actually reading or listening; idle stretches are left out.
    var activeSeconds: Double = 0
    var startWord: Int?
    var endWord: Int?
    var startNarrator: Double?
    var endNarrator: Double?
    var wordsAdvanced = 0
    var pagesAdvanced = 0
    /// Narrator time heard (book time, so 10 minutes at 1.5× is 15 minutes of audio).
    var audioSeconds: Double = 0
    /// Average playback rate while listening.
    var speed: Double?
    /// Chapter indexes whose start was read or listened past in this session.
    var chaptersEntered: [Int] = []
    /// Chapter indexes whose end was read or listened past in this session.
    var chaptersFinished: [Int] = []
    /// The book became finished during this session.
    var finishedBook = false
    var finishedAt: Date?
    /// Reconstructed rather than measured: migrated daily totals, or history from another device's places.
    var estimated = false
    var closed = false
    var source: String?
    /// "yyyy-MM-dd" (local to where it happened) → what happened that day. A session over midnight has two.
    var days: [String: ActivitySlice] = [:]
}

/// Gregorian day keys, whatever calendar the person uses, so keys sort and parse the same everywhere.
enum ActivityCalendar {
    static func gregorian(_ tz: TimeZone = .current) -> Calendar {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = tz
        return c
    }

    /// The reading day an instant belongs to (see ReadingDay).
    static func key(_ date: Date, _ tz: TimeZone) -> String { ReadingDay.key(date, calendar: gregorian(tz)) }

    /// Splits `seconds` across the local days that [a, b] covers, in proportion to the time in each.
    static func spread(_ seconds: Double, from a: Date, to b: Date, calendar: Calendar) -> [String: Double] {
        // Split at the reading-day boundary (4am by default), not midnight.
        let a = ReadingDay.shift(a), b = ReadingDay.shift(b)
        guard b > a else { return [Streaks.key(b, calendar: calendar): seconds] }
        var out: [String: Double] = [:]
        let total = b.timeIntervalSince(a)
        var t = a
        while t < b {
            let dayEnd = calendar.date(byAdding: .day, value: 1, to: calendar.startOfDay(for: t)) ?? b
            let next = min(b, dayEnd)
            out[Streaks.key(t, calendar: calendar), default: 0] += seconds * next.timeIntervalSince(t) / total
            if next <= t { break }
            t = next
        }
        return out
    }

    /// A UUID that is the same every time for the same name, so re-imports supersede instead of duplicating.
    static func stableID(_ name: String) -> UUID {
        var b = Array(SHA256.hash(data: Data(name.utf8)).prefix(16))
        b[6] = (b[6] & 0x0F) | 0x50
        b[8] = (b[8] & 0x3F) | 0x80
        return UUID(uuid: (b[0], b[1], b[2], b[3], b[4], b[5], b[6], b[7], b[8], b[9], b[10], b[11], b[12], b[13], b[14], b[15]))
    }
}

// MARK: - Book shape and the finished rule

/// What the recorder needs to know about a book's text to count pages and chapters.
struct BookGeometry: Equatable, Sendable {
    var wordCount: Int
    /// First word index of each PDF page (BookText.pageStarts).
    var pageStarts: [Int]
    var chapterStarts: [Int] = []
    var chapterTitles: [String] = []
    var totalDuration: Double = 0

    /// The PDF page holding a word.
    func page(of word: Int) -> Int {
        guard !pageStarts.isEmpty else { return 0 }
        var lo = 0, hi = pageStarts.count
        while lo < hi {
            let mid = (lo + hi) / 2
            if pageStarts[mid] <= word { lo = mid + 1 } else { hi = mid }
        }
        return max(0, lo - 1)
    }

    /// The chapter holding a word, or nil before the first chapter.
    func chapter(of word: Int) -> Int? { chapterStarts.lastIndex { $0 <= word } }
}

enum BookFinish {
    /// Reading place within this many words of the final chapter's end counts as there: the saved place is
    /// the top of the screen, so the last screenful is never "reached" by the place itself.
    static let endSlackWords = 300

    /// Back matter that doesn't need reading for a book to be finished.
    static func isBackMatter(_ title: String) -> Bool {
        let t = title.lowercased().trimmingCharacters(in: .whitespacesAndNewlines)
        let heads = ["notes", "endnotes", "acknowledg", "index", "bibliography", "references", "about the author",
                     "about the authors", "also by", "further reading", "glossary", "credits", "sources",
                     "permissions", "reading group", "discussion questions", "a note on", "praise for", "copyright"]
        return heads.contains { t.hasPrefix($0) }
    }

    /// The word where the final real chapter ends (the first back-matter chapter after it, or the end).
    static func finalChapterEnd(_ g: BookGeometry) -> Int? {
        guard g.chapterStarts.count >= 2, g.chapterTitles.count == g.chapterStarts.count,
              let last = g.chapterTitles.lastIndex(where: { !isBackMatter($0) }) else { return nil }
        return last + 1 < g.chapterStarts.count ? g.chapterStarts[last + 1] : g.wordCount
    }

    /// Finished = the furthest place reaches 95% of the book (by words or by narrator time) or the end of
    /// the final chapter.
    static func isFinished(furthestWord: Int, furthestNarrator: Double, geometry g: BookGeometry?) -> Bool {
        guard let g else { return false }
        if g.totalDuration > 0, furthestNarrator >= g.totalDuration * Finish.threshold { return true }
        guard g.wordCount > 0 else { return false }
        if Double(furthestWord + 1) >= Double(g.wordCount) * Finish.threshold { return true }
        if let end = finalChapterEnd(g), end > 0, furthestWord >= end - endSlackWords,
           furthestWord >= (g.chapterStarts.last { $0 < end } ?? 0) { return true }
        return false
    }
}

// MARK: - Recording

/// One look at the reader, taken every few seconds by the platform's tracker.
struct ActivitySample: Sendable {
    var date: Date
    var timeZone: TimeZone = .current
    /// nil while no book is open (Home, library).
    var book: UUID?
    var title: String?
    /// What the person is doing right now, or nil when idle, paused or away.
    var mode: ActivityMode?
    var word: Int?
    var narratorTime: Double?
    var speed: Double = 1
    /// The book's saved furthest place, for the finished rule.
    var furthestWord: Int?
    var furthestNarrator: Double?
    var geometry: BookGeometry?
    /// Seconds since the previous sample.
    var elapsed: Double
}

/// Turns samples into sessions. Pure and deterministic so every rule is a unit test.
struct SessionRecorder {
    /// The most one sample can count, so a late timer after sleep doesn't count the sleep.
    static let maxCredit: Double = 10
    /// Idle this long and the session closes; reading again starts a new one.
    static let idleClose: Double = 120
    static let checkpointEvery: Double = 30
    /// A forward move bigger than this is navigation (a chapter jump, a search), not reading.
    static let jumpWords = 4000

    let device: ActivityDevice
    private(set) var open: ReadingSession?
    private var lastBook: UUID?
    private var lastWord: Int?
    private var lastNarrator: Double?
    private var lastActive: Date?
    private var lastCheckpoint: Date?
    private var wasFinished = false
    private var rateSeconds = 0.0
    private var listenSeconds = 0.0
    var makeID: () -> UUID = { UUID() }

    init(device: ActivityDevice = .current) { self.device = device }

    /// Feeds one sample. Returns lines to write: checkpoints of the open session and sessions that closed.
    mutating func observe(_ s: ActivitySample) -> [ReadingSession] {
        var out: [ReadingSession] = []
        if s.book != lastBook { lastWord = nil; lastNarrator = nil }
        defer { lastBook = s.book }

        guard let book = s.book, let mode = s.mode else {
            if let o = open {
                // Listening that stops is a pause: close now. Reading that goes quiet waits for idleClose.
                let pausedListening = o.mode == .listen && s.book == o.bookID
                if s.book != o.bookID || pausedListening || idleTooLong(s.date), let c = close() { out.append(c) }
            }
            // Moves made while idle are not reading; they only move the baseline.
            if s.book != nil { lastWord = s.word ?? lastWord; lastNarrator = s.narratorTime ?? lastNarrator }
            return out
        }

        if let o = open, o.bookID != book || o.mode != mode || idleTooLong(s.date), let c = close() { out.append(c) }
        let credit = max(0, min(s.elapsed, Self.maxCredit))
        let cal = ActivityCalendar.gregorian(s.timeZone)
        let geo = s.geometry
        if open == nil {
            open = ReadingSession(id: makeID(), bookID: book, bookTitle: s.title, device: device, mode: mode,
                                  start: s.date.addingTimeInterval(-credit), end: s.date, timeZone: s.timeZone.identifier,
                                  startWord: s.word, startNarrator: s.narratorTime)
            wasFinished = BookFinish.isFinished(furthestWord: max(s.furthestWord ?? 0, s.word ?? 0),
                                                furthestNarrator: max(s.furthestNarrator ?? 0, s.narratorTime ?? 0), geometry: geo)
            lastCheckpoint = s.date
            rateSeconds = 0; listenSeconds = 0
        }
        guard var o = open else { return out }

        var words = 0, pages = 0, audio = 0.0
        if let w = s.word, let prev = lastWord, w > prev, w - prev <= Self.jumpWords {
            words = w - prev
            if let geo {
                pages = max(0, geo.page(of: w) - geo.page(of: prev))
                let a = geo.chapter(of: prev) ?? -1, b = geo.chapter(of: w) ?? -1
                if b > a {
                    for c in (a + 1)...b where !o.chaptersEntered.contains(c) { o.chaptersEntered.append(c) }
                    for c in max(0, a)..<b where a >= 0 && !o.chaptersFinished.contains(c) { o.chaptersFinished.append(c) }
                }
            }
        }
        if mode == .listen, let n = s.narratorTime, let p = lastNarrator, n > p,
           n - p <= credit * max(s.speed, 0.5) * 1.5 + 3 {
            audio = n - p
        }

        o.activeSeconds += credit
        o.wordsAdvanced += words
        o.pagesAdvanced += pages
        o.audioSeconds += audio
        for (k, sec) in ActivityCalendar.spread(credit, from: s.date.addingTimeInterval(-credit), to: s.date, calendar: cal) {
            o.days[k, default: .init()].seconds += sec
        }
        let today = ReadingDay.key(s.date, calendar: cal)
        o.days[today, default: .init()].words += words
        o.days[today, default: .init()].pages += pages
        o.days[today, default: .init()].audioSeconds += audio
        if mode == .listen {
            listenSeconds += credit; rateSeconds += credit * s.speed
            o.speed = listenSeconds > 0 ? (rateSeconds / listenSeconds * 100).rounded() / 100 : s.speed
        }
        o.end = s.date
        if let w = s.word { o.endWord = w }
        if let n = s.narratorTime { o.endNarrator = n }
        if o.bookTitle == nil { o.bookTitle = s.title }
        // Only places actually read count: the saved furthest, or this place if it was reached page by page in
        // this session (a jump to the last page doesn't finish a book).
        let readOn = s.word.flatMap { w in lastWord.flatMap { p in w >= p && w - p <= SustainedReading.stepWords ? w : nil } } ?? 0
        if !wasFinished, BookFinish.isFinished(furthestWord: max(s.furthestWord ?? 0, readOn),
                                               furthestNarrator: max(s.furthestNarrator ?? 0, s.narratorTime ?? 0), geometry: geo) {
            wasFinished = true
            o.finishedBook = true
            o.finishedAt = s.date
        }
        open = o
        lastActive = s.date
        if let w = s.word { lastWord = w }
        if let n = s.narratorTime { lastNarrator = n }

        if let c = lastCheckpoint, s.date.timeIntervalSince(c) >= Self.checkpointEvery {
            lastCheckpoint = s.date
            out.append(o)
        }
        return out
    }

    /// Closes the open session (pause, book switch, sleep, screen lock, quit). Nil if none was open.
    mutating func close() -> ReadingSession? {
        guard var o = open else { return nil }
        open = nil
        lastActive = nil
        lastCheckpoint = nil
        o.closed = true
        return o.activeSeconds > 0 ? o : nil
    }

    private func idleTooLong(_ now: Date) -> Bool {
        guard let a = lastActive else { return false }
        return now.timeIntervalSince(a) >= Self.idleClose
    }
}

// MARK: - Aggregates

struct ActivityTotals: Codable, Equatable, Sendable {
    var seconds = 0.0
    var readSeconds = 0.0
    var listenSeconds = 0.0
    var words = 0
    /// Words moved forward while reading on screen, for reading speed.
    var readWords = 0
    var pages = 0
    var audioSeconds = 0.0
    var sessions = 0
    var booksFinished = 0
    var estimatedSeconds = 0.0
    /// Σ playback rate × listening seconds, for the average speed.
    var rateSeconds = 0.0

    var minutes: Double { seconds / 60 }
    /// Words a minute while reading on screen, once there's a minute of it.
    var wordsPerMinute: Double? { readSeconds >= 60 && readWords > 0 ? Double(readWords) / (readSeconds / 60) : nil }
    /// Average playback rate while listening.
    var averageSpeed: Double? { listenSeconds >= 60 && rateSeconds > 0 ? rateSeconds / listenSeconds : nil }

    mutating func add(_ s: ActivitySlice, mode: ActivityMode, speed: Double?, estimated: Bool) {
        seconds += s.seconds
        words += s.words
        pages += s.pages
        audioSeconds += s.audioSeconds
        switch mode {
        case .read: readSeconds += s.seconds; readWords += s.words
        case .listen:
            listenSeconds += s.seconds
            rateSeconds += s.seconds * (speed ?? 1)
        }
        if estimated { estimatedSeconds += s.seconds }
    }

    static func + (a: Self, b: Self) -> Self {
        var t = a
        t.seconds += b.seconds; t.readSeconds += b.readSeconds; t.listenSeconds += b.listenSeconds
        t.words += b.words; t.readWords += b.readWords; t.pages += b.pages; t.audioSeconds += b.audioSeconds
        t.sessions += b.sessions; t.booksFinished += b.booksFinished
        t.estimatedSeconds += b.estimatedSeconds; t.rateSeconds += b.rateSeconds
        return t
    }
}

struct BookActivity: Codable, Equatable, Sendable {
    var id: String
    var title: String
    var totals = ActivityTotals()
    var firstRead: Date?
    var lastRead: Date?
    /// Day key the book was first finished.
    var finishedOn: String?
    var days = 0
}

/// Everything the Activity window and streaks need, derived from the sessions and cached on disk.
struct ActivitySummary: Codable, Equatable, Sendable {
    var version = 1
    var days: [String: ActivityTotals] = [:]
    var books: [String: BookActivity] = [:]
    var overall = ActivityTotals()
    /// When each book was last read or listened to on this device.
    var lastRead: [String: Date] = [:]

    static func build(_ sessions: [ReadingSession], device: ActivityDevice = .current) -> ActivitySummary {
        var out = ActivitySummary()
        var bookDays: [String: Set<String>] = [:]
        for s in sessions.sorted(by: { ($0.start, $0.id.uuidString) < ($1.start, $1.id.uuidString) }) where s.activeSeconds > 0 {
            let tz = TimeZone(identifier: s.timeZone) ?? .current
            let slices: [String: ActivitySlice] = s.days.isEmpty
                ? ActivityCalendar.spread(s.activeSeconds, from: s.start, to: s.end, calendar: ActivityCalendar.gregorian(tz))
                    .mapValues { ActivitySlice(seconds: $0) }
                    .merging([ActivityCalendar.key(s.end, tz): ActivitySlice(words: s.wordsAdvanced, pages: s.pagesAdvanced,
                                                                             audioSeconds: s.audioSeconds)]) { a, b in
                        ActivitySlice(seconds: a.seconds, words: b.words, pages: b.pages, audioSeconds: b.audioSeconds)
                    }
                : s.days
            let bookKey = s.bookID?.uuidString
            for (k, sl) in slices {
                out.days[k, default: .init()].add(sl, mode: s.mode, speed: s.speed, estimated: s.estimated)
                out.days[k, default: .init()].sessions += 1
                out.overall.add(sl, mode: s.mode, speed: s.speed, estimated: s.estimated)
                if let bookKey {
                    out.books[bookKey, default: BookActivity(id: bookKey, title: s.bookTitle ?? "Untitled")]
                        .totals.add(sl, mode: s.mode, speed: s.speed, estimated: s.estimated)
                    bookDays[bookKey, default: []].insert(k)
                }
            }
            out.overall.sessions += 1
            guard let bookKey else { continue }
            var b = out.books[bookKey] ?? BookActivity(id: bookKey, title: s.bookTitle ?? "Untitled")
            if let t = s.bookTitle, !t.isEmpty, !s.estimated || b.title == "Untitled" { b.title = t }
            b.totals.sessions += 1
            b.firstRead = min(b.firstRead ?? s.start, s.start)
            b.lastRead = max(b.lastRead ?? s.end, s.end)
            if s.finishedBook, b.finishedOn == nil {
                let k = ActivityCalendar.key(s.finishedAt ?? s.end, tz)
                b.finishedOn = k
                b.totals.booksFinished = 1
                out.days[k, default: .init()].booksFinished += 1
                out.overall.booksFinished += 1
            }
            out.books[bookKey] = b
            if s.device == device, !s.estimated || s.source == "activity.json" {
                out.lastRead[bookKey] = max(out.lastRead[bookKey] ?? s.end, s.end)
            }
        }
        for (k, d) in bookDays { out.books[k]?.days = d.count }
        return out
    }

    /// Totals for day keys in [from, through] (inclusive; keys sort as dates).
    func total(from: String, through: String) -> ActivityTotals {
        days.filter { $0.key >= from && $0.key <= through }.values.reduce(ActivityTotals(), +)
    }

    /// The daily totals in the shape the streak rules read.
    func log(startedOn: String?) -> ActivityLog {
        var l = ActivityLog()
        for (k, d) in days {
            l.days[k] = .init(readSeconds: d.readSeconds, listenSeconds: d.listenSeconds, words: d.words)
        }
        l.startedOn = startedOn ?? days.keys.min()
        l.lastRead = lastRead
        return l
    }
}

// MARK: - Bringing in history: the old daily log, and the iPhone's saved places

enum ActivitySeed {
    /// The old activity.json daily totals as estimated sessions, one per day and mode.
    static func migrate(_ log: ActivityLog, device: ActivityDevice = .mac, timeZone: TimeZone = .current) -> [ReadingSession] {
        let cal = ActivityCalendar.gregorian(timeZone)
        var out: [ReadingSession] = []
        for (k, d) in log.days.sorted(by: { $0.key < $1.key }) {
            guard let day = Streaks.date(k, calendar: cal) else { continue }
            let noon = day.addingTimeInterval(12 * 3600)
            for (mode, secs) in [(ActivityMode.read, d.readSeconds), (.listen, d.listenSeconds)] where secs > 0 {
                let words = mode == .read || d.readSeconds <= 0 ? d.words : 0
                var s = ReadingSession(id: ActivityCalendar.stableID("activity.json|\(k)|\(mode.rawValue)"), bookID: nil,
                                       device: device, mode: mode, start: noon, end: noon.addingTimeInterval(secs),
                                       timeZone: timeZone.identifier)
                s.activeSeconds = secs
                s.wordsAdvanced = words
                s.estimated = true
                s.closed = true
                s.source = "activity.json"
                s.days = [k: ActivitySlice(seconds: secs, words: words)]
                out.append(s)
            }
        }
        return out
    }

    /// Most one day of reconstructed history may claim.
    static let maxEstimatedPerDay: Double = 4 * 3600

    /// Whether two estimates describe the same stretch: one device's places for one book, mostly the same time.
    /// Their ids differ when the day they were filed under did, as after a flight to another time zone.
    static func isRepeat(_ a: ReadingSession, _ b: ReadingSession) -> Bool {
        guard a.estimated, b.estimated, let source = a.source, source == b.source, source != "activity.json",
              a.bookID == b.bookID else { return false }
        let shared = min(a.end, b.end).timeIntervalSince(max(a.start, b.start))
        let shorter = min(a.end.timeIntervalSince(a.start), b.end.timeIntervalSince(b.start))
        return shared > 0 && shared > shorter / 2
    }

    /// Each reconstructed stretch once: the longest estimate stands for its repeats (the later day on a tie).
    /// The journal keeps every line; repeats are only left out of what is counted.
    static func withoutRepeats(_ all: [UUID: ReadingSession]) -> [UUID: ReadingSession] {
        let estimates = all.values.filter { $0.estimated && $0.source != nil && $0.source != "activity.json" }
        guard estimates.count > 1 else { return all }
        let ranked = estimates.sorted {
            if $0.activeSeconds != $1.activeSeconds { return $0.activeSeconds > $1.activeSeconds }
            let a = $0.days.keys.max() ?? "", b = $1.days.keys.max() ?? ""
            return a != b ? a > b : $0.id.uuidString < $1.id.uuidString
        }
        var kept: [ReadingSession] = [], out = all
        for s in ranked {
            if kept.contains(where: { isRepeat($0, s) }) { out[s.id] = nil } else { kept.append(s) }
        }
        return out
    }

    /// Estimated daily sessions from another device's library.json. Each saved place (the recent places and
    /// the current place, with their times) shows where the narrator and the reading place were at a moment.
    /// Only forward movement between two places saved on the same local day is credited, and only as much as
    /// the clock allows between them (at the saved speed, with a little slack), so a place picked up from
    /// another device, or days of unknown reading between two places, never count as one long sitting.
    /// Time is the narrator time at the saved speed, or 250 words a minute without audio. Books are matched
    /// to `books` by file SHA-256.
    static func fromOtherDevice(_ file: LibraryFile, source: String, books: [Book], timeZone: TimeZone = .current) -> [ReadingSession] {
        let cal = ActivityCalendar.gregorian(timeZone)
        var out: [ReadingSession] = []
        for ob in file.books {
            guard let st = file.states[ob.id] else { continue }
            let theirs = Set(([ob.pdf].compactMap { $0 } + ob.audio).map(\.sha256))
            let mine = books.first { b in !theirs.isDisjoint(with: ([b.pdf].compactMap { $0 } + b.audio).map(\.sha256)) }
            struct Point { var date: Date; var narrator: Double?; var word: Int?; var page: Int? }
            let points = (st.recent.map { Point(date: $0.createdAt, narrator: $0.narratorTime, word: $0.anchor?.word, page: $0.anchor?.page) }
                + [Point(date: st.updatedAt, narrator: st.narratorTime, word: st.reading.word, page: st.reading.page)])
                .sorted { $0.date < $1.date }
            let speed = max(0.5, st.speed)
            var perDay: [String: (audio: Double, words: Int, pages: Int, last: Date)] = [:]
            for (p, q) in zip(points, points.dropFirst()) {
                let k = ReadingDay.key(q.date, calendar: cal)
                guard ReadingDay.key(p.date, calendar: cal) == k else { continue }
                let gap = q.date.timeIntervalSince(p.date)
                var d = perDay[k] ?? (0, 0, 0, q.date)
                if let a = p.narrator, let b = q.narrator, b > a, b - a <= gap * speed * 1.25 + 5 { d.audio += b - a }
                if let a = p.word, let b = q.word, b > a, Double(b - a) <= gap / 60 * 500 + 50 {
                    d.words += b - a
                    if let pa = p.page, let pb = q.page, pb > pa { d.pages += pb - pa }
                }
                d.last = max(d.last, q.date)
                perDay[k] = d
            }
            for (k, d) in perDay {
                var secs = d.audio > 0 ? d.audio / speed : Double(d.words) / 250 * 60
                var audio = d.audio
                if secs > maxEstimatedPerDay { audio *= maxEstimatedPerDay / secs; secs = maxEstimatedPerDay }
                guard secs >= 30 else { continue }
                let words = min(d.words, Int(secs / 60 * 400))
                let pages = min(d.pages, Int(secs / 60))
                let mode: ActivityMode = d.audio > 0 ? .listen : .read
                var s = ReadingSession(id: ActivityCalendar.stableID("device|\(source)|\(ob.id.uuidString)|\(k)"),
                                       bookID: mine?.id ?? ob.id, bookTitle: mine?.title ?? ob.title,
                                       device: .iphone, mode: mode, start: d.last.addingTimeInterval(-secs), end: d.last,
                                       timeZone: timeZone.identifier)
                s.activeSeconds = secs
                s.wordsAdvanced = words
                s.pagesAdvanced = pages
                s.audioSeconds = audio
                s.speed = mode == .listen ? speed : nil
                s.estimated = true
                s.closed = true
                s.source = source
                s.days = [k: ActivitySlice(seconds: secs, words: words, pages: pages, audioSeconds: audio)]
                out.append(s)
            }
        }
        return out.sorted { $0.start < $1.start }
    }
}

// MARK: - Export

enum ActivityExport {
    static let header = ["session", "reading_day", "start", "end", "time_zone", "device", "mode", "book", "book_id",
                         "active_minutes", "words", "pages", "audio_minutes", "speed", "chapters_entered",
                         "chapters_finished", "finished_book", "estimated", "source"]

    /// One row per session per day (a session over midnight has a row for each day).
    static func csv(_ sessions: [ReadingSession]) -> String {
        let iso = ISO8601DateFormatter()
        var rows = [header.joined(separator: ",")]
        for s in sessions.sorted(by: { $0.start < $1.start }) {
            let tz = TimeZone(identifier: s.timeZone) ?? .current
            iso.timeZone = tz
            let slices = s.days.isEmpty ? [ActivityCalendar.key(s.start, tz): ActivitySlice(seconds: s.activeSeconds, words: s.wordsAdvanced, pages: s.pagesAdvanced, audioSeconds: s.audioSeconds)] : s.days
            for (k, d) in slices.sorted(by: { $0.key < $1.key }) {
                let f: [String] = [
                    s.id.uuidString, k, iso.string(from: s.start), iso.string(from: s.end), s.timeZone, s.device.rawValue,
                    s.mode.rawValue, s.bookTitle ?? "", s.bookID?.uuidString ?? "",
                    String(format: "%.2f", d.seconds / 60), "\(d.words)", "\(d.pages)", String(format: "%.2f", d.audioSeconds / 60),
                    s.speed.map { String(format: "%.2f", $0) } ?? "",
                    s.chaptersEntered.map { "\($0 + 1)" }.joined(separator: " "),
                    s.chaptersFinished.map { "\($0 + 1)" }.joined(separator: " "),
                    s.finishedBook ? "yes" : "", s.estimated ? "yes" : "", s.source ?? "",
                ]
                rows.append(f.map(escape).joined(separator: ","))
            }
        }
        return rows.joined(separator: "\n") + "\n"
    }

    static func escape(_ s: String) -> String {
        guard s.contains(where: { $0 == "," || $0 == "\"" || $0 == "\n" || $0 == "\r" }) else { return s }
        return "\"" + s.replacingOccurrences(of: "\"", with: "\"\"") + "\""
    }
}
