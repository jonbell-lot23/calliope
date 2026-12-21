import XCTest
@testable import Calliope

final class StreakTests: XCTestCase {
    var cal: Calendar = {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: "Pacific/Auckland")!
        return c
    }()

    func day(_ y: Int, _ m: Int, _ d: Int, hour: Int = 20) -> Date {
        cal.date(from: DateComponents(year: y, month: m, day: d, hour: hour))!
    }

    func log(_ days: [(Date, Double)]) -> ActivityLog {
        var l = ActivityLog()
        for (d, s) in days { l.days[Streaks.key(d, calendar: cal)] = .init(readSeconds: s) }
        return l
    }

    func testConsecutiveDaysEndingToday() {
        let l = log([(day(2026, 12, 18), 600), (day(2026, 12, 19), 400), (day(2026, 12, 20), 300)])
        XCTAssertEqual(Streaks.current(l, today: day(2026, 12, 20), calendar: cal), 3)
        XCTAssertTrue(Streaks.todayCounts(l, today: day(2026, 12, 20), calendar: cal))
    }

    func testGapBreaksTheStreak() {
        let l = log([(day(2026, 12, 15), 900), (day(2026, 12, 16), 900), (day(2026, 12, 18), 900), (day(2026, 12, 19), 900)])
        XCTAssertEqual(Streaks.current(l, today: day(2026, 12, 19), calendar: cal), 2)
        // Two days missed: no streak at all.
        XCTAssertEqual(Streaks.current(l, today: day(2026, 12, 21), calendar: cal), 0)
    }

    func testTodayNotYetCountedKeepsYesterdaysStreakAlive() {
        let l = log([(day(2026, 12, 18), 900), (day(2026, 12, 19), 900), (day(2026, 12, 20), 120)])
        XCTAssertFalse(Streaks.todayCounts(l, today: day(2026, 12, 20), calendar: cal))
        XCTAssertEqual(Streaks.current(l, today: day(2026, 12, 20, hour: 9), calendar: cal), 2)
        XCTAssertEqual(Streaks.todayLine(streak: 2, todayCounts: false), "Read today to make it 3.")
    }

    func testUnderFiveMinutesDoesNotCount() {
        let l = log([(day(2026, 12, 20), 299)])
        XCTAssertEqual(Streaks.current(l, today: day(2026, 12, 20), calendar: cal), 0)
        XCTAssertEqual(Streaks.todayLine(streak: 0, todayCounts: false), "Read 5 minutes today to start a streak.")
    }

    func testListeningCountsToo() {
        var l = ActivityLog()
        l.days[Streaks.key(day(2026, 12, 20), calendar: cal)] = .init(readSeconds: 100, listenSeconds: 200)
        XCTAssertEqual(Streaks.current(l, today: day(2026, 12, 20), calendar: cal), 1)
    }

    func testLongestStreak() {
        let l = log([(day(2026, 11, 1), 900), (day(2026, 11, 2), 900), (day(2026, 11, 3), 900), (day(2026, 11, 4), 900),
                     (day(2026, 11, 10), 900), (day(2026, 11, 30), 900), (day(2026, 12, 1), 900), (day(2026, 12, 2), 60)])
        XCTAssertEqual(Streaks.longest(l, calendar: cal), 4)
        XCTAssertEqual(Streaks.longest(ActivityLog(), calendar: cal), 0)
    }

    func testMilestonesAndNextGoal() {
        XCTAssertEqual(Streaks.nextMilestone(after: 0), 3)
        XCTAssertEqual(Streaks.nextMilestone(after: 3), 7)
        XCTAssertEqual(Streaks.nextMilestone(after: 99), 100)
        XCTAssertNil(Streaks.nextMilestone(after: 100))
        XCTAssertEqual(Streaks.nextGoal(streak: 4, longest: 4), "3 more days to your first 7-day streak")
        XCTAssertEqual(Streaks.nextGoal(streak: 2, longest: 9), "1 more day to a 3-day streak again")
        XCTAssertNil(Streaks.nextGoal(streak: 120, longest: 120))
    }

    func testDayKeysUseTheLocalCalendar() {
        XCTAssertEqual(Streaks.key(day(2026, 1, 5, hour: 23), calendar: cal), "2026-01-05")
        XCTAssertEqual(Streaks.date("2026-01-05", calendar: cal), cal.startOfDay(for: day(2026, 1, 5)))
    }
}

final class PlaceSyncTests: XCTestCase {
    func asset(_ role: AssetRole, _ sha: String, duration: Double? = nil, pages: Int? = nil) -> Asset {
        Asset(id: UUID(), role: role, relativePath: "x", originalFilename: "x", byteCount: 1, sha256: sha, duration: duration, pageCount: pages)
    }
    func book(pdf: String, audio: String) -> Book {
        Book(id: UUID(), title: "T", author: "A", createdAt: .now, lastOpenedAt: nil,
             pdf: asset(.pdf, pdf, pages: 100), audio: [asset(.audio, audio, duration: 1000)], alignment: nil)
    }

    func testFurthestPlaceMatchesBySHAAndSkipsUnstarted() {
        let mac = book(pdf: "p1", audio: "a1")
        let phoneBook = book(pdf: "p1", audio: "a1")
        var s = ReadingState(bookID: phoneBook.id); s.narratorTime = 940; s.reading = TextAnchor(word: 9000, page: 90, quote: "q")
        let other = book(pdf: "zz", audio: "a1")
        var s2 = ReadingState(bookID: other.id); s2.narratorTime = 200
        var f = LibraryFile(); f.books = [phoneBook, other]; f.states = [phoneBook.id: s, other.id: s2]
        let r = PlaceSync.furthest(for: [mac], in: [("iPhone", f)])
        XCTAssertEqual(r[mac.id]?.state.narratorTime, 940)
        XCTAssertEqual(r[mac.id]?.state.reading.word, 9000)
        XCTAssertEqual(r[mac.id]?.state.bookID, mac.id)
        XCTAssertEqual(r[mac.id]?.fraction ?? 0, 0.94, accuracy: 0.001)
        XCTAssertFalse(PlaceSync.hasRealProgress(ReadingState(bookID: mac.id)))
        XCTAssertTrue(PlaceSync.hasRealProgress(s))
    }

    func testDifferentPDFDropsTheWordPlace() {
        let mac = book(pdf: "p1", audio: "a1")
        let phoneBook = book(pdf: "p2", audio: "a1")
        var s = ReadingState(bookID: phoneBook.id); s.narratorTime = 500; s.reading = TextAnchor(word: 9000, page: 90, quote: "q")
        var f = LibraryFile(); f.books = [phoneBook]; f.states = [phoneBook.id: s]
        let r = PlaceSync.furthest(for: [mac], in: [("iPhone", f)])
        XCTAssertEqual(r[mac.id]?.state.reading, .start)
        XCTAssertEqual(r[mac.id]?.state.narratorTime, 500)
    }
}

final class ChapterNumberTests: XCTestCase {
    func testChaptersUseTheirOwnNumbers() {
        XCTAssertEqual(Chapters.number(in: "CHAPTER 8"), 8)
        XCTAssertEqual(Chapters.number(in: "Chapter Eight"), 8)
        XCTAssertEqual(Chapters.number(in: "3. The Gathering"), 3)
        XCTAssertNil(Chapters.number(in: "Introduction"))
        let cs = [Chapter(title: "Introduction", firstWord: 0), Chapter(title: "CHAPTER 7", firstWord: 10),
                  Chapter(title: "CHAPTER 8", firstWord: 20), Chapter(title: "CHAPTER 9", firstWord: 30)]
        XCTAssertEqual(Chapters.position(2, in: cs).number, 8)
        XCTAssertEqual(Chapters.position(2, in: cs).of, 9)
        XCTAssertEqual(Chapters.position(0, in: cs).number, 1)
        XCTAssertEqual(Chapters.position(0, in: cs).of, 4)
    }
}

final class CoverTrimTests: XCTestCase {
    /// A light 200×300 cover with a 2 px black line on top and left and a 1 px dark line on the right.
    func makeCover() -> CGImage {
        let w = 200, h = 300
        let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0,
                            space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        ctx.setFillColor(red: 0.92, green: 0.9, blue: 0.86, alpha: 1); ctx.fill(CGRect(x: 0, y: 0, width: w, height: h))
        ctx.setFillColor(red: 0.8, green: 0.2, blue: 0.2, alpha: 1); ctx.fill(CGRect(x: 40, y: 100, width: 120, height: 60))
        ctx.setFillColor(red: 0, green: 0, blue: 0, alpha: 1)
        ctx.fill(CGRect(x: 0, y: h - 2, width: w, height: 2))   // top (CG origin is bottom-left)
        ctx.fill(CGRect(x: 0, y: 0, width: 2, height: h))       // left
        ctx.setFillColor(red: 0.1, green: 0.1, blue: 0.1, alpha: 1)
        ctx.fill(CGRect(x: w - 1, y: 0, width: 1, height: h))   // right
        return ctx.makeImage()!
    }

    func testTrimsDarkEdgeLines() {
        let t = CoverTrim.trim(makeCover())
        XCTAssertEqual(t.width, 197)
        XCTAssertEqual(t.height, 298)
    }

    func testLeavesACleanCoverAlone() {
        let ctx = CGContext(data: nil, width: 100, height: 150, bitsPerComponent: 8, bytesPerRow: 0,
                            space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        ctx.setFillColor(red: 0.9, green: 0.9, blue: 0.9, alpha: 1); ctx.fill(CGRect(x: 0, y: 0, width: 100, height: 150))
        let img = ctx.makeImage()!
        XCTAssertEqual(CoverTrim.trim(img).width, 100)
        XCTAssertEqual(CoverTrim.trim(img).height, 150)
    }
}

final class FurthestTests: XCTestCase {
    @MainActor
    func testFurthestNeverDecreasesAndSurvivesAChapterJump() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("furthest-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: root) }
        let store = LibraryStore(paths: AppPaths(root: root))
        let id = UUID()
        var s = ReadingState(bookID: id)
        s.narratorTime = 31_240
        s.reading = TextAnchor(word: 92_602, page: 362, quote: "q")
        store.setState(s, immediately: true)
        XCTAssertEqual(store.states[id]?.furthest?.reading.word, 92_602)

        // Jump back to chapter 2.
        var back = store.state(for: id)
        back.narratorTime = 1_200
        back.reading = TextAnchor(word: 3_000, page: 12, quote: "c2")
        back.furthest = nil   // even a save that drops it can't lower it
        store.setState(back, immediately: true)
        XCTAssertEqual(store.states[id]?.reading.word, 3_000)
        XCTAssertEqual(store.states[id]?.furthest?.reading.word, 92_602)
        XCTAssertEqual(store.states[id]?.furthest?.narratorTime, 31_240)
    }

    func testRaiseTakesTheFurtherOfEach() {
        var s = ReadingState(bookID: UUID())
        s.narratorTime = 100; s.reading = TextAnchor(word: 50, page: 1, quote: "")
        var other = ReadingState(bookID: s.bookID)
        other.narratorTime = 90; other.reading = TextAnchor(word: 80, page: 2, quote: "")
        s.raiseFurthest(with: other)
        XCTAssertEqual(s.furthest?.narratorTime, 100)
        XCTAssertEqual(s.furthest?.reading.word, 80)
    }

    func testOldSavesWithoutFurthestStillDecode() throws {
        // A save written before `furthest` existed has no such key.
        var obj = try JSONSerialization.jsonObject(with: JSONEncoder.iso.encode(ReadingState(bookID: UUID()))) as! [String: Any]
        obj["furthest"] = nil
        let s = try JSONDecoder.iso.decode(ReadingState.self, from: JSONSerialization.data(withJSONObject: obj))
        XCTAssertNil(s.furthest)
    }

    func testRailTitlesAreCleaned() {
        XCTAssertEqual(ChapterTitle.clean("CHAPTER 8"), "Chapter 8")
        XCTAssertEqual(ChapterTitle.clean("THE ART OF GATHERING"), "The Art of Gathering")
        XCTAssertEqual(ChapterTitle.clean("Introduction ....... 12"), "Introduction")
    }
}

final class FlowPunctuationTests: XCTestCase {
    func testClosingPunctuationAndContractionTailsStayWithTheWordBefore() {
        for t in ["’", "”", ",", "’,", ".”", ")", "…"] { XCTAssertTrue(FlowText.isClosingOnly(t), t) }
        for t in ["’s", "’re", "’d", "’ll", "’ve", "'s"] { XCTAssertTrue(FlowText.isContractionTail(t), t) }
        for t in ["walk", "’Tis", "—H.", "“Hello"] {
            XCTAssertFalse(FlowText.isClosingOnly(t), t)
        }
        XCTAssertFalse(FlowText.isContractionTail("’Tis"))
        XCTAssertTrue(FlowText.isOpeningOnly("“"))
        XCTAssertFalse(FlowText.isOpeningOnly("“Hello"))
    }
}

final class FlowWordRangeTests: XCTestCase {
    func testWordRangesPointAtTheirWords() {
        var f = FlowText()
        f.string = "Hello there,\nnext line"
        f.wordStarts = [0, 6, 13, 18]
        let ns = f.string as NSString
        XCTAssertEqual(ns.substring(with: f.range(ofWord: 0)!), "Hello")
        XCTAssertEqual(ns.substring(with: f.range(ofWord: 1)!), "there,")
        XCTAssertEqual(ns.substring(with: f.range(ofWord: 3)!), "line")
        XCTAssertNil(f.range(ofWord: 9))
    }
}

final class LyricsTests: XCTestCase {
    func testLinesBreakAtSentencesAndLongClauses() {
        let words = "He said hello. Then he left, and nobody saw him again for a very long time because the road was long and dark and the night was colder than anyone remembered it being. End.".split(separator: " ").map(String.init)
        let s = Lyrics.lineStarts(words: words)
        XCTAssertEqual(s.first, 0)
        XCTAssertEqual(words[s[1]], "Then")
        XCTAssertTrue(s.count >= 3)
        for (a, b) in zip(s, s.dropFirst()) { XCTAssertLessThanOrEqual(b - a, Lyrics.maxWords) }
        XCTAssertEqual(Lyrics.line(of: 1, in: s), 0)
        XCTAssertEqual(Lyrics.line(of: s[1], in: s), 1)
        XCTAssertEqual(Lyrics.line(of: words.count - 1, in: s), s.count - 1)
    }
}
