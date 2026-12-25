import XCTest
@testable import Calliope

final class FinishRuleTests: XCTestCase {
    let t0 = Date(timeIntervalSince1970: 1_800_000_000)
    let id = UUID()

    func testAutoFinishFiresOnceAndKeepsTheFirstDay() {
        var s = ReadingState(bookID: id)
        XCTAssertTrue(Finish.auto(&s, on: t0, now: t0))
        XCTAssertTrue(Finish.isFinished(s))
        XCTAssertFalse(Finish.auto(&s, on: t0.addingTimeInterval(86_400), now: t0.addingTimeInterval(86_400)))
        XCTAssertEqual(s.finish?.finishedOn, t0)
    }

    func testMarkNotFinishedStopsTheRuleFromRefinishing() {
        var s = ReadingState(bookID: id)
        Finish.auto(&s, on: t0, now: t0)
        Finish.mark(&s, finished: false, now: t0.addingTimeInterval(60))
        XCTAssertFalse(Finish.isFinished(s))
        XCTAssertFalse(Finish.auto(&s, on: t0.addingTimeInterval(120), now: t0.addingTimeInterval(120)))
        XCTAssertFalse(Finish.isFinished(s))
        // Marked again by hand: finished, still on the original day.
        Finish.mark(&s, finished: true, now: t0.addingTimeInterval(180))
        XCTAssertTrue(Finish.isFinished(s))
        XCTAssertEqual(s.finish?.finishedOn, t0)
    }

    func testNotFinishedPutsAHiddenBookBackOnReadingNow() {
        var s = ReadingState(bookID: id)
        s.updatedAt = t0
        s.hiddenFromNowAt = t0.addingTimeInterval(10)
        XCTAssertTrue(PlaceSync.hiddenFromNow(s))
        Finish.mark(&s, finished: false, now: t0.addingTimeInterval(20))
        XCTAssertFalse(PlaceSync.hiddenFromNow(s))
    }

    func testTheNewestDecisionSyncs() {
        let book = Book(id: id, title: "T", author: "A", createdAt: .now, lastOpenedAt: nil, pdf: nil, audio: [], alignment: nil)
        var local = ReadingState(bookID: id)
        Finish.auto(&local, on: t0, now: t0)
        var remote = ReadingState(bookID: id)
        Finish.mark(&remote, finished: false, now: t0.addingTimeInterval(300))
        XCTAssertEqual(PlaceMerge.merge(local: local, book: book, remotes: [("iPhone", remote)]).finish?.finished, false)
        // An older decision elsewhere doesn't undo a newer one here.
        XCTAssertNil(PlaceMerge.merge(local: remote, book: book, remotes: [("iPhone", local)]).finish)
    }
}

final class FinishStoreTests: XCTestCase {
    @MainActor
    func testAnOpenBooksStaleSaveDoesNotUndoAFinishOrAHide() {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("finish-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: root) }
        let store = LibraryStore(paths: AppPaths(root: root))
        let id = UUID()
        let stale = store.state(for: id)          // what an open book holds
        var s = store.state(for: id)
        Finish.mark(&s, finished: true)
        s.hiddenFromNowAt = .now
        store.setState(s, immediately: true, touch: false)
        store.setState(stale, immediately: true)  // the open book saves its place
        XCTAssertTrue(Finish.isFinished(store.states[id]))
        XCTAssertNotNil(store.states[id]?.hiddenFromNowAt)
    }

    @MainActor
    func testAFinishedSessionFromAnyDeviceMarksTheBookAndTakesItOffReadingNow() {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("finish-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: root) }
        let paths = AppPaths(root: root)
        let model = AppModel(paths: paths)
        let book = Book(id: UUID(), title: "Together", author: "A", createdAt: .now, lastOpenedAt: nil, pdf: nil, audio: [], alignment: nil)
        model.store.add(book)
        let activity = ActivityStore(paths: paths, device: .mac)
        model.activity = activity
        activity.onFinishedSession = { [weak model] in model?.checkFinishes() }
        let day = Date(timeIntervalSince1970: 1_800_000_000)
        var x = ReadingSession(id: UUID(), bookID: book.id, bookTitle: "Together", device: .iphone, mode: .read,
                               start: day.addingTimeInterval(-600), end: day, timeZone: "UTC")
        x.finishedBook = true
        x.finishedAt = day
        activity.setRemote([x])
        XCTAssertTrue(model.isFinished(book.id))
        XCTAssertEqual(model.store.states[book.id]?.finish?.finishedOn, day)
        XCTAssertEqual(model.finishedBooks.map(\.id), [book.id])
        XCTAssertTrue(model.coverLabel(book).hasPrefix("Finished "))

        let before = model.setFinished(book.id, false)
        XCTAssertFalse(model.isFinished(book.id))
        model.checkFinishes()                     // the rule doesn't put it back
        XCTAssertFalse(model.isFinished(book.id))
        model.restoreFinish(book.id, before)      // undo
        XCTAssertTrue(model.isFinished(book.id))
        XCTAssertEqual(model.store.states[book.id]?.finish?.finishedOn, day)
    }

    @MainActor
    func testNinetyFivePercentByAudioOrPagesIsFinished() {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("finish-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: root) }
        let model = AppModel(paths: AppPaths(root: root))
        func asset(_ role: AssetRole, duration: Double? = nil, pages: Int? = nil) -> Asset {
            Asset(id: UUID(), role: role, relativePath: "x", originalFilename: "x", byteCount: 1, sha256: UUID().uuidString, duration: duration, pageCount: pages)
        }
        let book = Book(id: UUID(), title: "T", author: "A", createdAt: .now, lastOpenedAt: nil,
                        pdf: asset(.pdf, pages: 1_000), audio: [asset(.audio, duration: 10_000)], alignment: nil)
        model.store.add(book)
        var s = model.store.state(for: book.id)
        s.narratorTime = 9_490                     // 94.9%
        model.store.setState(s, immediately: true)
        model.checkFinishes()
        XCTAssertFalse(model.isFinished(book.id))
        s = model.store.state(for: book.id)
        s.reading = TextAnchor(word: 0, page: 950, quote: "")   // 95.0% by pages
        model.store.setState(s, immediately: true)
        model.checkFinishes()
        XCTAssertTrue(model.isFinished(book.id))
    }
}

final class CollectionEntryTests: XCTestCase {
    let src = """
    export const books: Book[] = [
      { title: "Old", author: "A", source: "apple", status: "read", rating: 5 },
      { title: "Maybe", author: "B", source: "kindle", status: "unread", rating: 4 },
    ];
    """
    let day = Date(timeIntervalSince1970: 1_800_000_000)

    func testAddsOnceUnderItsOwnHeading() {
        let r = CollectionEntry.apply(to: src, title: "New \"Book\"", author: "C. D.", finishedOn: day, timeZone: TimeZone(identifier: "UTC")!)
        XCTAssertEqual(r?.change, .added)
        XCTAssertTrue(r!.text.contains(CollectionEntry.header))
        XCTAssertTrue(r!.text.contains(#"title: "New \"Book\"", author: "C. D.", source: "calliope", status: "read", rating: 3"#))
        XCTAssertTrue(r!.text.contains("Finished in Calliope on 15 Jan 2027."))
        XCTAssertTrue(r!.text.hasSuffix("];"))
        // Idempotent: a second run changes nothing, even with different case.
        XCTAssertNil(CollectionEntry.apply(to: r!.text, title: "new \"book\"", author: "c. d.", finishedOn: day))
        // A second book goes under the same heading.
        let r2 = CollectionEntry.apply(to: r!.text, title: "Other", author: "E", finishedOn: day)
        XCTAssertEqual(r2!.text.components(separatedBy: CollectionEntry.header).count, 2)
    }

    func testAnUnreadEntryIsMarkedReadNotDuplicated() {
        let r = CollectionEntry.apply(to: src, title: "Maybe", author: "B", finishedOn: day)
        XCTAssertEqual(r?.change, .markedRead)
        XCTAssertEqual(r!.text.components(separatedBy: "\"Maybe\"").count, 2)
        XCTAssertTrue(r!.text.contains(#"{ title: "Maybe", author: "B", source: "kindle", status: "read", rating: 4 }"#))
        XCTAssertNil(CollectionEntry.apply(to: src, title: "Old", author: "A", finishedOn: day))
    }

    func testTitlesMatchAcrossDevices() {
        XCTAssertTrue(CollectionEntry.sameTitle("Together (new sync)", "together"))
        XCTAssertFalse(CollectionEntry.sameTitle("Together", "Togetherness"))
    }
}

final class FlowJoinTests: XCTestCase {
    func testAContractionSplitAfterItsApostropheIsJoined() {
        XCTAssertTrue(FlowText.isSplitContraction(previous: "would’", "ve"))
        XCTAssertTrue(FlowText.isSplitContraction(previous: "they'", "ll"))
        XCTAssertTrue(FlowText.isSplitContraction(previous: "don’", "t"))
        XCTAssertFalse(FlowText.isSplitContraction(previous: "would’", "very"))
        XCTAssertFalse(FlowText.isSplitContraction(previous: "said.”", "ve"))
        // A word ending in an apostrophe doesn't end a sentence.
        XCTAssertFalse(FlowText.endsSentence("would’"))
        XCTAssertFalse(FlowText.endsSentence("dogs'"))
    }

    func testALowercaseContinuationIsNeverANewParagraph() {
        XCTAssertTrue(FlowText.continuesSentence("she"))
        XCTAssertTrue(FlowText.continuesSentence("“and"))
        XCTAssertFalse(FlowText.continuesSentence("She"))
        XCTAssertFalse(FlowText.continuesSentence("“Hey,"))
        // A quoted comma or a dialogue question doesn't end the sentence; a full stop inside a quote does.
        XCTAssertFalse(FlowText.endsSentence("Sam,”"))
        XCTAssertTrue(FlowText.endsSentence("up.”"))
        XCTAssertTrue(FlowText.endsSentence("game?”"))
        XCTAssertFalse(FlowText.endsSentence("note:", colon: false))
    }
}

final class ReadingRecordsTests: XCTestCase {
    var cal: Calendar = { var c = Calendar(identifier: .gregorian); c.timeZone = TimeZone(identifier: "UTC")!; c.firstWeekday = 2; return c }()

    func summary(_ minutes: [String: Double], pages: [String: Int] = [:]) -> ActivitySummary {
        var s = ActivitySummary()
        for (k, m) in minutes { var t = ActivityTotals(); t.seconds = m * 60; t.readSeconds = m * 60; t.pages = pages[k] ?? 0; s.days[k] = t }
        return s
    }

    func testTodayAgainstTheBestDayBefore() {
        let now = cal.date(from: DateComponents(year: 2026, month: 12, day: 20, hour: 12))!
        let s = summary(["2026-12-10": 74, "2026-12-19": 20, "2026-12-20": 18], pages: ["2026-12-10": 30, "2026-12-20": 12])
        let r = ReadingRecords.build(summary: s, log: s.log(startedOn: nil), today: now, calendar: cal)
        XCTAssertEqual(r.today, 18, accuracy: 0.01)
        XCTAssertEqual(r.bestDay, 74, accuracy: 0.01)
        let day = r.records.first { $0.id == "day" }!
        XCTAssertFalse(day.broken)
        XCTAssertEqual(day.toGo, 56, accuracy: 0.01)
        XCTAssertEqual(r.records.first { $0.id == "pages" }?.best, 30)
        // Two days in a row (19th and 20th): the current run isn't its own record to beat.
        let streak = r.records.first { $0.id == "streak" }!
        XCTAssertEqual(streak.current, 2)
        XCTAssertEqual(streak.best, 1)
        XCTAssertTrue(streak.broken)
        XCTAssertEqual(r.pagesThisYear.last?.value, 42)
    }

    func testBeatingTheRecordAndEmptyStates() {
        let now = cal.date(from: DateComponents(year: 2026, month: 12, day: 20, hour: 12))!
        let s = summary(["2026-12-01": 30, "2026-12-20": 45])
        let r = ReadingRecords.build(summary: s, log: s.log(startedOn: nil), today: now, calendar: cal)
        XCTAssertTrue(r.records.first { $0.id == "day" }!.broken)
        let empty = ReadingRecords.build(summary: ActivitySummary(), log: ActivityLog(), today: now, calendar: cal)
        XCTAssertFalse(empty.hasAnyReading)
        XCTAssertFalse(empty.records.contains { $0.broken })
    }
}

final class AppRouteTests: XCTestCase {
    func testRoutesSaveAndLoad() {
        let d = UserDefaults(suiteName: "route-\(UUID().uuidString)")!
        XCTAssertNil(AppRoute.load(from: d))
        let id = UUID()
        for r in [AppRoute.home, .library, .activity, .reader(book: id)] {
            r.save(to: d)
            XCTAssertEqual(AppRoute.load(from: d), r)
        }
    }

    func testAMissingBookGoesHome() {
        let d = UserDefaults(suiteName: "route-\(UUID().uuidString)")!
        let id = UUID()
        AppRoute.reader(book: id).save(to: d)
        XCTAssertEqual(AppRoute.launch(books: [], defaults: d), .home)
        let b = Book(id: id, title: "T", author: "A", createdAt: .now, lastOpenedAt: nil, pdf: nil, audio: [], alignment: nil)
        XCTAssertEqual(AppRoute.launch(books: [b], defaults: d), .reader(book: id))
        XCTAssertEqual(AppRoute.launch(books: [b], defaults: UserDefaults(suiteName: "route-\(UUID().uuidString)")!), .home)
        d.set(Data("nonsense".utf8), forKey: AppRoute.key)
        XCTAssertEqual(AppRoute.launch(books: [b], defaults: d), .home)
    }
}

final class SessionCountdownTests: XCTestCase {
    let t0 = Date(timeIntervalSince1970: 1_800_000_000)
    func sitting(_ minutes: Double) -> Sitting { Sitting(start: t0, end: t0, seconds: minutes * 60, listening: false, book: nil) }

    func testTargetIsThisBooksAverageOnceThereAreThreeElseOverall() {
        let all = [sitting(4), sitting(6), sitting(20)]
        XCTAssertEqual(SessionCountdown.target(book: [sitting(10), sitting(20), sitting(30)], all: all), 20 * 60)
        XCTAssertEqual(SessionCountdown.target(book: [sitting(10)], all: all), 10 * 60)
        XCTAssertNil(SessionCountdown.target(book: [], all: [sitting(5)]))
    }

    func testCountsDownPausesResumesAndFinishesOnce() {
        var c = SessionCountdown()
        var t = t0
        func tick(_ active: Bool, _ s: Double = 5) -> Bool {
            t = t.addingTimeInterval(s)
            return c.step(now: t, active: active, seconds: s) { 60 }
        }
        XCTAssertFalse(tick(true))
        XCTAssertEqual(c.target, 60)
        for _ in 0..<5 { XCTAssertFalse(tick(true)) }       // 30 s in
        XCTAssertEqual(c.elapsed, 30)
        for _ in 0..<12 { XCTAssertFalse(tick(false)) }     // a one-minute pause: same sitting
        XCTAssertEqual(c.elapsed, 30)
        XCTAssertFalse(tick(true))                          // resumes, 35 s
        XCTAssertEqual(c.elapsed, 35)
        var finished = 0
        for _ in 0..<10 { if tick(true) { finished += 1 } }
        XCTAssertEqual(finished, 1)
        XCTAssertTrue(c.isFinished)
        XCTAssertTrue(c.isVisible(now: c.finishedAt!.addingTimeInterval(1)))
        XCTAssertFalse(c.isVisible(now: c.finishedAt!.addingTimeInterval(10)))
        // A break longer than two minutes starts a new sitting with a fresh ring.
        t = t.addingTimeInterval(300)
        XCTAssertFalse(c.step(now: t, active: true, seconds: 5) { 60 })
        XCTAssertFalse(c.isFinished)
        XCTAssertEqual(c.elapsed, 5)
    }

    func testNoAverageNoRingAndAlreadyPastStaysAway() {
        var c = SessionCountdown()
        c.step(now: t0, active: true, seconds: 5) { nil }
        XCTAssertFalse(c.isVisible(now: t0))
        var d = SessionCountdown(target: 60)
        d.adopt(elapsedSoFar: 90)
        XCTAssertFalse(d.isVisible(now: t0))
    }
}

final class TypeCoverTests: XCTestCase {
    func testEveryBookGetsAStableColourAndBalancedTitle() {
        XCTAssertEqual(TypeCover.colorIndex("Tomorrow, and Tomorrow, and Tomorrow"), TypeCover.colorIndex("tomorrow, and tomorrow, and tomorrow"))
        XCTAssertTrue((0..<TypeCover.palette.count).contains(TypeCover.colorIndex("")))
        XCTAssertEqual(TypeCover.lines("Agency"), ["Agency"])
        let lines = TypeCover.lines("Tomorrow, and Tomorrow, and Tomorrow")
        XCTAssertGreaterThan(lines.count, 1)
        XCTAssertLessThanOrEqual(lines.count, 4)
        XCTAssertEqual(lines.joined(separator: " "), "Tomorrow, and Tomorrow, and Tomorrow")
    }

    /// A book with no PDF has no picture; the cover slot then draws the typographic cover (CoverView's
    /// fallback), so it is never empty.
    @MainActor
    func testABookWithNoPictureStillHasACover() {
        let b = Book(id: UUID(), title: "No Picture", author: "A", createdAt: .now, lastOpenedAt: nil, pdf: nil, audio: [], alignment: nil)
        XCTAssertNil(CoverStore.cover(for: b, paths: AppPaths(root: FileManager.default.temporaryDirectory)))
        XCTAssertFalse(TypeCover.lines(b.title).isEmpty)
    }
}

final class MindListTests: XCTestCase {
    func testPinsToggleMatchAcrossCopiesAndReorder() {
        var m = MindList()
        let t0 = Date(timeIntervalSince1970: 1_800_000_000)
        m.toggle(title: "Together", author: "Vivek H. Murthy", now: t0)
        XCTAssertTrue(m.contains(title: "Together (new sync)", author: "Vivek H. Murthy"))
        XCTAssertTrue(m.contains(title: "together", author: ""))           // a plan entry without the author
        m.toggle(title: "Moonbound", author: "Robin Sloan", now: t0)
        m.toggle(title: "Agency", author: "William Gibson", now: t0)
        m.move(from: [2], to: 0, now: t0)
        XCTAssertEqual(m.pins.map(\.title), ["Agency", "Together", "Moonbound"])
        m.toggle(title: "Together (new sync)", author: "Vivek H. Murthy", now: t0.addingTimeInterval(5))
        XCTAssertEqual(m.pins.map(\.title), ["Agency", "Moonbound"])
        var other = MindList(); other.updated = t0.addingTimeInterval(1)
        XCTAssertEqual(MindList.newest([m, other])?.updated, t0.addingTimeInterval(5))
        XCTAssertTrue(MindList().pins.isEmpty)                              // starts empty, never auto-filled
    }
}

final class CoverLookupTests: XCTestCase {
    func testChoosesTheMatchingWorkWithTheMostEditions() {
        let json = """
        {"docs":[
          {"title":"Invisible Cities 2","author_name":["Italo Calvino"],"cover_i":11,"edition_count":1},
          {"title":"Invisible Cities","author_name":["Someone Else"],"cover_i":22,"edition_count":90},
          {"title":"Invisible Cities","author_name":["Italo Calvino"],"cover_i":33,"edition_count":2},
          {"title":"Invisible Cities","author_name":["Italo Calvino"],"cover_i":44,"edition_count":40},
          {"title":"Invisible Cities","author_name":["Italo Calvino"],"edition_count":99}
        ]}
        """.data(using: .utf8)!
        XCTAssertEqual(CoverLookup.openLibraryCover(json, title: "Invisible Cities", author: "Italo Calvino")?.absoluteString,
                       "https://covers.openlibrary.org/b/id/44-L.jpg?default=false")
        XCTAssertNil(CoverLookup.openLibraryCover(Data("{\"docs\":[]}".utf8), title: "X", author: "Y"))
        XCTAssertEqual(CoverLookup.normal("Daisy Jones & The Six"), "daisy jones and the six")
    }

    func testGoogleThumbnailAtTheLargestSize() {
        let json = """
        {"items":[{"volumeInfo":{"title":"Breakneck","authors":["Dan Wang"],
          "imageLinks":{"thumbnail":"http://books.google.com/books/content?id=a&printsec=frontcover&img=1&zoom=1&edge=curl"}}}]}
        """.data(using: .utf8)!
        XCTAssertEqual(CoverLookup.googleCover(json, title: "Breakneck", author: "Dan Wang")?.absoluteString,
                       "https://books.google.com/books/content?id=a&printsec=frontcover&img=1&zoom=3")
    }
}

final class LibraryRemoveTests: XCTestCase {
    func testHideUnpinsAndHidesFromUpNext() {
        var m = MindList()
        m.toggle(title: "Breakneck", author: "Dan Wang")
        m.hide(title: "Breakneck", author: "Dan Wang")
        XCTAssertFalse(m.contains(title: "Breakneck", author: "Dan Wang"))
        XCTAssertTrue(m.isHidden("Breakneck (new edition)"))
        // Pinning it again brings it back.
        m.toggle(title: "Breakneck", author: "Dan Wang")
        XCTAssertFalse(m.isHidden("Breakneck"))
        XCTAssertTrue(m.contains(title: "Breakneck", author: "Dan Wang"))
    }

    func testOlderSavesWithoutAHiddenListStillRead() throws {
        let json = #"{"pins":[{"title":"A Book","author":"Someone"}],"updated":0}"#
        let m = try JSONDecoder().decode(MindList.self, from: Data(json.utf8))
        XCTAssertEqual(m.pins.count, 1)
        XCTAssertFalse(m.isHidden("A Book"))
    }

    @MainActor func testRemoveFinishAndUndo() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let model = AppModel(paths: AppPaths(root: dir))
        let book = Book(id: UUID(), title: "Made Up", author: "Nobody", createdAt: .now, lastOpenedAt: nil, pdf: nil, audio: [], alignment: nil)
        model.store.add(book)
        var s = model.store.state(for: book.id); s.narratorTime = 40
        model.store.setState(s, immediately: true)

        // Remove: off Reading now and unpinned; Undo puts both back.
        let before = model.store.states[book.id]?.updatedAt
        let r = model.removeFromLibrary(title: "Made Up", author: "Nobody", book: book.id, reading: true)
        XCTAssertEqual(r.kind, .removedFromReadingNow)
        XCTAssertTrue(PlaceSync.hiddenFromNow(model.store.states[book.id]))
        // Gone from every part of the Library: off Reading now and out of Up next.
        XCTAssertFalse(model.showsUpcoming(title: "Made Up", book: book.id))
        model.undo(r)
        XCTAssertTrue(model.showsUpcoming(title: "Made Up", book: book.id))
        XCTAssertFalse(PlaceSync.hiddenFromNow(model.store.states[book.id]))
        // Back in its old position: Undo doesn't make it the most recently read.
        XCTAssertEqual(model.store.states[book.id]?.updatedAt, before)
        XCTAssertEqual(model.store.states[book.id]?.narratorTime, 40)

        // Finish, then Undo: not finished, place unchanged.
        let f = model.finishFromLibrary(title: "Made Up", author: "Nobody", book: book.id)
        XCTAssertTrue(model.isFinished(book.id))
        XCTAssertFalse(model.showsUpcoming(title: "Made Up", book: book.id))
        model.undo(f)
        XCTAssertTrue(model.showsUpcoming(title: "Made Up", book: book.id))
        XCTAssertFalse(model.isFinished(book.id))
        XCTAssertEqual(model.store.states[book.id]?.narratorTime, 40)

        // An up-next book not in Calliope: hidden, then back.
        let h = model.removeFromLibrary(title: "Elsewhere", author: "Someone", book: nil, reading: false)
        XCTAssertEqual(h.kind, .hidden)
        XCTAssertTrue(model.mind.isHidden("Elsewhere"))
        model.undo(h)
        XCTAssertFalse(model.mind.isHidden("Elsewhere"))
    }
}

final class FinishElsewhereTests: XCTestCase {
    @MainActor func testFinishingAnUpNextBookAndUndo() {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let model = AppModel(paths: AppPaths(root: dir))
        XCTAssertTrue(model.showsUpcoming(title: "Paper Book", book: nil))
        let u = model.finishFromLibrary(title: "Paper Book", author: "Someone", book: nil)
        XCTAssertEqual(u.kind, .finishedElsewhere)
        XCTAssertEqual(u.message, "Completed Paper Book")
        XCTAssertFalse(model.showsUpcoming(title: "Paper Book", book: nil))
        XCTAssertEqual(model.mind.finished?.first?.title, "Paper Book")
        // Finishing twice doesn't list it twice.
        model.mind.finishElsewhere(title: "Paper Book", author: "Someone")
        XCTAssertEqual(model.mind.finished?.count, 1)
        model.undo(u)
        XCTAssertTrue(model.showsUpcoming(title: "Paper Book", book: nil))
        XCTAssertFalse(model.mind.isFinishedElsewhere("Paper Book"))
    }

    func testCollectionMarksAnUnreadEntryRead() {
        let src = "export const books = [\n  { title: \"Paper Book\", author: \"Someone\", status: \"unread\" },\n];"
        let r = CollectionEntry.apply(to: src, title: "Paper Book", author: "Someone", finishedOn: .now)
        XCTAssertEqual(r?.change, .markedRead)
        XCTAssertNil(CollectionEntry.apply(to: r!.text, title: "Paper Book", author: "Someone", finishedOn: .now))
    }
}

final class SectionStripTests: XCTestCase {
    func testOrderAndShortcuts() {
        XCTAssertEqual(AppSection.allCases, [.read, .library, .activity, .taste])
        XCTAssertEqual(AppSection.allCases.map(\.title), ["Read", "Library", "Activity", "Taste"])
        XCTAssertEqual(AppSection.allCases.map(\.digit), ["1", "2", "3", "4"])
        for s in AppSection.allCases { XCTAssertEqual(AppSection(digit: s.digit), s) }
        XCTAssertNil(AppSection(digit: "5"))
        XCTAssertEqual(AppSection.library.moved(2), .taste)
        XCTAssertNil(AppSection.read.moved(-1))
        XCTAssertNil(AppSection.taste.moved(1))
    }

    func testTheLastSectionComesBack() {
        let d = UserDefaults(suiteName: "strip-\(UUID().uuidString)")!
        let book = Book(id: UUID(), title: "T", author: "A", createdAt: .now, lastOpenedAt: nil, pdf: nil, audio: [], alignment: nil)
        for s in AppSection.allCases {
            s.route(book: book.id).save(to: d)
            XCTAssertEqual(AppRoute.launch(books: [book], defaults: d).section, s)
        }
        // Read with the book that was open comes back to that book.
        AppSection.read.route(book: book.id).save(to: d)
        XCTAssertEqual(AppRoute.launch(books: [book], defaults: d), .reader(book: book.id))
        // A book that's gone: still Read.
        XCTAssertEqual(AppRoute.launch(books: [], defaults: d).section, .read)
    }
}

final class LaunchOpensTheBookTests: XCTestCase {
    func testLaunchGoesToTheBookWheneverThereIsOne() {
        let d = UserDefaults(suiteName: "open-\(UUID().uuidString)")!
        let book = Book(id: UUID(), title: "T", author: "A", createdAt: .now, lastOpenedAt: nil, pdf: nil, audio: [], alignment: nil)
        // Last on the Library, Activity or Taste: still back to reading.
        for r in [AppRoute.library, .activity, .taste, .home] {
            r.save(to: d)
            XCTAssertEqual(AppRoute.opening(books: [book], defaults: d).section, .read)
        }
        AppRoute.reader(book: book.id).save(to: d)
        XCTAssertEqual(AppRoute.opening(books: [book], defaults: d), .reader(book: book.id))
        // No books: the Library.
        XCTAssertEqual(AppRoute.opening(books: [], defaults: d), .library)
    }
}

final class AppearanceTests: XCTestCase {
    func testDefaultsToSystem() {
        let d = UserDefaults(suiteName: "look-\(UUID().uuidString)")!
        XCTAssertEqual(AppAppearance.current(d), .system)
        XCTAssertNil(AppAppearance.system.colorScheme)
        d.set("dark", forKey: AppAppearance.key)
        XCTAssertEqual(AppAppearance.current(d), .dark)
        d.set("purple", forKey: AppAppearance.key)
        XCTAssertEqual(AppAppearance.current(d), .system)
    }
}

final class ReadingElsewhereTests: XCTestCase {
    func testElsewhereListOrderAndFinishes() {
        var m = MindList()
        let day = Date(timeIntervalSince1970: 1_800_000_000)
        m.readElsewhere(ReadingElsewhere(title: "Low", author: "A", progress: 0.12, source: "Apple Books", recordedOn: day))
        m.readElsewhere(ReadingElsewhere(title: "High", author: "B", progress: 0.76, source: "Apple Books", recordedOn: day))
        XCTAssertEqual(m.readingElsewhere.map(\.title), ["High", "Low"])
        // Updating a book replaces it rather than adding a second.
        m.readElsewhere(ReadingElsewhere(title: "Low", author: "A", progress: 0.15, source: "Apple Books", recordedOn: day))
        XCTAssertEqual(m.elsewhere?.count, 2)
        m.readElsewhere(ReadingElsewhere(title: "Barely", author: "C", progress: 0.03, source: "Apple Books", recordedOn: day))
        XCTAssertFalse(m.readingElsewhere.contains { $0.title == "Barely" })   // recorded, not on the Library
        m.hide(title: "Barely", author: "C")
        // Finished or not interested: off the list.
        m.finishElsewhere(title: "High", author: "B", on: day, yearOnly: true, source: "Apple Books")
        m.hide(title: "Low", author: "A")
        XCTAssertTrue(m.readingElsewhere.isEmpty)
        // A finished book isn't put back as being read.
        m.readElsewhere(ReadingElsewhere(title: "High", author: "B", progress: 0.9, source: "Apple Books", recordedOn: day))
        XCTAssertTrue(m.isFinishedElsewhere("High"))
        XCTAssertFalse(m.readingElsewhere.contains { $0.title == "High" })
    }

    func testYearCountsAndYearOnlyCollectionText() {
        var cal = Calendar(identifier: .gregorian); cal.timeZone = TimeZone(identifier: "UTC")!
        let jan = cal.date(from: DateComponents(year: 2026, month: 1, day: 1))!
        var m = MindList()
        m.readElsewhere(ReadingElsewhere(title: "Started", author: "A", progress: 0.1, source: "Apple Books", recordedOn: jan))
        m.finishElsewhere(title: "Done", author: "B", on: jan, yearOnly: true, source: "Apple Books")
        let c = YearBooks.counts(summary: ActivitySummary(), mind: m, year: 2026, calendar: cal)
        XCTAssertEqual(c.started, 2)
        XCTAssertEqual(c.finished, 1)
        let src = "export const books = [\n];"
        let apple = #"{"results":[{"trackName":"Done","artistName":"B Writer","artworkUrl100":"https://x/1.jpg/100x100bb.jpg"}]}"#
        XCTAssertEqual(CoverLookup.appleCover(Data(apple.utf8), title: "Done", author: "B Writer")?.absoluteString, "https://x/1.jpg/1000x1000bb.jpg")
        let r = CollectionEntry.apply(to: src, title: "Done", author: "B", finishedOn: jan, whyRead: "Finished in 2026, in Apple Books.")
        XCTAssertTrue(r!.text.contains("whyRead: \"Finished in 2026, in Apple Books.\""))
        XCTAssertFalse(r!.text.contains("Jan"))
    }
}

final class TodayTimelineTests: XCTestCase {
    var cal: Calendar = { var c = Calendar(identifier: .gregorian); c.timeZone = TimeZone(identifier: "UTC")!; return c }()
    func at(_ h: Int, _ m: Int = 0) -> Date { cal.date(from: DateComponents(year: 2026, month: 12, day: 21, hour: h, minute: m))! }
    func session(_ a: Date, _ b: Date, _ device: ActivityDevice = .mac, pages: Int = 0) -> ReadingSession {
        var s = ReadingSession(id: UUID(), bookID: nil, bookTitle: "Book", device: device, mode: .read, start: a, end: b, timeZone: "UTC")
        s.activeSeconds = b.timeIntervalSince(a); s.pagesAdvanced = pages
        return s
    }

    func testTimeToX() {
        let r = at(6)...at(24 - 1, 59)
        XCTAssertEqual(TodayTimeline.x(at(6), in: r, width: 1000), 0)
        XCTAssertEqual(TodayTimeline.x(at(15), in: r, width: 1000), 500, accuracy: 1)
        XCTAssertEqual(TodayTimeline.x(at(5), in: r, width: 1000), 0)   // clamped
    }

    func testShortVisitsKeepAMinimumWidth() {
        let v = TodayTimeline.Visit(start: at(9), end: at(9, 1), seconds: 60, pages: 0, books: [], devices: [.mac])
        let f = TodayTimeline.frame(v, in: at(6)...cal.date(byAdding: .day, value: 1, to: cal.startOfDay(for: at(6)))!, width: 900)
        XCTAssertEqual(f.width, 6)
    }

    func testOverlapAcrossDevicesMergesAndGlancesDrop() {
        let s = [session(at(9), at(9, 20), .mac, pages: 5), session(at(9, 15), at(9, 30), .iphone, pages: 3),
                 session(at(14), at(14, 0) + 10, .iphone),                     // a 10-second glance
                 session(at(20), at(20, 10), .iphone)]
        let v = TodayTimeline.visits(s, day: at(12), now: at(23), calendar: cal)
        XCTAssertEqual(v.count, 2)
        XCTAssertEqual(v[0].start, at(9)); XCTAssertEqual(v[0].end, at(9, 30))
        XCTAssertEqual(v[0].pages, 8)
        XCTAssertEqual(Set(v[0].devices), [.mac, .iphone])
        XCTAssertEqual(TodayTimeline.summary(v), "2 sessions today · 45 min · longest 35 min")
        XCTAssertEqual(TodayTimeline.summary([]), "No reading yet today")
    }

    func testTheReadingDayEndsAtFourAM() {
        ReadingDay.testHour = 4
        defer { ReadingDay.testHour = 0 }
        let next = cal.date(byAdding: .day, value: 1, to: at(0))!
        // 11:30pm, 12:30am and 3:59am are the same reading day; 4:01am is the next.
        let k = ReadingDay.key(at(23, 30), calendar: cal)
        XCTAssertEqual(k, "2026-12-21")
        XCTAssertEqual(ReadingDay.key(next.addingTimeInterval(30 * 60), calendar: cal), k)
        XCTAssertEqual(ReadingDay.key(next.addingTimeInterval(3 * 3600 + 59 * 60), calendar: cal), k)
        XCTAssertEqual(ReadingDay.key(next.addingTimeInterval(4 * 3600 + 60), calendar: cal), "2026-12-22")
        // The track runs 4am to 4am, and a 12:30am session sits at its right-hand end of the evening's day.
        let late = session(next.addingTimeInterval(30 * 60), next.addingTimeInterval(50 * 60))
        let v = TodayTimeline.visits([late], day: at(20), now: next.addingTimeInterval(3600), calendar: cal)
        XCTAssertEqual(v.count, 1)
        let r = TodayTimeline.range(v, day: at(20), calendar: cal)
        XCTAssertEqual(r.lowerBound, at(4))
        XCTAssertGreaterThan(TodayTimeline.x(late.start, in: r, width: 1000), 800)
        // Time over the boundary is split there, not at midnight.
        let split = ActivityCalendar.spread(3600, from: at(23, 30), to: next.addingTimeInterval(30 * 60), calendar: cal)
        XCTAssertEqual(split.keys.sorted(), ["2026-12-21"])
        let over = ActivityCalendar.spread(3600, from: next.addingTimeInterval(3.5 * 3600), to: next.addingTimeInterval(4.5 * 3600), calendar: cal)
        XCTAssertEqual(over["2026-12-21"] ?? 0, 1800, accuracy: 1)
        XCTAssertEqual(over["2026-12-22"] ?? 0, 1800, accuracy: 1)
    }

    func testYearGridStartsWithTheData() {
        let days = ["2026-12-12": ActivityTotals(seconds: 600), "2026-12-21": ActivityTotals(seconds: 300)]
        let w = ReadingSpan.weeks(days: days, today: at(12), calendar: cal, fitting: 60)
        XCTAssertTrue((2...3).contains(w))
        XCTAssertEqual(ReadingSpan.weeks(days: days, today: at(12), calendar: cal, fitting: 1), 1)
        XCTAssertEqual(ReadingSpan.weeks(days: [:], today: at(12), calendar: cal, fitting: 60), 1)
    }
}

final class RestorePlaceTests: XCTestCase {
    func text(_ pages: [String]) -> BookText {
        var t = BookText()
        for (i, p) in pages.enumerated() {
            t.pageStarts.append(t.words.count); t.pageStrings.append(p)
            BookText.tokenize(p, page: i, into: &t)
        }
        return t
    }

    func testAPlaceIsFoundAgainAfterTheTextShifts() {
        let original = text(["one two three four five six seven eight nine ten", "eleven twelve thirteen fourteen fifteen sixteen"])
        let a = original.anchor(for: 12)            // "thirteen"
        XCTAssertEqual(original.resolveWithSource(a).source, .exact)
        // A better extraction drops two words before it: the number moves, the words don't.
        let fixed = text(["one two three four five six seven eight", "eleven twelve thirteen fourteen fifteen sixteen"])
        let r = fixed.resolveWithSource(a)
        XCTAssertEqual(fixed.text(of: r.word), "thirteen")
        XCTAssertEqual(r.source, .quoteNearby)
    }

    func testTheLogKeepsTheLastTwenty() {
        let d = UserDefaults(suiteName: "restore-\(UUID().uuidString)")!
        for i in 0..<25 {
            RestoreLog.record(.init(date: .now, book: "B\(i)", savedWord: i, savedPage: 0, openedWord: i, source: "exact", savedAt: nil), d)
        }
        let e = RestoreLog.entries(d)
        XCTAssertEqual(e.count, 20)
        XCTAssertEqual(e.last?.book, "B24")
    }
}

final class TreemapTests: XCTestCase {
    func check(_ values: [Double], _ r: CGRect) {
        let rects = Treemap.layout(values, in: r)
        XCTAssertEqual(rects.count, values.count)
        let total = values.reduce(0, +), area = Double(r.width * r.height)
        for (v, x) in zip(values, rects) {
            XCTAssertEqual(Double(x.width * x.height), v / total * area, accuracy: area * 0.001)
            XCTAssertTrue(r.insetBy(dx: -0.01, dy: -0.01).contains(x), "inside the box")
        }
        for a in 0..<rects.count { for b in (a + 1)..<rects.count {
            let o = rects[a].intersection(rects[b])
            XCTAssertTrue(o.isNull || o.width * o.height < 0.01, "no overlap")
        } }
        XCTAssertEqual(Treemap.layout(values, in: r), rects, "deterministic")
    }

    func testTwoSittings() { check([22, 15], CGRect(x: 0, y: 0, width: 300, height: 200)) }
    func testManySmallOnesAreNearSquare() {
        let r = CGRect(x: 0, y: 0, width: 400, height: 260)
        check(Array(repeating: 2, count: 83), r)
        let rects = Treemap.layout(Array(repeating: 2, count: 83), in: r)
        let worst = rects.map { max($0.width / $0.height, $0.height / $0.width) }.max()!
        XCTAssertLessThan(worst, 3)
    }
    func testMixed() { check([45, 3, 12, 1, 30, 7, 7, 2], CGRect(x: 10, y: 20, width: 500, height: 180)) }
    func testDayBoxScalesWithTheDay() {
        let full = CGSize(width: 400, height: 200)
        XCTAssertEqual(Treemap.dayBox(total: 120, reference: 120, full: full), full)
        let quarter = Treemap.dayBox(total: 30, reference: 120, full: full)
        XCTAssertEqual(quarter.width, 400, "every day the full column wide")
        XCTAssertEqual(Double(quarter.width * quarter.height), 400 * 200 * 0.25, accuracy: 1)
        XCTAssertEqual(Treemap.dayBox(total: 0, reference: 120, full: full), .zero)
    }
}

final class SustainedReadingTests: XCTestCase {
    func testJumpingToTheEndAndBackDoesNotCount() {
        var g = SustainedReading(trusted: 20_000)
        let t = Date(timeIntervalSince1970: 1_800_000_000)
        XCTAssertNil(g.observe(130_000, at: t))                 // flick to the end
        XCTAssertNil(g.observe(130_050, at: t + 30))            // a glance there
        XCTAssertEqual(g.observe(20_100, at: t + 40), 20_100)   // back to where you were
        XCTAssertEqual(g.trusted, 20_100)
    }

    func testReadingPageByPageCounts() {
        var g = SustainedReading(trusted: 20_000)
        let t = Date(timeIntervalSince1970: 1_800_000_000)
        var w = 20_000
        for i in 1...20 { w += 300; XCTAssertEqual(g.observe(w, at: t + Double(i) * 60), w) }
        XCTAssertEqual(g.trusted, 26_000)
    }

    func testStayingAfterAJumpCounts() {
        var g = SustainedReading(trusted: 1_000)
        let t = Date(timeIntervalSince1970: 1_800_000_000)
        XCTAssertNil(g.observe(50_000, at: t))
        XCTAssertNil(g.observe(50_300, at: t + 60))
        XCTAssertEqual(g.observe(50_600, at: t + 130), 50_600)
    }

    @MainActor func testTheStoreOnlyRaisesFurthestByReading() {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let store = LibraryStore(paths: AppPaths(root: dir))
        let id = UUID()
        var s = ReadingState(bookID: id); s.reading = TextAnchor(word: 1000, page: 3, quote: "")
        store.setState(s, immediately: true)
        s.reading = TextAnchor(word: 1300, page: 4, quote: ""); store.setState(s, immediately: true)
        XCTAssertEqual(store.states[id]?.furthest?.reading.word, 1300)
        s.reading = TextAnchor(word: 90_000, page: 400, quote: ""); store.setState(s, immediately: true)
        XCTAssertEqual(store.states[id]?.furthest?.reading.word, 1300, "a jump doesn't move Furthest")
    }

    func testAPlaceIsCarriedToAnotherCopy() {
        let a = TextAnchor(word: 46_912, page: 195, quote: "worth exploring.) As part of their")
        let c = PlaceMerge.carry(a, from: 560, to: 505)
        XCTAssertEqual(c.page, 176)
        XCTAssertEqual(c.quote, a.quote)
        XCTAssertEqual(BookText.joinLetterSpaced("III U N F A I R  G A M E S 1 No one"), "III UNFAIR GAMES 1 No one")
    }
}

final class FinishedCountsTests: XCTestCase {
    func testOnlyWhatIsFinishedNowCounts() {
        var cal = Calendar(identifier: .gregorian); cal.timeZone = TimeZone(identifier: "UTC")!
        var sum = ActivitySummary()
        var b = BookActivity(id: "x", title: "Jumped To The End"); b.finishedOn = "2026-12-23"
        sum.books["x"] = b
        let fromSessions = YearBooks.counts(summary: sum, mind: MindList(), year: 2026, calendar: cal)
        XCTAssertEqual(fromSessions.finished, 1)
        let now = YearBooks.counts(summary: sum, mind: MindList(), year: 2026, calendar: cal, finishedNow: [])
        XCTAssertEqual(now.finished, 0, "un-finished: out of the count")
    }
}

final class SixHourBlocksTests: XCTestCase {
    func testBlocksAverageAndGaps() {
        var cal = Calendar(identifier: .gregorian); cal.timeZone = TimeZone(identifier: "UTC")!
        func at(_ d: Int, _ h: Int) -> Date { cal.date(from: DateComponents(year: 2026, month: 12, day: d, hour: h))! }
        let s = [Sitting(start: at(24, 7), end: at(24, 8), seconds: 600, listening: false, book: nil),
                 Sitting(start: at(24, 9), end: at(24, 10), seconds: 1200, listening: false, book: nil),
                 Sitting(start: at(25, 20), end: at(25, 21), seconds: 240, listening: false, book: nil),
                 Sitting(start: at(10, 9), end: at(10, 10), seconds: 9999, listening: false, book: nil)]   // too old
        let b = SixHourBlocks.build(s, now: at(25, 22), calendar: cal)
        XCTAssertEqual(b.count, 2, "only blocks with sittings; empty ones are gaps")
        XCTAssertEqual(b[0].start, at(24, 6)); XCTAssertEqual(b[0].minutes, 15, accuracy: 0.01)
        XCTAssertEqual(b[1].start, at(25, 18)); XCTAssertEqual(b[1].minutes, 4, accuracy: 0.01)
        XCTAssertEqual(SixHourBlocks.average(s, now: at(25, 22), calendar: cal)!, (10 + 20 + 4) / 3.0, accuracy: 0.01)
    }
}
