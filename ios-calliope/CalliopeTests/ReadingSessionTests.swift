import XCTest
@testable import Calliope

/// Drives a SessionRecorder with samples every `tick` seconds.
private struct Driver {
    var recorder = SessionRecorder(device: .mac)
    var now: Date
    var tz: TimeZone
    var book = UUID()
    var geometry: BookGeometry?
    var lines: [ReadingSession] = []
    let tick = 5.0

    init(start: Date, tz: TimeZone, geometry: BookGeometry? = nil) {
        now = start; self.tz = tz; self.geometry = geometry
        var n = 0
        recorder.makeID = { n += 1; return UUID(uuidString: String(format: "00000000-0000-0000-0000-%012d", n))! }
    }

    /// `count` samples, `tick` apart. `word`/`narrator` give the place at sample i.
    mutating func run(_ count: Int, mode: ActivityMode?, book: UUID? = nil, speed: Double = 1, furthest: Int? = nil,
                      word: (Int) -> Int? = { _ in nil }, narrator: (Int) -> Double? = { _ in nil }) {
        for i in 0..<count {
            now = now.addingTimeInterval(tick)
            let s = ActivitySample(date: now, timeZone: tz, book: book ?? self.book, title: "A Book", mode: mode,
                                   word: word(i), narratorTime: narrator(i), speed: speed, furthestWord: furthest,
                                   furthestNarrator: nil, geometry: geometry, elapsed: tick)
            lines += recorder.observe(s)
        }
    }

    mutating func close() { if let c = recorder.close() { lines.append(c) } }

    /// Latest version of each session, in order of first appearance.
    var sessions: [ReadingSession] {
        var order: [UUID] = [], latest: [UUID: ReadingSession] = [:]
        for l in lines { if latest[l.id] == nil { order.append(l.id) }; latest[l.id] = l }
        return order.compactMap { latest[$0] }
    }
}

final class ReadingSessionTests: XCTestCase {
    let auckland = TimeZone(identifier: "Pacific/Auckland")!
    let la = TimeZone(identifier: "America/Los_Angeles")!

    func date(_ y: Int, _ m: Int, _ d: Int, _ h: Int, _ min: Int = 0, _ s: Int = 0, tz: TimeZone) -> Date {
        ActivityCalendar.gregorian(tz).date(from: DateComponents(year: y, month: m, day: d, hour: h, minute: min, second: s))!
    }

    func geometry(words: Int = 100_000, pageSize: Int = 300, chapters: [Int] = [], titles: [String]? = nil, duration: Double = 0) -> BookGeometry {
        BookGeometry(wordCount: words, pageStarts: Array(stride(from: 0, to: words, by: pageSize)), chapterStarts: chapters,
                     chapterTitles: titles ?? chapters.indices.map { "Chapter \($0 + 1)" }, totalDuration: duration)
    }

    // MARK: idle

    func testIdleStretchesAreNotCounted() {
        var d = Driver(start: date(2026, 12, 20, 9, tz: auckland), tz: auckland)
        d.run(12, mode: .read)          // 60 s reading
        d.run(16, mode: nil)            // 80 s idle: under idleClose, same session
        d.run(6, mode: .read)           // 30 s reading
        d.close()
        XCTAssertEqual(d.sessions.count, 1)
        XCTAssertEqual(d.sessions[0].activeSeconds, 90, accuracy: 0.001)
        XCTAssertTrue(d.sessions[0].closed)
        XCTAssertGreaterThan(d.sessions[0].end.timeIntervalSince(d.sessions[0].start), 160)
    }

    func testLongIdleClosesTheSession() {
        var d = Driver(start: date(2026, 12, 20, 9, tz: auckland), tz: auckland)
        d.run(12, mode: .read)
        d.run(30, mode: nil)            // 150 s idle: closes
        d.run(6, mode: .read)
        d.close()
        XCTAssertEqual(d.sessions.count, 2)
        XCTAssertEqual(d.sessions[0].activeSeconds, 60, accuracy: 0.001)
        XCTAssertTrue(d.sessions[0].closed)
        XCTAssertEqual(d.sessions[1].activeSeconds, 30, accuracy: 0.001)
    }

    func testALateTimerAfterSleepCountsOnlyOneTick() {
        var d = Driver(start: date(2026, 12, 20, 9, tz: auckland), tz: auckland)
        d.run(2, mode: .read)
        d.now = d.now.addingTimeInterval(3600)
        let s = ActivitySample(date: d.now, timeZone: auckland, book: d.book, mode: .read, elapsed: 3605)
        d.lines += d.recorder.observe(s)
        d.close()
        XCTAssertEqual(d.sessions.count, 2, "an hour's gap closes the first session")
        XCTAssertEqual(d.sessions.map(\.activeSeconds).reduce(0, +), 10 + SessionRecorder.maxCredit, accuracy: 0.001)
    }

    func testPausingTheNarratorClosesAtOnce() {
        var d = Driver(start: date(2026, 12, 20, 9, tz: auckland), tz: auckland)
        d.run(4, mode: .listen, narrator: { Double($0) * 5 })
        XCTAssertNotNil(d.recorder.open)
        d.run(1, mode: nil, narrator: { _ in 20 })
        XCTAssertNil(d.recorder.open)
        XCTAssertEqual(d.sessions.count, 1)
        XCTAssertTrue(d.sessions[0].closed)
    }

    func testGoingHomeOrSwitchingBooksCloses() {
        var d = Driver(start: date(2026, 12, 20, 9, tz: auckland), tz: auckland)
        d.run(3, mode: .read)
        d.run(3, mode: .read, book: UUID())
        XCTAssertEqual(d.sessions.count, 1)
        XCTAssertTrue(d.sessions[0].closed)
        XCTAssertNotEqual(d.recorder.open?.bookID, d.book)
        let home = ActivitySample(date: d.now.addingTimeInterval(5), book: nil, mode: nil, elapsed: 5)
        d.lines += d.recorder.observe(home)
        XCTAssertNil(d.recorder.open)
        XCTAssertEqual(d.sessions.count, 2)
        XCTAssertTrue(d.sessions[1].closed)
    }

    func testCheckpointsEvery30SecondsWhileOpen() {
        var d = Driver(start: date(2026, 12, 20, 9, tz: auckland), tz: auckland)
        d.run(13, mode: .read)          // 65 s
        let checkpoints = d.lines.filter { !$0.closed }
        XCTAssertEqual(checkpoints.count, 2)
        XCTAssertEqual(Set(checkpoints.map(\.id)).count, 1)
        XCTAssertEqual(checkpoints.last?.activeSeconds ?? 0, 65, accuracy: 0.001)
    }

    // MARK: modes

    func testModeSwitchMidSessionStartsANewSession() {
        var d = Driver(start: date(2026, 12, 20, 9, tz: auckland), tz: auckland)
        d.run(6, mode: .read, word: { 100 + $0 * 10 })
        d.run(6, mode: .listen, speed: 1.5, word: { 160 + $0 * 12 }, narrator: { 100 + Double($0) * 7.5 })
        d.close()
        let s = d.sessions
        XCTAssertEqual(s.map(\.mode), [.read, .listen])
        XCTAssertTrue(s[0].closed)
        XCTAssertEqual(s[0].activeSeconds, 30, accuracy: 0.001)
        XCTAssertEqual(s[1].activeSeconds, 30, accuracy: 0.001)
        XCTAssertEqual(s[0].wordsAdvanced, 50)
        // The listen session's baseline carries over from the read session: 150 → 220.
        XCTAssertEqual(s[1].wordsAdvanced, 220 - 150)
        XCTAssertEqual(s[1].audioSeconds, 37.5, accuracy: 0.001)
        XCTAssertEqual(s[1].speed, 1.5)
        XCTAssertEqual(s[1].startNarrator, 100)
        XCTAssertEqual(s[1].endNarrator, 137.5)
    }

    func testNarratorJumpsAreNotHeard() {
        var d = Driver(start: date(2026, 12, 20, 9, tz: auckland), tz: auckland)
        d.run(3, mode: .listen, narrator: { [0, 5, 600][$0] })
        d.close()
        XCTAssertEqual(d.sessions[0].audioSeconds, 5, accuracy: 0.001)
    }

    // MARK: midnight and time zones

    func testSessionOverMidnightIsSplitByDay() {
        var d = Driver(start: date(2026, 12, 20, 23, 58, tz: auckland), tz: auckland)
        d.run(60, mode: .read, word: { $0 * 10 })   // ticks ending 23:58:05 … 00:03:00
        d.close()
        let s = d.sessions[0]
        XCTAssertEqual(Set(s.days.keys), ["2026-12-20", "2026-12-21"])
        XCTAssertEqual(s.days["2026-12-20"]!.seconds, 120, accuracy: 0.001)
        XCTAssertEqual(s.days["2026-12-21"]!.seconds, 180, accuracy: 0.001)
        XCTAssertEqual(s.days.values.map(\.words).reduce(0, +), s.wordsAdvanced)
        let sum = ActivitySummary.build([s], device: .mac)
        XCTAssertEqual(sum.days["2026-12-20"]?.seconds ?? 0, 120, accuracy: 0.001)
        XCTAssertEqual(sum.days["2026-12-21"]?.seconds ?? 0, 180, accuracy: 0.001)
        XCTAssertEqual(sum.days["2026-12-20"]?.sessions, 1)
        XCTAssertEqual(sum.days["2026-12-21"]?.sessions, 1)
        XCTAssertEqual(sum.overall.sessions, 1)
    }

    func testATickThatStraddlesMidnightIsSplitToo() {
        let cal = ActivityCalendar.gregorian(auckland)
        let mid = date(2026, 12, 21, 0, tz: auckland)
        let parts = ActivityCalendar.spread(10, from: mid.addingTimeInterval(-4), to: mid.addingTimeInterval(6), calendar: cal)
        XCTAssertEqual(parts["2026-12-20"]!, 4, accuracy: 0.001)
        XCTAssertEqual(parts["2026-12-21"]!, 6, accuracy: 0.001)
    }

    func testSessionsWithoutDaySlicesAreSpreadOverMidnight() {
        var s = ReadingSession(id: UUID(), device: .mac, mode: .read, start: date(2026, 12, 20, 23, 30, tz: auckland),
                               end: date(2026, 12, 21, 0, 30, tz: auckland), timeZone: auckland.identifier)
        s.activeSeconds = 1800
        let sum = ActivitySummary.build([s], device: .mac)
        XCTAssertEqual(sum.days["2026-12-20"]?.seconds ?? 0, 900, accuracy: 0.001)
        XCTAssertEqual(sum.days["2026-12-21"]?.seconds ?? 0, 900, accuracy: 0.001)
    }

    func testTimeZoneChangeKeysEachMomentByWhereItHappened() {
        // 10:00 on 21 Dec in Auckland is 13:00 on 20 Dec in Los Angeles.
        var d = Driver(start: date(2026, 12, 21, 10, tz: auckland), tz: auckland)
        d.run(6, mode: .read)
        d.tz = la                       // the Mac's zone changes (landed somewhere), reading carries on
        d.run(6, mode: .read)
        d.close()
        XCTAssertEqual(d.sessions.count, 1)
        let s = d.sessions[0]
        XCTAssertEqual(s.timeZone, "Pacific/Auckland")
        XCTAssertEqual(s.days["2026-12-21"]!.seconds, 30, accuracy: 0.001)
        XCTAssertEqual(s.days["2026-12-20"]!.seconds, 30, accuracy: 0.001)
        // The month file is fixed by where it started, so every line for the session lands in one file.
        XCTAssertEqual(ActivityJournal.fileName(for: s), "2026-12.jsonl")
    }

    // MARK: pages and chapters

    func testPagesCountPageBoundariesCrossedByReading() {
        let g = geometry(pageSize: 100)
        XCTAssertEqual(g.page(of: 0), 0)
        XCTAssertEqual(g.page(of: 99), 0)
        XCTAssertEqual(g.page(of: 100), 1)
        XCTAssertEqual(g.page(of: 99_999), 999)
        var d = Driver(start: date(2026, 12, 20, 9, tz: auckland), tz: auckland, geometry: g)
        // 50 → 90 → 130 → 250 → (jump to 9000: navigation) → 9050 → back to 40
        let places = [50, 90, 130, 250, 9000, 9050, 40, 60]
        d.run(places.count, mode: .read, word: { places[$0] })
        d.close()
        let s = d.sessions[0]
        XCTAssertEqual(s.wordsAdvanced, 40 + 40 + 120 + 50 + 20)
        XCTAssertEqual(s.pagesAdvanced, 2 /* 50→250 */ + 0 /* 9000→9050 */ + 0 /* 40→60 */)
        XCTAssertEqual(s.startWord, 50)
        XCTAssertEqual(s.endWord, 60)
    }

    func testPagesWithEmptyPagesRepeatingStarts() {
        // Pages 1 and 2 have no text, so they repeat the next start.
        let g = BookGeometry(wordCount: 400, pageStarts: [0, 100, 100, 100, 300])
        XCTAssertEqual(g.page(of: 99), 0)
        XCTAssertEqual(g.page(of: 100), 3)
        XCTAssertEqual(g.page(of: 350), 4)
    }

    func testChaptersEnteredAndFinished() {
        let g = geometry(chapters: [0, 1000, 2000, 3000])
        var d = Driver(start: date(2026, 12, 20, 9, tz: auckland), tz: auckland, geometry: g)
        let places = [900, 1100, 1900, 2100, 2500]
        d.run(places.count, mode: .read, word: { places[$0] })
        d.close()
        XCTAssertEqual(d.sessions[0].chaptersEntered, [1, 2])
        XCTAssertEqual(d.sessions[0].chaptersFinished, [0, 1])
    }

    // MARK: finishing

    func testFinishedRule() {
        let g = geometry(words: 100_000, chapters: [0, 30_000, 60_000, 90_000], titles: ["One", "Two", "Three", "Notes"], duration: 36_000)
        XCTAssertEqual(BookFinish.finalChapterEnd(g), 90_000)
        XCTAssertFalse(BookFinish.isFinished(furthestWord: 80_000, furthestNarrator: 0, geometry: g))
        // The end of the final chapter, before the notes, within a screenful.
        XCTAssertTrue(BookFinish.isFinished(furthestWord: 89_800, furthestNarrator: 0, geometry: g))
        // 95% by words or by narrator: 94.9% isn't finished, 95.0% is.
        let plain = geometry(words: 100_000, chapters: [0, 50_000], duration: 36_000)
        XCTAssertFalse(BookFinish.isFinished(furthestWord: 94_899, furthestNarrator: 0, geometry: plain))
        XCTAssertTrue(BookFinish.isFinished(furthestWord: 94_999, furthestNarrator: 0, geometry: plain))
        XCTAssertFalse(BookFinish.isFinished(furthestWord: 0, furthestNarrator: 34_164, geometry: plain))
        XCTAssertTrue(BookFinish.isFinished(furthestWord: 0, furthestNarrator: 34_200, geometry: plain))
        XCTAssertFalse(BookFinish.isFinished(furthestWord: 99_999, furthestNarrator: 0, geometry: nil))
        XCTAssertTrue(BookFinish.isBackMatter("Acknowledgements"))
        XCTAssertTrue(BookFinish.isBackMatter("NOTES"))
        XCTAssertFalse(BookFinish.isBackMatter("Nothing Is Lost"))
    }

    func testFinishingIsRecordedOnceAndCountedOncePerBook() {
        let g = geometry(words: 10_000, pageSize: 100, chapters: [0, 5000], duration: 0)
        var d = Driver(start: date(2026, 12, 20, 21, tz: auckland), tz: auckland, geometry: g)
        let places = [9000, 9200, 9400, 9600, 9990]
        d.run(places.count, mode: .read, word: { places[$0] })
        d.close()
        // Already finished books don't finish again.
        d.run(3, mode: .read, furthest: 9990, word: { 9990 + $0 })
        d.close()
        let s = d.sessions
        XCTAssertEqual(s.count, 2)
        XCTAssertTrue(s[0].finishedBook)
        XCTAssertNotNil(s[0].finishedAt)
        XCTAssertFalse(s[1].finishedBook)
        var again = s[0]; again.id = UUID(); again.start = again.start.addingTimeInterval(86_400 * 3)
        let sum = ActivitySummary.build(s + [again], device: .mac)
        XCTAssertEqual(sum.overall.booksFinished, 1)
        XCTAssertEqual(sum.days["2026-12-20"]?.booksFinished, 1)
        XCTAssertEqual(sum.books[d.book.uuidString]?.finishedOn, "2026-12-20")
    }

    // MARK: aggregates

    func testSummaryPerDayPerBookAndOverall() {
        let a = UUID(), b = UUID()
        func session(_ book: UUID, _ mode: ActivityMode, _ day: String, _ secs: Double, words: Int = 0, pages: Int = 0,
                     speed: Double? = nil, estimated: Bool = false) -> ReadingSession {
            let start = Streaks.date(day, calendar: ActivityCalendar.gregorian(auckland))!.addingTimeInterval(9 * 3600)
            var s = ReadingSession(id: UUID(), bookID: book, bookTitle: book == a ? "Alpha" : "Beta", device: .mac, mode: mode,
                                   start: start, end: start.addingTimeInterval(secs), timeZone: auckland.identifier)
            s.activeSeconds = secs; s.wordsAdvanced = words; s.pagesAdvanced = pages; s.speed = speed; s.estimated = estimated
            s.closed = true
            s.days = [day: ActivitySlice(seconds: secs, words: words, pages: pages, audioSeconds: mode == .listen ? secs * (speed ?? 1) : 0)]
            return s
        }
        let all = [session(a, .read, "2026-12-18", 600, words: 2400, pages: 8),
                   session(a, .listen, "2026-12-18", 1200, words: 3000, pages: 10, speed: 1.5),
                   session(b, .read, "2026-12-19", 300, words: 1200, pages: 4),
                   session(b, .read, "2026-12-20", 120, estimated: true)]
        let sum = ActivitySummary.build(all, device: .mac)
        XCTAssertEqual(sum.days["2026-12-18"]?.seconds, 1800)
        XCTAssertEqual(sum.days["2026-12-18"]?.sessions, 2)
        XCTAssertEqual(sum.days["2026-12-18"]?.pages, 18)
        XCTAssertEqual(sum.books[a.uuidString]?.totals.seconds, 1800)
        XCTAssertEqual(sum.books[a.uuidString]?.days, 1)
        XCTAssertEqual(sum.books[b.uuidString]?.days, 2)
        XCTAssertEqual(sum.books[b.uuidString]?.title, "Beta")
        XCTAssertEqual(sum.overall.sessions, 4)
        XCTAssertEqual(sum.overall.estimatedSeconds, 120)
        XCTAssertEqual(sum.overall.wordsPerMinute ?? 0, 3600 / (1020.0 / 60), accuracy: 0.01)
        XCTAssertEqual(sum.overall.averageSpeed ?? 0, 1.5, accuracy: 0.001)
        XCTAssertEqual(sum.total(from: "2026-12-19", through: "2026-12-20").seconds, 420)
        // Streaks read the same days: 18th and 19th qualify (≥ 5 min), 20th doesn't.
        let log = sum.log(startedOn: nil)
        let cal = ActivityCalendar.gregorian(auckland)
        XCTAssertEqual(log.startedOn, "2026-12-18")
        XCTAssertEqual(Streaks.current(log, today: Streaks.date("2026-12-20", calendar: cal)!, calendar: cal), 2)
        XCTAssertFalse(Streaks.todayCounts(log, today: Streaks.date("2026-12-20", calendar: cal)!, calendar: cal))
        XCTAssertEqual(sum.lastRead[a.uuidString], all[1].end)
    }

    func testCSVQuotesAndSplitsByDay() {
        var s = ReadingSession(id: UUID(), bookID: UUID(), bookTitle: "Hello, \"World\"", device: .mac, mode: .read,
                               start: date(2026, 12, 20, 23, 50, tz: auckland), end: date(2026, 12, 21, 0, 10, tz: auckland),
                               timeZone: auckland.identifier)
        s.activeSeconds = 1200
        s.days = ["2026-12-20": .init(seconds: 600, words: 100, pages: 1), "2026-12-21": .init(seconds: 600, words: 200, pages: 2)]
        let lines = ActivityExport.csv([s]).split(separator: "\n")
        XCTAssertEqual(lines.count, 3)
        XCTAssertTrue(lines[0].hasPrefix("session,reading_day,start,end"))
        XCTAssertTrue(lines[1].contains(",2026-12-20,"))
        XCTAssertTrue(lines[1].contains("\"Hello, \"\"World\"\"\""))
        XCTAssertTrue(lines[2].contains(",2026-12-21,"))
        XCTAssertTrue(lines[2].contains(",10.00,200,2,"))
    }
}

final class ActivityJournalTests: XCTestCase {
    var root: URL!

    override func setUp() {
        root = FileManager.default.temporaryDirectory.appendingPathComponent("activity-\(UUID().uuidString)")
        try? FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    }
    override func tearDown() { try? FileManager.default.removeItem(at: root) }

    func session(_ secs: Double, id: UUID = UUID(), closed: Bool = true, book: UUID? = UUID()) -> ReadingSession {
        let start = Date(timeIntervalSince1970: 1_797_000_000)   // whole seconds survive ISO 8601
        var s = ReadingSession(id: id, bookID: book, bookTitle: "B", device: .mac, mode: .read, start: start,
                               end: start.addingTimeInterval(secs), timeZone: "Pacific/Auckland")
        s.activeSeconds = secs
        s.closed = closed
        s.days = [ActivityCalendar.key(start, TimeZone(identifier: "Pacific/Auckland")!): .init(seconds: secs)]
        return s
    }

    func testLaterLinesSupersedeEarlierOnes() throws {
        let j = ActivityJournal(dir: root)
        let id = UUID()
        try j.append(session(30, id: id, closed: false))
        try j.append(session(60, id: id, closed: false))
        try j.append(session(75, id: id))
        try j.append(session(10))
        let all = j.loadAll()
        XCTAssertEqual(all.count, 2)
        XCTAssertEqual(all[id]?.activeSeconds, 75)
        XCTAssertEqual(all[id]?.closed, true)
        XCTAssertEqual(all[id], session(75, id: id, book: all[id]?.bookID))
    }

    func testCrashRecoverySkipsATornLastLineAndKeepsAppending() throws {
        let j = ActivityJournal(dir: root)
        let a = session(30), b = session(40)
        try j.append(a)
        try j.append(b)
        // A crash in the middle of writing a third line.
        let file = j.files[0]
        let torn = try ActivityJournal.encoder.encode(session(50)).prefix(60)
        let h = try FileHandle(forWritingTo: file)
        try h.seekToEnd(); try h.write(contentsOf: torn); try h.close()

        XCTAssertEqual(Set(j.loadAll().keys), [a.id, b.id])
        let c = session(20)
        try j.append(c)
        XCTAssertEqual(Set(j.loadAll().keys), [a.id, b.id, c.id], "the next line starts fresh after the fragment")
        // Compaction drops the fragment and superseded lines.
        j.compact()
        let lines = try String(contentsOf: file, encoding: .utf8).split(separator: "\n")
        XCTAssertEqual(lines.count, 3)
        XCTAssertEqual(Set(j.loadAll().keys), [a.id, b.id, c.id])
    }

    func testCompactionKeepsOnlyTheLatestLinePerSession() throws {
        let j = ActivityJournal(dir: root)
        let id = UUID()
        for t in stride(from: 30.0, through: 300, by: 30) { try j.append(session(t, id: id, closed: t == 300)) }
        j.compact()
        let lines = try String(contentsOf: j.files[0], encoding: .utf8).split(separator: "\n")
        XCTAssertEqual(lines.count, 1)
        XCTAssertEqual(j.loadAll()[id]?.activeSeconds, 300)
    }

    @MainActor
    func testStoreRecordsAndReloadsFromTheSummaryCache() throws {
        let paths = AppPaths(root: root)
        let store = ActivityStore(paths: paths, device: .mac)
        let s = session(600)
        store.record(s)
        XCTAssertEqual(store.summary.overall.seconds, 600)
        XCTAssertEqual(store.lastRead(s.bookID!), s.end)
        let again = ActivityStore(paths: paths, device: .mac)
        XCTAssertEqual(again.summary, store.summary)
        XCTAssertEqual(again.sessions.count, 1)
        // A journal changed behind the cache's back is noticed and the summary rebuilt.
        try ActivityJournal(dir: root.appendingPathComponent("activity")).append(session(300))
        XCTAssertEqual(ActivityStore(paths: paths, device: .mac).summary.overall.seconds, 900)
    }

    @MainActor
    func testMigratesActivityJsonOnceAsEstimatedSessions() throws {
        var old = ActivityLog()
        old.startedOn = "2026-12-18"
        old.days = ["2026-12-18": .init(readSeconds: 400, listenSeconds: 0, words: 900),
                    "2026-12-19": .init(readSeconds: 60, listenSeconds: 300, words: 120),
                    "2026-12-20": .init(readSeconds: 100, listenSeconds: 0, words: 0)]
        let book = UUID()
        let opened = Date(timeIntervalSince1970: 1_797_000_000)
        old.lastRead = [book.uuidString: opened]
        try JSONEncoder.iso.encode(old).write(to: root.appendingPathComponent("activity.json"))

        let tz = TimeZone(identifier: "Pacific/Auckland")!
        let store = ActivityStore(paths: AppPaths(root: root), device: .mac, timeZone: tz)
        XCTAssertEqual(store.sessions.count, 4)
        XCTAssertTrue(store.sessions.allSatisfy { $0.estimated && $0.closed && $0.source == "activity.json" })
        let log = store.log
        XCTAssertEqual(log.startedOn, "2026-12-18")
        for (k, d) in old.days {
            XCTAssertEqual(log.days[k]?.readSeconds, d.readSeconds, k)
            XCTAssertEqual(log.days[k]?.listenSeconds, d.listenSeconds, k)
            XCTAssertEqual(log.days[k]?.words, d.words, k)
        }
        XCTAssertEqual(store.summary.overall.estimatedSeconds, 860)
        XCTAssertEqual(store.lastRead(book), opened)
        let cal = ActivityCalendar.gregorian(tz)
        XCTAssertEqual(Streaks.current(log, today: Streaks.date("2026-12-20", calendar: cal)!, calendar: cal), 2)

        // Once only: a second launch (even with the marker gone, ids are stable) never doubles the history.
        XCTAssertEqual(ActivityStore(paths: AppPaths(root: root), device: .mac, timeZone: tz).sessions.count, 4)
        try FileManager.default.removeItem(at: root.appendingPathComponent("activity/migrated-activity-json"))
        let third = ActivityStore(paths: AppPaths(root: root), device: .mac, timeZone: tz)
        XCTAssertEqual(third.sessions.count, 4)
        XCTAssertEqual(third.summary.overall.seconds, 860)
        // An older build writing the old file again: the changed day supersedes, nothing doubles.
        old.days["2026-12-20"] = .init(readSeconds: 400, listenSeconds: 0, words: 50)
        try JSONEncoder.iso.encode(old).write(to: root.appendingPathComponent("activity.json"))
        let fourth = ActivityStore(paths: AppPaths(root: root), device: .mac, timeZone: tz)
        XCTAssertEqual(fourth.sessions.count, 4)
        XCTAssertEqual(fourth.summary.overall.seconds, 1160)
        XCTAssertEqual(Streaks.current(fourth.log, today: Streaks.date("2026-12-20", calendar: cal)!, calendar: cal), 3)
        // The old file is only ever read.
        XCTAssertNotNil(try? Data(contentsOf: root.appendingPathComponent("activity.json")))
    }

    func asset(_ role: AssetRole, _ sha: String, duration: Double? = nil) -> Asset {
        Asset(id: UUID(), role: role, relativePath: "x", originalFilename: "x", byteCount: 1, sha256: sha, duration: duration, pageCount: 300)
    }

    func phoneLibrary() -> (LibraryFile, Book, Book) {
        let tz = TimeZone(identifier: "Pacific/Auckland")!
        let cal = ActivityCalendar.gregorian(tz)
        func at(_ d: Int, _ h: Int) -> Date { cal.date(from: DateComponents(year: 2026, month: 12, day: d, hour: h))! }
        let phoneBook = Book(id: UUID(), title: "Together (phone)", author: "A", createdAt: .now, lastOpenedAt: nil,
                             pdf: asset(.pdf, "p1"), audio: [asset(.audio, "a1", duration: 30_000)], alignment: nil)
        let mac = Book(id: UUID(), title: "Together", author: "A", createdAt: .now, lastOpenedAt: nil,
                       pdf: asset(.pdf, "p1"), audio: [asset(.audio, "a1", duration: 30_000)], alignment: nil)
        var st = ReadingState(bookID: phoneBook.id)
        st.speed = 1.5
        st.recent = [
            RecentPlace(kind: .listenHere, anchor: TextAnchor(word: 1000, page: 4, quote: ""), narratorTime: 300, createdAt: at(12, 9)),
            RecentPlace(kind: .listenHere, anchor: TextAnchor(word: 3000, page: 12, quote: ""), narratorTime: 1200, createdAt: at(12, 10)),
            RecentPlace(kind: .listenHere, anchor: TextAnchor(word: 5000, page: 20, quote: ""), narratorTime: 2100, createdAt: at(13, 8)),
        ]
        st.narratorTime = 2400; st.reading = TextAnchor(word: 5600, page: 22, quote: ""); st.updatedAt = at(13, 9)
        var f = LibraryFile(); f.books = [phoneBook]; f.states = [phoneBook.id: st]
        return (f, phoneBook, mac)
    }

    func testOtherDeviceHistoryBecomesEstimatedDailySessions() {
        let (f, _, mac) = phoneLibrary()
        let tz = TimeZone(identifier: "Pacific/Auckland")!
        let s = ActivitySeed.fromOtherDevice(f, source: "iPhone", books: [mac], timeZone: tz)
        XCTAssertEqual(s.count, 2)
        XCTAssertTrue(s.allSatisfy { $0.estimated && $0.device == .iphone && $0.bookID == mac.id && $0.bookTitle == "Together" })
        // 12 Dec: 300 → 1200 of narrator (the first place is only a baseline) at 1.5×.
        XCTAssertEqual(s[0].days.keys.first, "2026-12-12")
        XCTAssertEqual(s[0].audioSeconds, 900, accuracy: 0.001)
        XCTAssertEqual(s[0].activeSeconds, 600, accuracy: 0.001)
        XCTAssertEqual(s[0].wordsAdvanced, 2000)
        XCTAssertEqual(s[0].pagesAdvanced, 8)
        // 13 Dec: 2100 → 2400 only; what happened between the 12th and the 13th isn't known, so isn't counted.
        XCTAssertEqual(s[1].activeSeconds, 200, accuracy: 0.001)
        XCTAssertEqual(s[1].wordsAdvanced, 600)
        // A place picked up from another device (a big jump in minutes) is not listening.
        var g = f
        var st = g.states.values.first!
        st.recent.append(RecentPlace(kind: .readHere, anchor: TextAnchor(word: 5700, page: 23, quote: ""), narratorTime: 20_000,
                                     createdAt: st.updatedAt.addingTimeInterval(120)))
        g.states[st.bookID] = st
        let jumped = ActivitySeed.fromOtherDevice(g, source: "iPhone", books: [mac], timeZone: tz)
        XCTAssertEqual(jumped[1].audioSeconds, 300, accuracy: 0.001)
        // The same input gives the same ids, so a later copy supersedes instead of doubling.
        XCTAssertEqual(ActivitySeed.fromOtherDevice(f, source: "iPhone", books: [mac], timeZone: tz).map(\.id), s.map(\.id))
    }

    @MainActor
    func testSeedingReadsOtherDevicesOnceAndSkipsMeasuredDays() throws {
        let (f, _, mac) = phoneLibrary()
        let tz = TimeZone(identifier: "Pacific/Auckland")!
        let other = root.appendingPathComponent("Other Devices")
        try FileManager.default.createDirectory(at: other, withIntermediateDirectories: true)
        let file = other.appendingPathComponent("iPhone.json")
        try JSONEncoder.iso.encode(f).write(to: file)
        let before = try Data(contentsOf: file)

        let store = ActivityStore(paths: AppPaths(root: root), device: .mac, timeZone: tz)
        // A measured session on 13 Dec for the same book keeps that day's estimate out.
        var real = session(900, book: mac.id)
        real.start = ActivityCalendar.gregorian(tz).date(from: DateComponents(year: 2026, month: 12, day: 13, hour: 20))!
        real.end = real.start.addingTimeInterval(900)
        real.days = ["2026-12-13": .init(seconds: 900)]
        store.record(real)
        XCTAssertEqual(store.seed(fromOtherDevices: other, books: [mac], timeZone: tz), 1)
        XCTAssertEqual(store.seed(fromOtherDevices: other, books: [mac], timeZone: tz), 0)
        XCTAssertEqual(store.sessions.filter(\.estimated).count, 1)
        XCTAssertEqual(store.summary.books[mac.id.uuidString]?.totals.seconds ?? 0, 1500, accuracy: 0.001)
        // Estimates from the phone don't make "last read on this Mac".
        XCTAssertEqual(store.lastRead(mac.id), real.end)
        XCTAssertEqual(try Data(contentsOf: file), before, "the other device's copy is never written")
    }

    /// Seeding again after a flight files the same stretch under another day; it must still count once.
    @MainActor
    func testEstimatesCountOnceAfterChangingTimeZone() throws {
        let (f, _, mac) = phoneLibrary()
        let nz = TimeZone(identifier: "Pacific/Auckland")!, ak = TimeZone(identifier: "America/Anchorage")!
        let other = root.appendingPathComponent("Other Devices")
        try FileManager.default.createDirectory(at: other, withIntermediateDirectories: true)
        try JSONEncoder.iso.encode(f).write(to: other.appendingPathComponent("iPhone.json"))
        let store = ActivityStore(paths: AppPaths(root: root), device: .mac, timeZone: nz)
        XCTAssertGreaterThan(store.seed(fromOtherDevices: other, books: [mac], timeZone: nz), 0)
        let before = store.sessions, total = store.summary.overall.seconds
        store.seed(fromOtherDevices: other, books: [mac], timeZone: ak)
        XCTAssertEqual(store.sessions.map(\.id), before.map(\.id))
        XCTAssertEqual(store.summary.overall.seconds, total, accuracy: 0.001)

        // A repeat already in the log, or synced from another device, is left out too.
        var twin = before[0]
        twin.id = UUID(); twin.timeZone = ak.identifier
        store.record(twin)
        XCTAssertEqual(store.sessions.count, before.count)
        XCTAssertEqual(store.summary.overall.seconds, total, accuracy: 0.001)
        // Measured sessions are never treated as repeats.
        var real = before[0]
        real.id = UUID(); real.estimated = false; real.source = nil
        store.record(real)
        XCTAssertEqual(store.sessions.count, before.count + 1)
    }
}
