import PDFKit
import XCTest
@testable import Calliope

final class TranscriptTests: XCTestCase {
    func fixture(_ name: String, _ ext: String) -> URL {
        Bundle(for: Self.self).url(forResource: name, withExtension: ext)!
    }

    /// Regression fixture from the spec: 285 words, declared 81.27 s, final word 88.61–90 s.
    func testSampleQuarantinesWordsPastTheAudio() throws {
        let t = try TranscriptValidator.decode(Data(contentsOf: fixture("sample.words", "json")))
        XCTAssertEqual(t.words.count, 285)
        let v = TranscriptValidator.validate(t, actualDuration: 81.266939)
        XCTAssertEqual(v.quarantined, 22)
        XCTAssertEqual(v.words.count, 263)
        XCTAssertTrue(v.words.allSatisfy { $0.start >= 0 && $0.start <= $0.end && $0.end <= 81.266939 })
        XCTAssertFalse(v.warnings.isEmpty)
    }

    func testRejectsNonFiniteReversedAndOutOfOrder() {
        let t = WebTranscript(files: nil, words: [
            .init(w: "a", s: 0, e: 1), .init(w: "b", s: .nan, e: 2), .init(w: "c", s: 3, e: 2),
            .init(w: "d", s: 0.5, e: 0.6), .init(w: "e", s: 2, e: 3), .init(w: "f", s: -1, e: 0),
        ])
        let v = TranscriptValidator.validate(t, actualDuration: 10)
        XCTAssertEqual(v.words.map(\.text), ["a", "d", "e"])
        XCTAssertEqual(v.quarantined, 3)
    }

    func testRejectsMalformedAndDuplicateTracks() {
        XCTAssertThrowsError(try TranscriptValidator.decode(Data("{\"words\":[]}".utf8)))
        XCTAssertThrowsError(try TranscriptValidator.decode(Data("not json".utf8)))
        XCTAssertThrowsError(try TranscriptValidator.decode(Data("[1,2,3]".utf8)))
        let dup = #"{"files":[{"name":"a.mp3","duration":1},{"name":"a.mp3","duration":2}],"words":[{"w":"x","s":0,"e":1}]}"#
        XCTAssertThrowsError(try TranscriptValidator.decode(Data(dup.utf8))) { XCTAssertEqual($0 as? TranscriptError, .duplicateTrackNames) }
        let bad = #"{"files":[{"name":"a.mp3","duration":0}],"words":[{"w":"x","s":0,"e":1}]}"#
        XCTAssertThrowsError(try TranscriptValidator.decode(Data(bad.utf8)))
    }

    func testClockParse() {
        XCTAssertEqual(Clock.parse("4500"), 4500)
        XCTAssertEqual(Clock.parse("1:15:00"), 4500)
        XCTAssertEqual(Clock.parse("75:00"), 4500)
        XCTAssertEqual(Clock.parse("1h15m"), 4500)
        XCTAssertEqual(Clock.parse("75m"), 4500)
        XCTAssertEqual(Clock.parse("1h15m30s"), 4530)
        XCTAssertNil(Clock.parse("soon"))
        XCTAssertEqual(Clock.format(4530), "1:15:30")
        XCTAssertEqual(Clock.format(65), "1:05")
    }
}

final class TrackMapTests: XCTestCase {
    func testGlobalToTrackAndBoundaries() {
        let m = TrackMap(durations: [10, 20, 5])
        XCTAssertEqual(m.total, 35)
        XCTAssertEqual(m.locate(0).track, 0)
        XCTAssertEqual(m.locate(9.5).track, 0)
        // At a boundary the next track wins.
        XCTAssertEqual(m.locate(10).track, 1); XCTAssertEqual(m.locate(10).local, 0)
        XCTAssertEqual(m.locate(31).track, 2); XCTAssertEqual(m.locate(31).local, 1, accuracy: 1e-9)
        // Past the end clamps to the end.
        XCTAssertEqual(m.locate(99).track, 2); XCTAssertEqual(m.locate(99).local, 5)
        XCTAssertEqual(m.locate(-3).local, 0)
        XCTAssertEqual(m.global(track: 1, local: 4), 14)
    }
}

final class AlignmentTests: XCTestCase {
    func testNormMatchesWeb() {
        XCTAssertEqual(TextNorm.norm("Point,"), "point")
        XCTAssertEqual(TextNorm.norm("ﬁnally"), "finally") // ligature
        XCTAssertEqual(TextNorm.norm("Café’s"), "cafes")
        XCTAssertEqual(TextNorm.norm("—"), "")
    }

    private func words(_ s: String, start: Double = 0, step: Double = 0.5) -> [ValidatedTranscript.Word] {
        s.split(separator: " ").enumerated().map { .init(text: String($1), start: start + Double($0) * step, end: start + Double($0) * step + step) }
    }

    func testAnchorsAreMonotonicAndExact() {
        let text = "the quick brown fox jumps over the lazy dog and then the quick brown cat sleeps under a warm sun all day"
        let book = text.split(separator: " ").map { TextNorm.norm(String($0)) }
        let m = AlignmentMap(bookNorms: book, transcript: words(text), duration: 100)
        XCTAssertFalse(m.anchors.isEmpty)
        for (a, b) in zip(m.anchors, m.anchors.dropFirst()) { XCTAssertLessThan(a.word, b.word); XCTAssertLessThanOrEqual(a.time, b.time) }
        XCTAssertEqual(m.time(forWord: 4), 2, accuracy: 1e-9)  // "jumps"
        XCTAssertEqual(m.word(forTime: 2), 4)
    }

    func testRepeatedPhrasesAreNotAnchors() {
        // "a b c d" appears twice in the book: not unique, so not matched.
        let book = "a b c d x y z w a b c d".split(separator: " ").map(String.init)
        let anchors = AlignmentMap.buildAnchors(book: book, transcript: words("a b c d"))
        XCTAssertTrue(anchors.isEmpty)
    }

    func testBookWithExtraFrontMatterStillAligns() {
        let narration = (0..<400).map { "w\($0)" }.joined(separator: " ")
        let book = (["copyright", "page", "contents"] + narration.split(separator: " ").map(String.init)).map { TextNorm.norm($0) }
        let m = AlignmentMap(bookNorms: book, transcript: words(narration), duration: 200)
        XCTAssertEqual(m.time(forWord: 3 + 100), 50, accuracy: 1e-9)
        XCTAssertEqual(m.word(forTime: 50), 103)
        if case .ready = m.quality {} else { XCTFail("expected ready, got \(m.quality)") }
    }

    func testProportionalFallback() {
        let m = AlignmentMap(anchors: [], wordCount: 100, duration: 50)
        XCTAssertEqual(m.time(forWord: 50), 25)
        XCTAssertEqual(m.word(forTime: 25), 50)
        XCTAssertEqual(m.quality, .estimated)
    }

    func testSyncCorrectionArithmetic() {
        let c = SyncCorrection.align(word: 10, sourceTime: 40, audioTime: 43.5, duration: 100)!
        XCTAssertEqual(c.offset, 3.5)
        XCTAssertEqual(c.playback(fromSource: 40), 43.5)
        XCTAssertEqual(c.source(fromPlayback: 43.5), 40)
        XCTAssertNil(SyncCorrection.align(word: 10, sourceTime: 40, audioTime: 120, duration: 100))
        XCTAssertNil(SyncCorrection.align(word: 10, sourceTime: .nan, audioTime: 1, duration: 100))
    }

    /// Against the real sample PDF and transcript, the native tokens align like the web's.
    func testSamplePDFAligns() throws {
        let b = Bundle(for: Self.self)
        let doc = try XCTUnwrap(PDFDocument(url: b.url(forResource: "sample", withExtension: "pdf")!))
        let text = try XCTUnwrap(BookText.extract(from: doc))
        XCTAssertGreaterThan(text.words.count, 200)
        let t = try TranscriptValidator.decode(Data(contentsOf: b.url(forResource: "sample.words", withExtension: "json")!))
        let v = TranscriptValidator.validate(t, actualDuration: 81.266939)
        let m = AlignmentMap(bookNorms: text.norms, transcript: v.words, duration: 81.266939)
        XCTAssertGreaterThan(m.anchors.count, 150, "coverage \(m.coverage)")
        // Active word follows player time within 250 ms at anchors.
        for a in m.anchors.prefix(100) { XCTAssertEqual(m.word(forTime: a.time + 0.01), a.word, accuracy: 1) }
        // Each word maps back to its page text.
        let w = m.anchors[20].word
        XCTAssertEqual(TextNorm.norm(text.text(of: w)), text.norms[w])
    }
}

final class BookTextTests: XCTestCase {
    func testTokenRangesAndLookup() {
        var t = BookText()
        t.pageStarts = [0]
        t.pageStrings = ["Nobody  in\nthe village"]
        BookText.tokenize(t.pageStrings[0], page: 0, into: &t)
        XCTAssertEqual(t.words.count, 4)
        XCTAssertEqual(t.text(of: 3), "village")
        XCTAssertEqual(t.word(page: 0, character: 0), 0)
        XCTAssertEqual(t.word(page: 0, character: 8), 1)  // inside the double space → next word
        XCTAssertEqual(t.word(page: 0, character: 15), 3)
        let a = t.anchor(for: 2)
        XCTAssertEqual(t.resolve(a), 2)
        XCTAssertEqual(t.resolve(TextAnchor(word: 2, page: 0, quote: "stale quote")), 0) // falls back to page start
        XCTAssertEqual(t.search("VILLAGE").first?.word, 3)
    }
}
