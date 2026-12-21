import XCTest
@testable import Calliope

/// The spec's state contract, one rule per test.
final class SessionStateTests: XCTestCase {
    let id = UUID()
    func make(mode: ReaderMode = .both, audio: Bool = true, text: Bool = true) -> SessionState {
        var saved = ReadingState(bookID: id)
        saved.mode = mode
        saved.reading = TextAnchor(word: 100, page: 3, quote: "")
        saved.narratorTime = 42
        return SessionState(restoring: saved, hasAudio: audio, hasText: text)
    }
    let other = TextAnchor(word: 500, page: 9, quote: "")

    func testRestoreIsAlwaysPaused() {
        for m in ReaderMode.allCases { XCTAssertFalse(make(mode: m).wantsPlay) }
        let s = make()
        XCTAssertEqual(s.reading.word, 100); XCTAssertEqual(s.narratorTime, 42)
    }

    func testReadPausesWithoutSeeking() {
        var s = make()
        s.reduce(.play)
        let fx = s.reduce(.selectMode(.read))
        XCTAssertFalse(s.wantsPlay)
        XCTAssertTrue(fx.contains(.pause))
        XCTAssertFalse(fx.contains { if case .seek = $0 { true } else { false } })
        XCTAssertEqual(s.narratorTime, 42)
        XCTAssertTrue(fx.contains(.showReading(s.reading)))
    }

    func testSelectingListenOrBothNeverStartsAudio() {
        var s = make(mode: .read)
        for m in [ReaderMode.listen, .both, .listen] {
            let fx = s.reduce(.selectMode(m))
            XCTAssertFalse(s.wantsPlay)
            XCTAssertFalse(fx.contains(.play))
        }
    }

    func testModeChangeKeepsPlaying() {
        var s = make(mode: .both)
        s.reduce(.play)
        let fx = s.reduce(.selectMode(.listen))
        XCTAssertTrue(s.wantsPlay)
        XCTAssertFalse(fx.contains(.pause))
    }

    func testPlayInReadSwitchesToBoth() {
        var s = make(mode: .read)
        let fx = s.reduce(.play)
        XCTAssertEqual(s.mode, .both)
        XCTAssertTrue(s.wantsPlay)
        XCTAssertTrue(fx.contains(.play))
    }

    func testPreviewIsSilent() {
        var s = make()
        let before = s
        let fx = s.reduce(.preview(other))
        XCTAssertTrue(fx.isEmpty)
        XCTAssertEqual(s.reading, before.reading)
        XCTAssertEqual(s.narratorTime, before.narratorTime)
        s.reduce(.dismissPreview)
        XCTAssertEqual(s, before)
    }

    func testReadHereMovesOnlyTheReadingPlace() {
        var s = make()
        s.reduce(.play)
        s.reduce(.preview(other))
        let fx = s.reduce(.readHere)
        XCTAssertEqual(s.reading, other)
        XCTAssertEqual(s.narratorTime, 42)
        XCTAssertEqual(s.mode, .read)
        XCTAssertFalse(s.wantsPlay)
        XCTAssertTrue(fx.contains(.pause))
        XCTAssertNil(s.preview)
    }

    func testListenHereSeeksThenPlays() {
        var s = make(mode: .read)
        s.reduce(.preview(other))
        let fx = s.reduce(.listenHere(time: 300))
        XCTAssertEqual(fx.first, .seek(300, thenPlay: true))
        XCTAssertFalse(fx.contains(.play), "play must wait for the seek to land")
        XCTAssertEqual(s.narratorTime, 300)
        XCTAssertEqual(s.mode, .both)
        XCTAssertEqual(s.reading.word, 100, "Listen here doesn't move the reading place")
    }

    func testListenHereNeedsAPreviewAndAudio() {
        var s = make()
        XCTAssertTrue(s.reduce(.listenHere(time: 3)).isEmpty)
        var noAudio = make(audio: false)
        noAudio.reduce(.preview(other))
        XCTAssertTrue(noAudio.reduce(.listenHere(time: 3)).isEmpty)
        XCTAssertEqual(noAudio.mode, .read)
        XCTAssertTrue(noAudio.reduce(.selectMode(.listen)).isEmpty)
        XCTAssertTrue(noAudio.reduce(.play).isEmpty)
    }

    func testScrollingDisengagesFollowAndReturnDoesNotSeek() {
        var s = make(mode: .both)
        XCTAssertTrue(s.follow)
        s.reduce(.userScrolled(other))
        XCTAssertFalse(s.follow)
        XCTAssertEqual(s.reading, other)
        let fx = s.reduce(.returnToNarration)
        XCTAssertTrue(s.follow)
        XCTAssertEqual(fx, [.showNarrator])
        XCTAssertEqual(s.reading, other, "following never rewrites the reading place")
    }

    func testFollowingNarrationDoesNotWriteReadingPlace() {
        var s = make(mode: .both)
        s.reduce(.play)
        for t in stride(from: 42.0, to: 200, by: 7) { s.reduce(.narratorMoved(t)) }
        XCTAssertEqual(s.reading.word, 100)
    }

    func testSystemPauseStaysPaused() {
        var s = make()
        s.reduce(.play)
        let fx = s.reduce(.systemPaused)
        XCTAssertFalse(s.wantsPlay)
        XCTAssertEqual(fx, [.pause, .saveNow])
    }

    func testAudioOnlyBookOpensInListen() {
        XCTAssertEqual(make(mode: .read, text: false).mode, .listen)
        XCTAssertEqual(make(mode: .both, audio: false).mode, .read)
    }
}

/// Switching modes never sends you back: reading picks up at the narrator when you were following it.
final class ModeSwitchPlaceTests: XCTestCase {
    func make(_ mode: ReaderMode, follow: Bool = true) -> SessionState {
        var saved = ReadingState(bookID: UUID())
        saved.mode = mode
        saved.reading = TextAnchor(word: 0, page: 0, quote: "")
        saved.follow = follow
        return SessionState(restoring: saved, hasAudio: true, hasText: true)
    }
    let narrator = TextAnchor(word: 92000, page: 360, quote: "n")

    func testListenToReadLandsAtTheNarratorsWord() {
        var s = make(.listen)
        s.catchUpReading(toNarrator: narrator, narratorWord: 92000, readingWord: 0)
        let fx = s.reduce(.selectMode(.read))
        XCTAssertEqual(s.reading.word, 92000)
        XCTAssertTrue(fx.contains(.showReading(narrator)))
    }

    func testBothToReadKeepsTheNarratorPlaceWhenFollowing() {
        var s = make(.both)
        s.catchUpReading(toNarrator: narrator, narratorWord: 92000, readingWord: 0)
        s.reduce(.selectMode(.read))
        XCTAssertEqual(s.reading.word, 92000)
    }

    func testNeverMovesBackwards() {
        var s = make(.both)
        s.reading = TextAnchor(word: 95000, page: 370, quote: "r")
        s.catchUpReading(toNarrator: narrator, narratorWord: 92000, readingWord: 95000)
        XCTAssertEqual(s.reading.word, 95000)
    }

    func testAPlaceTheReaderScrolledToIsKept() {
        var s = make(.both)
        s.reduce(.userScrolled(TextAnchor(word: 500, page: 9, quote: "")))   // follow off: they chose a place
        s.catchUpReading(toNarrator: narrator, narratorWord: 92000, readingWord: 500)
        XCTAssertEqual(s.reading.word, 500)
    }
}
