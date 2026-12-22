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
        /// A chapter opening the book numbers itself ("2." over "COPPER LANTERN"): its number.
        var chapterNumber: Int? = nil
        /// A part opening the book marks itself ("IX" over "P I O N E E R S"): its numeral.
        var partLabel: String? = nil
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
        // Never a cut-off possessive or contraction ("He was watching one of Tom’s"), dialogue, or a sentence
        // break inside ("Jess said. OTTO").
        if TextQuality.isFragmentHeading(t) { return false }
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
    /// How many of a page's first lines repeat, in order, the last lines of the page before (at most three,
    /// and only lines long enough to be sure: a short "Yes." can legitimately start a page).
    static func repeatedLead(previousTail: [String], lines: [String]) -> Int {
        for k in stride(from: min(3, lines.count, previousTail.count), through: 1, by: -1) {
            let lead = Array(lines.prefix(k)), tail = Array(previousTail.suffix(k))
            if lead == tail, lead.joined().count >= 20 { return k }
        }
        return 0
    }

    /// The rest of a contraction split after its apostrophe: "would’" then "ve".
    static func isSplitContraction(previous: String, _ t: String) -> Bool {
        guard let last = previous.last, "’'".contains(last), previous.dropLast().last?.isLetter == true else { return false }
        return t.range(of: #"^(s|re|d|ll|ve|m|t)\b"#, options: .regularExpression) != nil
    }

    /// Whether a line ending in this word ends a sentence: . ! ? : (or one inside a closing quote). A comma
    /// inside a quote (“Hey,” she said) or an apostrophe after a letter (would’, Mara’) doesn't.
    static func endsSentence(_ word: String, colon: Bool = true) -> Bool {
        var w = Substring(word)
        while let c = w.last, "\"”’')]".contains(c) {
            if "’'".contains(c), w.dropLast().last?.isLetter == true { return false }
            w = w.dropLast()
        }
        guard let c = w.last else { return false }
        return ".!?…".contains(c) || (colon && c == ":")
    }

    /// A line starting with a lowercase letter carries on the sentence before it.
    static func continuesSentence(_ word: String) -> Bool {
        word.first(where: { !"“‘\"'([".contains($0) })?.isLowercase == true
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
        var forceHeading = false
        var dropCap = false
        var titleNumber: Int?
        var partNumeral: String?
        /// The page before was a part opening: the next page starts afresh.
        var afterPart = false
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
            let heading = forceHeading || Self.isHeading(body, words: wordsIn, previous: prevBody, previousIsHeading: out.paragraphs.last?.isHeading ?? false)
            let number = forceHeading ? titleNumber : nil
            let part = forceHeading ? partNumeral : nil
            forceHeading = false; titleNumber = nil; partNumeral = nil
            s += body
            out.paragraphs.append(.init(firstWord: paraFirst, lastWord: lastWord, page: paraPage,
                                        range: NSRange(location: utf16Count, length: len), isHeading: heading,
                                        chapterNumber: number, partLabel: part))
            utf16Count += len
            paraFirst = -1; pieces = []
        }

        /// The last few lines of the page before, to spot a page that starts by repeating them.
        var previousTail: [String] = []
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
            // PDFKit reports a closing quote or the rest of a contraction ("Mara" | "’s lamp…") as a line of
            // its own on the same baseline: those are one line.
            var merged: [Line] = []
            for l in lines {
                if let m = merged.last, abs(m.top - l.top) < 2, l.minX >= m.maxX - 2 {
                    merged[merged.count - 1].end = max(m.end, l.end)
                    merged[merged.count - 1].maxX = max(m.maxX, l.maxX)
                } else {
                    merged.append(l)
                }
            }
            lines = merged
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
            // Some PDFs repeat the last line (or lines) of a page at the top of the next. Lines that repeat
            // the end of the page before exactly are dropped, so the text reads once.
            let bodyLines = (0..<lines.count).filter { !dropped.contains($0) && (wordsByLine[$0]?.isEmpty == false) }
            func lineText(_ k: Int) -> String { (wordsByLine[k] ?? []).map { text.text(of: $0) }.joined(separator: " ") }
            let repeated = Self.repeatedLead(previousTail: previousTail, lines: bodyLines.prefix(3).map(lineText))
            for k in bodyLines.prefix(repeated) { dropped.insert(k) }
            previousTail = bodyLines.suffix(3).map(lineText)

            // A chapter opening: a lone centred number ("2.") at the top, then a short title in capitals. The
            // number is dropped with the running header; the title becomes a heading of its own.
            // Letter-spaced lines ("P I O N E E R S"): every letter is its own word. They're joined, with a
            // space kept only where the gap is a word gap, so they read as words.
            var spacedStarts: [Int: Set<Int>] = [:]
            for (k, ws) in wordsByLine where k >= 0 && ws.count >= 4 && !dropped.contains(k) {
                let ordered = ws.sorted()
                guard ordered.allSatisfy({ let t = text.text(of: $0); return t.count == 1 && t.first!.isLetter }) else { continue }
                let xs = ordered.map { w -> (CGFloat, CGFloat) in
                    let b = page.selection(for: text.words[w].range)?.bounds(for: page) ?? .zero
                    return (b.minX, b.maxX)
                }
                let gaps = zip(xs, xs.dropFirst()).map { $1.0 - $0.1 }
                let median = gaps.sorted()[gaps.count / 2]
                var starts: Set<Int> = [ordered[0]]
                for (i, g) in gaps.enumerated() where g > median * 1.8 + 0.5 { starts.insert(ordered[i + 1]) }
                spacedStarts[k] = starts
            }
            // A part opening: a page with only a Roman numeral and a title in capitals (often letter-spaced).
            let bodyLineSet = (0..<lines.count).filter { !dropped.contains($0) && (wordsByLine[$0]?.isEmpty == false) }
            func capitalTitle(_ k: Int) -> Bool {
                let t = lineText(k)
                return spacedStarts[k] != nil || (t.count >= 3 && t.split(separator: " ").count <= 8
                    && t.contains(where: \.isLetter) && !t.contains(where: \.isLowercase))
            }
            var partNumber: String? = nil
            if bodyLineSet.count <= 3, bodyLineSet.contains(where: { capitalTitle($0) && lineText($0).range(of: #"^[IVXLC]{1,6}\.?$"#, options: .regularExpression) == nil }),
               let k = bodyLineSet.first(where: { lineText($0).range(of: #"^[IVXLC]{1,6}\.?$"#, options: .regularExpression) != nil }) {
                partNumber = lineText(k).replacingOccurrences(of: ".", with: "")
            }
            var titleLine: Int? = nil
            var pageNumber: Int? = nil
            let firstLine = (wordsByLine[0] ?? []).map { text.text(of: $0) }.joined()
            if dropped.contains(0), lines.count > 1,
               firstLine.range(of: #"^\d{1,3}\.?$"#, options: .regularExpression) != nil,
               lines[0].minX > left + (right - left) * 0.2,
               let next = wordsByLine[1]?.map({ text.text(of: $0) }), !next.isEmpty, next.count <= 8,
               next.allSatisfy({ w in w.contains(where: \.isLetter) && !w.contains(where: \.isLowercase) }) {
                titleLine = 1
                pageNumber = Int(firstLine.filter(\.isNumber))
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
                var opensTitle = false
                if let partNumber {
                    // The whole part page is one heading; the page after starts afresh.
                    if paraFirst < 0 || !(forceHeading && partNumeral == partNumber) {
                        newPara = true; opensTitle = true
                    }
                    if let li { prevLine = li }
                } else if afterPart {
                    newPara = true
                    afterPart = false
                    if let li { prevLine = li }
                } else if dropCap {
                    // The rest of a drop-capital word ("E" + "very"): same paragraph, no space.
                } else if let li, li != prevLine, !closingOnly, let t = titleLine, li == t || prevLine == t {
                    // The chapter title, and the text after it, each start afresh.
                    newPara = true
                    opensTitle = li == t
                    prevLine = li
                } else if let li, li != prevLine, !closingOnly {
                    let L = lines[li]
                    let indent = box.width * 0.015
                    let indented = L.minX > left + indent
                    if let pl = prevLine {
                        let P = lines[pl]
                        let gap = P.top - L.top
                        // A closing quote PDFKit split off belongs to the word before it.
                        var prevWord = lastWord >= 0 ? text.text(of: lastWord) : ""
                        if lastWord > 0, Self.isClosingOnly(prevWord) { prevWord = text.text(of: lastWord - 1) + prevWord }
                        let endsSentence = Self.endsSentence(prevWord)
                        let b = Self.lineBreak(prevMinX: P.minX, prevMaxX: P.maxX, minX: L.minX, left: left, right: right,
                                               indent: indent, width: box.width, gap: gap, lineGap: lineGap,
                                               prevEndsSentence: endsSentence, blockRun: blockRun)
                        // A lowercase start carries on what came before (a dialogue tag after “…?”, a URL in a
                        // note, the tail of a split contraction): it never starts a paragraph.
                        let carries = Self.continuesSentence(raw) || Self.isSplitContraction(previous: prevWord, raw)
                        if b.newParagraph && !carries { newPara = true }
                        blockRun = b.blockRun
                    } else if paraFirst >= 0 {
                        // First line on a new page: continue the paragraph unless it clearly starts a new one.
                        var prevWord = lastWord >= 0 ? text.text(of: lastWord) : ""
                        if lastWord > 0, Self.isClosingOnly(prevWord) { prevWord = text.text(of: lastWord - 1) + prevWord }
                        let endsSentence = Self.endsSentence(prevWord, colon: false)
                        if indented && endsSentence && !Self.continuesSentence(raw) { newPara = true }
                    }
                    prevLine = li
                }
                if dropCap, let li { prevLine = li }
                if newPara {
                    closeParagraph(); paraFirst = w; paraPage = p; forceHeading = opensTitle
                    if opensTitle { titleNumber = partNumber == nil ? pageNumber : nil; partNumeral = partNumber }
                }
                if partNumber != nil { afterPart = true }
                var t = raw.replacingOccurrences(of: "\u{00AD}", with: "")
                // The word so far, however PDFKit split it ("they" + "’").
                let tail = pieces.suffix(3).joined().split(separator: " ").last.map(String.init) ?? ""
                // Join a word hyphenated across a line (or page) break; "pre- and post-" stays as it is.
                if let last = pieces.last, last.hasSuffix("-"), last.count > 2, t.first?.isLowercase == true,
                   !["and", "or", "to", "nor"].contains(t) {
                    pieces[pieces.count - 1] = String(last.dropLast())
                    paraLen -= 1
                } else if let li, let starts = spacedStarts[li], !starts.contains(w), !pieces.isEmpty {
                    // A letter of a letter-spaced word: no space before it.
                } else if !pieces.isEmpty, !closingOnly, !glueNext, !dropCap,
                          !Self.isSplitContraction(previous: tail, raw) {
                    t = " " + t
                }
                // A drop capital: one capital letter (not A or I) alone on its line, then the rest of the word.
                dropCap = partNumber == nil && raw.count == 1 && raw.first!.isUppercase && raw != "A" && raw != "I"
                    && li.map { (wordsByLine[$0]?.count ?? 0) == 1 } == true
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
