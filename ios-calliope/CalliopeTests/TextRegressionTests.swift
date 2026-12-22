import XCTest
import PDFKit
@testable import Calliope

/// The text failures we've actually hit, as short made-up snippets that mimic each one (no book text), plus a
/// check of every book on this machine.
final class TextRegressionTests: XCTestCase {
    /// A flow from paragraphs: "#" marks a heading.
    func flow(_ paras: [String]) -> FlowText {
        var f = FlowText()
        var word = 0
        for p in paras {
            let heading = p.hasPrefix("#")
            let body = heading ? String(p.dropFirst()) : p
            if !f.string.isEmpty { f.string += "\n" }
            let loc = (f.string as NSString).length
            f.string += body
            let n = max(1, body.split(separator: " ").count)
            f.paragraphs.append(.init(firstWord: word, lastWord: word + n - 1, page: 0,
                                      range: NSRange(location: loc, length: (body as NSString).length), isHeading: heading))
            word += n
        }
        return f
    }

    // Together: an indented block quote came out a line per paragraph.
    func testBlockQuoteLinesStayOneParagraph() {
        var run = 0
        for _ in 0..<5 {
            let r = FlowText.lineBreak(prevMinX: 100, prevMaxX: 480, minX: 100, left: 72, right: 540, indent: 9, width: 468,
                                       gap: 14, lineGap: 14, prevEndsSentence: false, blockRun: run)
            XCTAssertFalse(r.newParagraph)
            run = r.blockRun
        }
    }

    // Together: an em-dash fragment of a quote turned into a bold heading.
    func testEmDashFragmentIsNotAHeading() {
        XCTAssertFalse(FlowText.isHeading("someone tell you that you can’t do it—", words: 8, previous: "It began."))
        XCTAssertTrue(FlowText.isHeading("Parents in Community", words: 3, previous: "The end of a section."))
    }

    // Punctuation glue: a closing quote PDFKit reports on its own belongs to the word before it.
    func testClosingPunctuationGlues() {
        XCTAssertTrue(FlowText.isClosingOnly("”"))
        XCTAssertTrue(FlowText.isClosingOnly(","))
        XCTAssertTrue(FlowText.isContractionTail("’s"))
        XCTAssertTrue(FlowText.isOpeningOnly("“"))
    }

    // The Peripheral: "would’" | "ve been…" split across a break, and "Mara’" | "s lamp".
    func testSplitContractionsJoin() {
        XCTAssertTrue(FlowText.isSplitContraction(previous: "would’", "ve"))
        XCTAssertTrue(FlowText.isSplitContraction(previous: "Mara’", "s"))
        XCTAssertFalse(FlowText.endsSentence("would’"))
        XCTAssertTrue(FlowText.continuesSentence("ve"))
    }

    // The Peripheral: fragments cut at an apostrophe became chapters ("He was watching one of Tom’s").
    func testFragmentsAreNeverHeadingsOrChapters() {
        for t in ["He was watching one of Tom’s", "Tom’s", "Jess said. OTTO Tom’s", "Tom said. “Kim says they’re",
                  "“Yes,” Tom said", "the rest of a sentence"] {
            XCTAssertTrue(TextQuality.isFragmentHeading(t), t)
            XCTAssertFalse(FlowText.isHeading(t, words: t.split(separator: " ").count, previous: "Done."), t)
        }
        for t in ["Copper Lantern", "THE RAVENS’ GATE", "Pros vs. Cons of Rules", "—J. K. DOE", "“We Are Here” Days", "2. Title"] {
            XCTAssertFalse(TextQuality.isFragmentHeading(t), t)
        }
    }

    func testTheCheckerFindsEachKindOfProblem() {
        let bad = flow(["It was the kind of place you would’", "ve been to once.", "Mara’ s lamp pulsed.", "E",
                        "#He was watching one of Tom’s", "More text, then a never- theless.",
                        "HEADER", "Body one.", "HEADER", "Body two.", "HEADER", "Body three.", "HEADER", "Body four."])
        let q = TextQuality.check(flow: bad, chapters: [])
        XCTAssertEqual(q.count(.lowercaseStart), 1)
        XCTAssertEqual(q.count(.brokenSentence), 1)
        XCTAssertEqual(q.count(.splitWord), 2)
        XCTAssertEqual(q.count(.tinyParagraph), 1)
        XCTAssertEqual(q.count(.fragmentHeading), 1)
        XCTAssertEqual(q.count(.repeatedLine), 4)
        let fake = (0..<5).map { Chapter(title: "Tom’s", firstWord: $0 * 10) }
        XCTAssertGreaterThan(TextQuality.check(flow: flow(["Fine."]), chapters: fake).count(.implausibleChapters), 0)

        let good = flow(["#Chapter One", "“Hey, Sam,” she called.", "“You might’ve broken it.”", "He said nothing."])
        let g = TextQuality.check(flow: good, chapters: [Chapter(title: "Chapter One", firstWord: 0)])
        XCTAssertEqual(g.total, 0, g.summary)
        XCTAssertFalse(g.isBad)
    }

    // A book whose headings are a running head repeated over and over gets no chapter rail, not a fake one.
    func testRepeatedTitlesGiveNoRail() {
        let f = flow(["#Running Head", "Text.", "#Running Head", "Text.", "#Running Head", "Text."])
        var text = BookText()
        BookText.tokenize("Running Head Text. Running Head Text. Running Head Text.", page: 0, into: &text)
        text.pageStarts = [0]
        XCTAssertTrue(Chapters.build(doc: nil, text: text, flow: f).isEmpty)
    }

    #if os(macOS)
    /// Every book in Calliope on this Mac reads cleanly. Skipped where there are none (CI).
    func testEveryLocalBookReadsCleanly() throws {
        let books = FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Application Support/Calliope/Books")
        let pdfs = ((try? FileManager.default.contentsOfDirectory(at: books, includingPropertiesForKeys: nil)) ?? [])
            .flatMap { (try? FileManager.default.contentsOfDirectory(at: $0, includingPropertiesForKeys: nil)) ?? [] }
            .filter { $0.pathExtension == "pdf" }
        try XCTSkipIf(pdfs.isEmpty, "No books on this machine")
        for url in pdfs {
            guard let doc = PDFDocument(url: url), let t = BookText.extract(from: doc), let f = FlowText.build(text: t, doc: doc) else { continue }
            let q = TextQuality.check(flow: f, chapters: Chapters.build(doc: doc, text: t, flow: f))
            XCTAssertLessThanOrEqual(q.total, 5, "\(url.lastPathComponent): \(q.summary)")
            XCTAssertFalse(q.isBad, "\(url.lastPathComponent): \(q.summary)")
        }
    }
    #endif
}

/// Tomorrow, and Tomorrow, and Tomorrow (one PDF of it): every page began by repeating the last line of the
/// page before, so lines read twice. Made-up lines stand in for the book's.
final class PageOverlapTests: XCTestCase {
    func testAPageThatRepeatsTheEndOfTheLastIsTrimmed() {
        let tail = ["the ferry left at noon and nobody on it", "Mara told the boy to wait by the gate."]
        XCTAssertEqual(FlowText.repeatedLead(previousTail: tail, lines: ["Mara told the boy to wait by the gate.", "“Why?” he asked."]), 1)
        XCTAssertEqual(FlowText.repeatedLead(previousTail: tail, lines: tail + ["Then the rain came."]), 2)
        // A page that starts with different text, or with a short line that happens to match, is left alone.
        XCTAssertEqual(FlowText.repeatedLead(previousTail: tail, lines: ["The next morning was cold."]), 0)
        XCTAssertEqual(FlowText.repeatedLead(previousTail: ["Yes."], lines: ["Yes.", "She went home."]), 0)
    }

    func testTheCheckerCountsSentencesRepeatedBackToBack() {
        var f = FlowText()
        f.string = "Mara told the boy to wait by the gate. Mara told the boy to wait by the gate. He waited."
        f.paragraphs = [.init(firstWord: 0, lastWord: 17, page: 0, range: NSRange(location: 0, length: (f.string as NSString).length), isHeading: false)]
        XCTAssertEqual(TextQuality.check(flow: f, chapters: []).count(.duplicatedText), 1)
        f.string = "Mara told the boy to wait by the gate. Then the rain came, and the gate swung shut."
        f.paragraphs[0].range.length = (f.string as NSString).length
        XCTAssertEqual(TextQuality.check(flow: f, chapters: []).count(.duplicatedText), 0)
    }
}

/// Tomorrow, and Tomorrow, and Tomorrow: the rail listed copyright lines and the novel's in-story headlines,
/// not its ten parts ("IX" over a letter-spaced "P I O N E E R S"). Made-up stand-ins.
final class PartRailTests: XCTestCase {
    func flow(_ paras: [(String, Bool, String?)]) -> (FlowText, BookText) {
        var f = FlowText(), word = 0
        var text = BookText()
        for (body, heading, part) in paras {
            if !f.string.isEmpty { f.string += "\n" }
            let loc = (f.string as NSString).length
            f.string += body
            let n = max(1, body.split(separator: " ").count)
            f.paragraphs.append(.init(firstWord: word, lastWord: word + n - 1, page: 0,
                                      range: NSRange(location: loc, length: (body as NSString).length), isHeading: heading, partLabel: part))
            word += n
        }
        BookText.tokenize(f.string, page: 0, into: &text)
        text.pageStarts = [0]
        text.pageStrings = [f.string]
        return (f, text)
    }

    func testPartsAreTheRailAndHeadlinesAreNot() {
        let (f, text) = flow([
            ("X FALLING WATERS", true, "X"),                // a contents page that looks like a part
            ("I FIRST LIGHT", true, "I"),
            ("Some story.", false, nil),
            ("LOCAL BAKER WINS PRIZE", true, nil),          // an in-story headline
            ("More story.", false, nil),
            ("II THE NPC", true, "II"),
            ("X FALLING WATERS", true, "X"),
        ])
        let titles = Chapters.build(doc: nil, text: text, flow: f).map(\.title)
        XCTAssertEqual(titles, ["I. First Light", "II. The NPC", "X. Falling Waters"])
    }

    func testFrontMatterAndLetterSpacingAreFlagged() {
        XCTAssertTrue(TextQuality.isFrontMatterPage("Library of Congress Cataloging-in-Publication Data\nISBN 978-0-00-000000-0"))
        XCTAssertFalse(TextQuality.isFrontMatterPage("She walked through another gate."))
        var f = FlowText()
        f.string = "P I O N E E R S"
        f.paragraphs = [.init(firstWord: 0, lastWord: 7, page: 0, range: NSRange(location: 0, length: (f.string as NSString).length), isHeading: true)]
        let q = TextQuality.check(flow: f, chapters: [Chapter(title: "Library of Congress Cataloging-in-Publication Data", firstWord: 0)])
        XCTAssertEqual(q.count(.letterSpaced), 1)
        XCTAssertEqual(q.count(.frontMatterChapter), 1)
        XCTAssertEqual(ChapterTitle.clean("THE NPC"), "The NPC")
    }
}
