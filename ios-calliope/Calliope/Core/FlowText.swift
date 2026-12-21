import Foundation
import PDFKit

/// The book as flowing paragraphs for a phone screen, rebuilt from the PDF's line layout:
/// paragraphs from indents, gaps and short last lines; running headers and page numbers dropped;
/// words hyphenated across lines joined. Every paragraph keeps its native word range, so
/// alignment, previews and saved places stay in the same word-index space as the PDF.
struct FlowText: @unchecked Sendable {
    struct Paragraph: Sendable {
        var firstWord: Int
        var lastWord: Int
        var page: Int
        var range: NSRange      // in `string`
        var isHeading: Bool
    }
    var string: String = ""
    var paragraphs: [Paragraph] = []
    /// Where each native word starts in `string` (UTF-16), or -1 for words left out (headers, page numbers).
    var wordStarts: [Int] = []

    /// The range of a word in `string`, for highlighting it.
    func range(ofWord w: Int) -> NSRange? {
        guard wordStarts.indices.contains(w), wordStarts[w] >= 0 else { return nil }
        var end = (string as NSString).length
        var k = w + 1
        while k < wordStarts.count { if wordStarts[k] >= 0 { end = wordStarts[k]; break }; k += 1 }
        let ns = string as NSString
        var len = max(0, end - wordStarts[w])
        // Stop at the space or line break before the next word.
        while len > 0, let c = Unicode.Scalar(ns.character(at: wordStarts[w] + len - 1)), CharacterSet.whitespacesAndNewlines.contains(c) { len -= 1 }
        return NSRange(location: wordStarts[w], length: len)
    }

    var isEmpty: Bool { paragraphs.isEmpty }

    func paragraph(forWord w: Int) -> Int? {
        guard !paragraphs.isEmpty else { return nil }
        let k = lowerBound(paragraphs.count) { paragraphs[$0].lastWord < w }
        return min(k, paragraphs.count - 1)
    }

    func paragraph(forCharacter c: Int) -> Int? {
        guard !paragraphs.isEmpty else { return nil }
        let k = lowerBound(paragraphs.count) { NSMaxRange(paragraphs[$0].range) <= c }
        return min(k, paragraphs.count - 1)
    }

    private struct Line { var start: Int; var end: Int; var minX: CGFloat; var maxX: CGFloat; var top: CGFloat }

    /// Whether a new line starts a paragraph, and the block-quote run after it. A first-line indent starts one;
    /// a run of lines sharing the same indented left edge is a block quote and stays one paragraph; stepping
    /// back out of a block starts one. A big gap, or a short line ending a sentence, starts one too, except
    /// inside a block quote, whose lines are short because the block is indented on the right as well.
    static func lineBreak(prevMinX: CGFloat, prevMaxX: CGFloat, minX: CGFloat, left: CGFloat, right: CGFloat,
                          indent: CGFloat, width: CGFloat, gap: CGFloat, lineGap: CGFloat,
                          prevEndsSentence: Bool, blockRun: Int) -> (newParagraph: Bool, blockRun: Int) {
        let indented = minX > left + indent
        let prevIndented = prevMinX > left + indent
        let sameEdge = abs(minX - prevMinX) < indent
        var run = 0
        var newPara = gap > lineGap * 1.55
        if indented && prevIndented && sameEdge {
            run = blockRun + 1                       // continuing a block quote
        } else if indented {
            newPara = true                           // a first-line indent, or a block starting
        } else if blockRun >= 1 && prevIndented {
            newPara = true                           // back out of a block quote
        }
        let inBlock = run > 0
        let shortPrev = prevMaxX < right - width * 0.12
        if !inBlock && !indented && !prevIndented && shortPrev && prevEndsSentence { newPara = true }
        if !inBlock && prevIndented && !indented && blockRun == 0 && shortPrev && prevEndsSentence { newPara = true }
        return (newPara, run)
    }

    /// A heading is short, starts with a capital or a number, doesn't end like a sentence or a broken-off
    /// phrase (an em dash, a comma), and doesn't continue a sentence the paragraph before left open.
    static func isHeading(_ body: String, words: Int, previous: String?, previousIsHeading: Bool = false) -> Bool {
        let t = body.trimmingCharacters(in: .whitespaces)
        guard words <= 8, let first = t.first, first.isUppercase || first.isNumber else { return false }
        if let last = t.last, ".!?:;,\"”’)—–-…".contains(last) { return false }
        if !previousIsHeading, let p = previous?.trimmingCharacters(in: .whitespaces), let end = p.last,
           !".!?\"”’:)".contains(end) { return false }
        return true
    }

    /// Punctuation that belongs to the word before it: a closing quote or bracket, or a stray comma.
    static func isClosingOnly(_ t: String) -> Bool {
        !t.isEmpty && t.allSatisfy { "’”\"')]},.;:!?…—–".contains($0) }
    }
    /// The tail of a contraction split off by the PDF ("’s", "’re", "’d"): it belongs to the word before it.
    static func isContractionTail(_ t: String) -> Bool {
        t.range(of: #"^[’'](s|re|d|ll|ve|m|t)\b"#, options: [.regularExpression, .caseInsensitive]) != nil
    }
    /// An opening quote or bracket on its own, which belongs to the word after it.
    static func isOpeningOnly(_ t: String) -> Bool {
        !t.isEmpty && t.allSatisfy { "“‘([{".contains($0) }
    }

    static func build(text: BookText, doc: PDFDocument, isCancelled: () -> Bool = { false }) -> FlowText? {
        var out = FlowText()
        out.wordStarts = [Int](repeating: -1, count: text.words.count)
        var s = ""
        var paraFirst = -1, paraPage = 0, lastWord = -1
        var pieces: [String] = []
        var utf16Count = 0
        /// Words in the open paragraph and their UTF-16 offsets within it.
        var pending: [(word: Int, offset: Int)] = []
        var paraLen = 0

        func closeParagraph() {
            guard paraFirst >= 0, !pieces.isEmpty else { paraFirst = -1; pieces = []; pending = []; paraLen = 0; return }
            defer { pending = []; paraLen = 0 }
            let body = pieces.joined()
            // A paragraph that is only punctuation belongs to the one before it.
            if !out.paragraphs.isEmpty, body.trimmingCharacters(in: .whitespaces).allSatisfy({ !$0.isLetter && !$0.isNumber }) {
                let add = body.trimmingCharacters(in: .whitespaces)
                let lead = (body as NSString).length - (body.drop { $0 == " " } as Substring).utf16.count
                for p in pending { out.wordStarts[p.word] = utf16Count + max(0, p.offset - lead) }
                s += add
                let n = (add as NSString).length
                out.paragraphs[out.paragraphs.count - 1].range.length += n
                out.paragraphs[out.paragraphs.count - 1].lastWord = lastWord
                utf16Count += n
                paraFirst = -1; pieces = []
                return
            }
            if !s.isEmpty { s += "\n"; utf16Count += 1 }
            for p in pending { out.wordStarts[p.word] = utf16Count + p.offset }
            let len = (body as NSString).length
            let wordsIn = lastWord - paraFirst + 1
            let prevBody = out.paragraphs.last.map { (s as NSString).substring(with: $0.range) }
            let heading = Self.isHeading(body, words: wordsIn, previous: prevBody, previousIsHeading: out.paragraphs.last?.isHeading ?? false)
            s += body
            out.paragraphs.append(.init(firstWord: paraFirst, lastWord: lastWord, page: paraPage,
                                        range: NSRange(location: utf16Count, length: len), isHeading: heading))
            utf16Count += len
            paraFirst = -1; pieces = []
        }

        for p in 0..<doc.pageCount {
            if isCancelled() { return nil }
            guard let page = doc.page(at: p), text.pageStarts.indices.contains(p) else { continue }
            let a = text.pageStarts[p], b = p + 1 < text.pageStarts.count ? text.pageStarts[p + 1] : text.words.count
            guard a < b else { continue }
            let box = page.bounds(for: .mediaBox)

            // Lines in reading order with their string spans and geometry.
            var lines: [Line] = []
            for l in page.selection(for: box)?.selectionsByLine() ?? [] {
                let n = l.numberOfTextRanges(on: page)
                guard n > 0 else { continue }
                let r0 = l.range(at: 0, on: page), rN = l.range(at: n - 1, on: page)
                guard r0.location != NSNotFound else { continue }
                let bb = l.bounds(for: page)
                lines.append(.init(start: r0.location, end: NSMaxRange(rN), minX: bb.minX, maxX: bb.maxX, top: bb.maxY))
            }
            lines.sort { $0.start < $1.start }
            func lineOf(_ w: Int) -> Int? {
                guard !lines.isEmpty else { return nil }
                let c = text.words[w].range.location
                let k = lowerBound(lines.count) { lines[$0].end <= c }
                return k < lines.count && lines[k].start <= c ? k : nil
            }
            let wordsByLine = Dictionary(grouping: a..<b, by: { lineOf($0) ?? -1 })
            let body = lines.enumerated().filter { (wordsByLine[$0.offset]?.count ?? 0) >= 4 }.map(\.element)
            let left = body.map(\.minX).min() ?? box.minX
            let right = body.map(\.maxX).max() ?? box.maxX
            let gaps = zip(lines, lines.dropFirst()).map { $0.top - $1.top }.filter { $0 > 0 }.sorted()
            let lineGap = gaps.isEmpty ? 14 : gaps[gaps.count / 2]

            // Running header: a short first line near the top with a number in it. Page numbers: digit-only lines.
            var dropped = Set<Int>()
            for (k, ws) in wordsByLine where k >= 0 {
                let words = ws.map { text.text(of: $0) }
                let digitsOnly = words.allSatisfy { $0.allSatisfy { $0.isNumber || "ivxlcdm".contains($0) } } && words.count <= 2
                let isFirst = k == 0, isLast = k == lines.count - 1
                if digitsOnly && (isFirst || isLast) { dropped.insert(k) }
                if isFirst, words.count <= 10, lines[k].top > box.maxY - box.height * 0.14,
                   words.contains(where: { $0.contains(where: \.isNumber) }) || (lines.count > 1 && lines[k].top - lines[1].top > lineGap * 1.6) {
                    dropped.insert(k)
                }
            }

            var prevLine: Int? = nil
            var glueNext = false
            /// How many lines in a row have shared the same indented left edge (a block quote).
            var blockRun = 0
            for w in a..<b {
                let li = lineOf(w)
                if let li, dropped.contains(li) { continue }
                let raw = text.text(of: w)
                // Closing punctuation never starts a line or a paragraph: it stays with the word before it,
                // and its own "line" (PDFKit often reports a quote glyph separately) isn't judged as one.
                let closingOnly = (Self.isClosingOnly(raw) || Self.isContractionTail(raw)) && paraFirst >= 0
                var newPara = paraFirst < 0
                if let li, li != prevLine, !closingOnly {
                    let L = lines[li]
                    let indent = box.width * 0.015
                    let indented = L.minX > left + indent
                    if let pl = prevLine {
                        let P = lines[pl]
                        let gap = P.top - L.top
                        let endsSentence = lastWord >= 0 && text.text(of: lastWord).last.map { ".!?\"”’:".contains($0) } == true
                        let b = Self.lineBreak(prevMinX: P.minX, prevMaxX: P.maxX, minX: L.minX, left: left, right: right,
                                               indent: indent, width: box.width, gap: gap, lineGap: lineGap,
                                               prevEndsSentence: endsSentence, blockRun: blockRun)
                        if b.newParagraph { newPara = true }
                        blockRun = b.blockRun
                    } else if paraFirst >= 0 {
                        // First line on a new page: continue the paragraph unless it clearly starts a new one.
                        let endsSentence = lastWord >= 0 && text.text(of: lastWord).last.map { ".!?\"”’".contains($0) } == true
                        if indented && endsSentence { newPara = true }
                    }
                    prevLine = li
                }
                if newPara { closeParagraph(); paraFirst = w; paraPage = p }
                var t = raw.replacingOccurrences(of: "\u{00AD}", with: "")
                // Join a word hyphenated across a line break.
                if let last = pieces.last, last.hasSuffix("-"), last.count > 2, t.first?.isLowercase == true,
                   lastWord >= 0, lineOf(lastWord) != li {
                    pieces[pieces.count - 1] = String(last.dropLast())
                    paraLen -= 1
                } else if !pieces.isEmpty, !closingOnly, !glueNext {
                    t = " " + t
                }
                glueNext = Self.isOpeningOnly(raw)
                pending.append((w, paraLen + (t.hasPrefix(" ") ? 1 : 0)))
                pieces.append(t)
                paraLen += (t as NSString).length
                lastWord = w
            }
        }
        closeParagraph()
        out.string = s
        return out
    }
}
