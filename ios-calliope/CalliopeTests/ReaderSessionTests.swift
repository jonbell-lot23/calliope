import XCTest
@testable import Calliope

/// The session coordinator over a real imported book and player, for rules the pure reducer can't see.
@MainActor
final class ReaderSessionTests: XCTestCase {
    var root: URL!
    var paths: AppPaths { AppPaths(root: root) }

    override func setUp() async throws {
        root = FileManager.default.temporaryDirectory.appendingPathComponent("calliope-session-\(UUID().uuidString)")
        try paths.prepare()
    }
    override func tearDown() async throws { try? FileManager.default.removeItem(at: root) }

    func openSample() async throws -> (ReaderSession, LibraryStore) {
        let b = Bundle(for: Self.self)
        let files = [b.url(forResource: "sample", withExtension: "pdf")!, b.url(forResource: "sample", withExtension: "mp3")!,
                     b.url(forResource: "sample.words", withExtension: "json")!]
        let imp = ImportCoordinator(paths: paths)
        let book = try imp.commit(try await imp.stage(files) { _ in })
        let store = LibraryStore(paths: paths)
        store.add(book)
        let s = ReaderSession(book: book, store: store, player: PlaybackController())
        s.load { true }
        for _ in 0..<200 where s.isLoading { try await Task.sleep(for: .milliseconds(50)) }
        XCTAssertFalse(s.isLoading)
        XCTAssertNil(s.loadError)
        return (s, store)
    }

    /// Read to the middle of the book, then Listen: the audio starts at the sentence being read, not where
    /// the narrator last stopped.
    func testListenStartsAtTheReadingPlace() async throws {
        let (s, _) = try await openSample()
        defer { s.close() }
        guard let text = s.text, let map = s.map else { return XCTFail("the sample is aligned") }
        let mid = text.words.count / 2
        s.send(.userScrolled(text.anchor(for: mid)))
        s.send(.selectMode(.listen))
        let start = text.sentenceStart(atOrBefore: mid)
        let heard = s.word(atTime: s.state.narratorTime) ?? -1
        XCTAssertLessThanOrEqual(abs(heard - start), 1, "Listen must start at the sentence being read")
        XCTAssertLessThanOrEqual(abs(s.state.narratorTime - map.time(forWord: start)), 0.5)

        // Back to Read, scroll further on, then Play: again from the reading place.
        s.send(.selectMode(.read))
        let later = min(text.words.count - 1, mid + 40)
        s.send(.userScrolled(text.anchor(for: later)))
        s.send(.play)
        let start2 = text.sentenceStart(atOrBefore: later)
        XCTAssertLessThanOrEqual(abs((s.word(atTime: s.state.narratorTime) ?? -1) - start2), 1)
    }

    /// Read on in text (here or elsewhere) while the book was left in Listen: opening it again puts the
    /// narrator at the reading place, not back where the audio last stopped.
    func testOpeningInListenAfterReadingOnStartsAtTheReadingPlace() async throws {
        let (s0, store) = try await openSample()
        guard let text = s0.text else { return XCTFail("the sample has text") }
        let book = s0.book
        s0.close()
        let mid = text.words.count / 2
        var st = store.state(for: book.id)
        st.mode = .listen
        st.narratorTime = 0
        st.reading = text.anchor(for: mid)
        store.setState(st, immediately: true)
        let s = ReaderSession(book: book, store: store, player: PlaybackController())
        s.load { true }
        for _ in 0..<200 where s.isLoading { try await Task.sleep(for: .milliseconds(50)) }
        defer { s.close() }
        let start = text.sentenceStart(atOrBefore: mid)
        XCTAssertLessThanOrEqual(abs((s.word(atTime: s.state.narratorTime) ?? -1) - start), 1)
    }

    func testPlayAfterALapsedSleepTimerStillPlays() async throws {
        let (s, _) = try await openSample()
        defer { s.close() }
        s.setSleep(until: Date().addingTimeInterval(-1)) // ran out while suspended, unnoticed
        s.send(.togglePlay)
        XCTAssertTrue(s.state.wantsPlay, "the first Play after the timer lapsed must not be swallowed")
        XCTAssertNil(s.sleepDeadline)
    }

    func testToggleAtTheMomentTheTimerEndsDoesNotRestart() async throws {
        let (s, _) = try await openSample()
        defer { s.close() }
        s.send(.play)
        s.setSleep(until: Date().addingTimeInterval(-1))
        s.send(.togglePlay)
        XCTAssertFalse(s.state.wantsPlay)
        XCTAssertNil(s.sleepDeadline)
    }

    func testSkippingPastTheEndWhilePlayingFinishesTheBook() async throws {
        let (s, _) = try await openSample()
        defer { s.close() }
        s.send(.play)
        s.seek(to: s.player.duration + 30)
        for _ in 0..<100 where s.player.isSeeking { try await Task.sleep(for: .milliseconds(50)) }
        XCTAssertFalse(s.player.isSeeking)
        XCTAssertFalse(s.state.wantsPlay, "at the end of the book the button must go back to Play, not sit on Pause over silence")
        XCTAssertEqual(s.player.time, s.player.duration, accuracy: 0.01)
    }

    /// The player ticks ten times a second. If a tick writes anything the controls read, the transport bar
    /// and toolbar redraw ten times a second, and a Menu redrawn that often drops the tap that opens it:
    /// the speed could only be changed after pausing.
    func testPlaybackTicksDoNotRedrawTheControls() async throws {
        let (s, store) = try await openSample()
        defer { s.close() }
        final class Flag: @unchecked Sendable { var fired = false }
        let redrawn = Flag()
        withObservationTracking {
            _ = s.state.mode; _ = s.state.wantsPlay; _ = s.speed; _ = s.sleepDeadline
        } onChange: { redrawn.fired = true }
        for t in stride(from: 1.0, to: 3.0, by: 0.1) { s.player.onTick?(t) }
        XCTAssertFalse(redrawn.fired, "a playback tick invalidated the controls")
        // The narrator's place is still what gets saved.
        s.save(now: true)
        XCTAssertEqual(store.state(for: s.book.id).narratorTime, s.player.time, accuracy: 0.001)
    }

    func testSpeedFromOutsideTheMenuSnapsToAMenuStep() async throws {
        let (s, store) = try await openSample()
        defer { s.close() }
        s.setSpeed(1.3)
        XCTAssertEqual(s.speed, 1.25)
        XCTAssertEqual(s.player.rate, 1.25)
        XCTAssertEqual(store.state(for: s.book.id).speed, 1.25)
        s.setSpeed(3)
        XCTAssertEqual(s.speed, 2)
        s.setSpeed(.nan)
        XCTAssertEqual(s.speed, 2)
    }
}
