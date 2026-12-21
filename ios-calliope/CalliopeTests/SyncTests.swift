import XCTest
@testable import Calliope

final class PlaceMergeTests: XCTestCase {
    func asset(_ role: AssetRole, _ sha: String, duration: Double? = nil, pages: Int? = nil) -> Asset {
        Asset(id: UUID(), role: role, relativePath: "x", originalFilename: "x", byteCount: 1, sha256: sha, duration: duration, pageCount: pages)
    }
    lazy var book = Book(id: UUID(), title: "Together", author: "A", createdAt: .now, lastOpenedAt: nil,
                         pdf: asset(.pdf, "pdf1", pages: 100), audio: [asset(.audio, "aud1", duration: 10_000)], alignment: nil)
    let t0 = Date(timeIntervalSince1970: 1_800_000_000)

    func state(_ narrator: Double, word: Int = 0, page: Int = 0, at: Date) -> ReadingState {
        var s = ReadingState(bookID: book.id)
        s.narratorTime = narrator
        s.reading = TextAnchor(word: word, page: page, quote: "")
        s.updatedAt = at
        return s
    }

    func testNotStartedHereTakesTheOtherDevicesPlace() {
        let r = PlaceMerge.merge(local: nil, book: book, remotes: [("iPhone", state(9_000, at: t0))])
        XCTAssertEqual(r.adopt?.narratorTime, 9_000)
        XCTAssertNil(r.offer)
    }

    func testNewerAndAheadIsAdoptedSilently() {
        let local = state(5_000, at: t0)
        let r = PlaceMerge.merge(local: local, book: book, remotes: [("iPhone", state(6_000, at: t0.addingTimeInterval(3_600)))])
        XCTAssertEqual(r.adopt?.narratorTime, 6_000)
    }

    func testNewerButBehindIsOfferedNotForced() {
        let local = state(9_000, at: t0)
        let r = PlaceMerge.merge(local: local, book: book, remotes: [("iPhone", state(1_000, at: t0.addingTimeInterval(3_600)))])
        XCTAssertNil(r.adopt)
        XCTAssertEqual(r.offer?.state.narratorTime, 1_000)
    }

    func testOlderButAheadIsOffered() {
        let local = state(2_000, at: t0.addingTimeInterval(3_600))
        let r = PlaceMerge.merge(local: local, book: book, remotes: [("iPhone", state(8_000, at: t0))])
        XCTAssertNil(r.adopt)
        XCTAssertEqual(r.offer?.state.narratorTime, 8_000)
    }

    func testClockSkewWithinTwoMinutesIsNotTreatedAsNewer() {
        // The phone's clock runs a minute fast: its "newer" save isn't really newer, so no silent move back.
        let local = state(5_000, at: t0)
        let r = PlaceMerge.merge(local: local, book: book, remotes: [("iPhone", state(4_000, at: t0.addingTimeInterval(60)))])
        XCTAssertNil(r.adopt)
        XCTAssertNil(r.offer)
    }

    func testFurthestNeverRegresses() {
        var local = state(2_000, at: t0.addingTimeInterval(3_600))
        local.furthest = .init(narratorTime: 9_500, reading: TextAnchor(word: 90_000, page: 95, quote: ""))
        var remote = state(3_000, at: t0)
        remote.furthest = .init(narratorTime: 4_000, reading: .start)
        let r = PlaceMerge.merge(local: local, book: book, remotes: [("iPhone", remote)])
        XCTAssertNil(r.furthest, "nothing further than what this device already knew")
        var remote2 = state(3_000, at: t0)
        remote2.furthest = .init(narratorTime: 9_900, reading: .start)
        let r2 = PlaceMerge.merge(local: local, book: book, remotes: [("iPhone", remote2)])
        XCTAssertEqual(r2.furthest?.narratorTime, 9_900)
        XCTAssertEqual(r2.furthest?.reading.word, 90_000)
    }

    func testOfflineEditsOnBothDevicesThenTheLaterOneWins() {
        // Both read offline; the Mac (local) read later and further.
        let local = state(7_000, at: t0.addingTimeInterval(7_200))
        let r = PlaceMerge.merge(local: local, book: book, remotes: [("iPhone", state(6_500, at: t0.addingTimeInterval(3_600)))])
        XCTAssertNil(r.adopt)
        XCTAssertNil(r.offer)
    }

    func testBooksMatchBySameFilesAndPlacesTranslate() {
        let e = DevicePlaces.Entry(bookID: UUID(), title: "Together (new sync)", pdfSHA: "pdf1", audioSHAs: ["aud1"],
                                   state: state(9_000, word: 92_000, at: t0))
        XCTAssertTrue(PlaceMerge.matches(e, book))
        let otherPDF = DevicePlaces.Entry(bookID: UUID(), title: "x", pdfSHA: "zzz", audioSHAs: ["aud1"], state: state(9_000, word: 92_000, at: t0))
        XCTAssertTrue(PlaceMerge.matches(otherPDF, book))
        let t = PlaceMerge.translate(otherPDF, for: book)
        XCTAssertEqual(t.reading, .start, "word places don't carry across different PDFs")
        XCTAssertEqual(t.narratorTime, 9_000)
        XCTAssertEqual(t.bookID, book.id)
        let unrelated = DevicePlaces.Entry(bookID: UUID(), title: "x", pdfSHA: "p9", audioSHAs: ["a9"], state: state(1, at: t0))
        XCTAssertFalse(PlaceMerge.matches(unrelated, book))
    }

    func testRemoteSessionsAreRekeyedAndDeduped() {
        let phoneBook = UUID()
        let places = DevicePlaces(deviceID: "phone", deviceName: "iPhone", platform: "iphone", books: [], states: [:])
        var p = places
        p.books = [.init(bookID: phoneBook, title: "Together", pdfSHA: "pdf1", audioSHAs: ["aud1"], state: state(1, at: t0))]
        let s = ReadingSession(id: UUID(), bookID: phoneBook, bookTitle: "Together", device: .iphone, mode: .listen,
                               start: t0, end: t0.addingTimeInterval(600), timeZone: "UTC")
        let out = PlaceMerge.sessions([s], from: p, books: [book])
        XCTAssertEqual(out.first?.bookID, book.id)
    }
}

final class FurthestArrivalTests: XCTestCase {
    @MainActor
    func testAFurthestPlaceFromElsewhereDoesNotMakeThisDeviceLookNewer() {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("touch-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: root) }
        let store = LibraryStore(paths: AppPaths(root: root))
        let id = UUID()
        var s = ReadingState(bookID: id); s.narratorTime = 100
        store.setState(s, immediately: true)
        let when = store.states[id]!.updatedAt
        var raised = store.state(for: id)
        raised.furthest = .init(narratorTime: 9_000, reading: .start)
        store.setState(raised, immediately: true, touch: false)
        XCTAssertEqual(store.states[id]?.updatedAt, when)
        XCTAssertEqual(store.states[id]?.furthest?.narratorTime, 9_000)
    }
}

final class CoverLabelTests: XCTestCase {
    func asset(_ role: AssetRole, duration: Double? = nil, pages: Int? = nil) -> Asset {
        Asset(id: UUID(), role: role, relativePath: "x", originalFilename: "x", byteCount: 1, sha256: UUID().uuidString, duration: duration, pageCount: pages)
    }

    func testCompactDurations() {
        XCTAssertEqual(PlaceSync.compactDuration(12 * 60), "12m")
        XCTAssertEqual(PlaceSync.compactDuration(59 * 60), "59m")
        XCTAssertEqual(PlaceSync.compactDuration(80 * 60), "1h20m")
        XCTAssertEqual(PlaceSync.compactDuration(60 * 60), "1h")
        XCTAssertEqual(PlaceSync.compactDuration(3 * 3600 + 10 * 60), "3h")
        XCTAssertEqual(PlaceSync.leftLabel(chapter: 12 * 60, book: 3 * 3600), "12m/3h")
        XCTAssertEqual(PlaceSync.leftLabel(chapter: nil, book: 3 * 3600), "3h")
        XCTAssertNil(PlaceSync.leftLabel(chapter: nil, book: nil))
    }

    func testTimeLeftFromTheFurthestPlaceAtTheBooksSpeed() {
        let b = Book(id: UUID(), title: "T", author: "A", createdAt: .now, lastOpenedAt: nil,
                     pdf: asset(.pdf, pages: 100), audio: [asset(.audio, duration: 10_000)], alignment: nil)
        var s = ReadingState(bookID: b.id)
        s.narratorTime = 1_000
        s.speed = 2
        s.furthest = .init(narratorTime: 8_000, reading: .start)
        let left = PlaceSync.timeLeft(s, book: b, chapterStarts: [0, 5_000, 9_000])
        XCTAssertEqual(left.book ?? 0, 1_000, accuracy: 0.1)     // (10000 − 8000) / 2
        XCTAssertEqual(left.chapter ?? 0, 500, accuracy: 0.1)    // (9000 − 8000) / 2
        XCTAssertNil(PlaceSync.timeLeft(s, book: b, chapterStarts: nil).chapter)
    }

    func testHiddenFromReadingNowUntilReadAgain() {
        let t0 = Date(timeIntervalSince1970: 1_800_000_000)
        var s = ReadingState(bookID: UUID())
        s.updatedAt = t0
        XCTAssertFalse(PlaceSync.hiddenFromNow(s))
        s.hiddenFromNowAt = t0.addingTimeInterval(60)
        XCTAssertTrue(PlaceSync.hiddenFromNow(s))
        XCTAssertTrue(PlaceSync.hiddenFromNow(s, lastRead: t0))
        XCTAssertFalse(PlaceSync.hiddenFromNow(s, lastRead: t0.addingTimeInterval(120)), "read again after hiding")
        s.updatedAt = t0.addingTimeInterval(300)
        XCTAssertFalse(PlaceSync.hiddenFromNow(s), "place moved after hiding")
    }
}
