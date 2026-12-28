import Foundation
import PDFKit

/// Words extracted page by page from the PDF, each mapped to its original character range,
/// so highlights come from real PDF selections rather than reflowed coordinates.
struct BookText: Sendable {
    struct Word: Sendable, Equatable {
        var page: Int
        var range: NSRange
    }
    static let tokenizerVersion = 1

    var words: [Word] = []
    var norms: [String] = []
    /// First word index on each page (pages with no text repeat the next start).
    var pageStarts: [Int] = []
    var pageStrings: [String] = []

    var isEmpty: Bool { words.isEmpty }

    /// Splits a page string on whitespace and records UTF-16 ranges, the same tokens the web makes with /\S+/g.
    static func tokenize(_ s: String, page: Int, into text: inout BookText) {
        let ns = s as NSString
        let n = ns.length
        var i = 0
        while i < n {
            while i < n, isSpace(ns.character(at: i)) { i += 1 }
            let start = i
            while i < n, !isSpace(ns.character(at: i)) { i += 1 }
            if i > start {
                let r = NSRange(location: start, length: i - start)
                text.words.append(.init(page: page, range: r))
                text.norms.append(TextNorm.norm(ns.substring(with: r)))
            }
        }
    }

    private static func isSpace(_ c: unichar) -> Bool {
        c == 0x20 || c == 0x09 || c == 0x0A || c == 0x0D || c == 0x0C || c == 0xA0 || c == 0x2028 || c == 0x2029 || c == 0x200B
    }

    static func extract(from doc: PDFDocument, isCancelled: () -> Bool = { false }) -> BookText? {
        var t = BookText()
        for p in 0..<doc.pageCount {
            if isCancelled() { return nil }
            t.pageStarts.append(t.words.count)
            let s = doc.page(at: p)?.string ?? ""
            t.pageStrings.append(s)
            tokenize(s, page: p, into: &t)
        }
        return t
    }

    func text(of i: Int) -> String {
        guard words.indices.contains(i), pageStrings.indices.contains(words[i].page) else { return "" }
        return (pageStrings[words[i].page] as NSString).substring(with: words[i].range)
    }

    /// Word index containing (or just after) a character index on a page.
    func word(page: Int, character c: Int) -> Int? {
        guard pageStarts.indices.contains(page) else { return nil }
        let a = pageStarts[page]
        let b = page + 1 < pageStarts.count ? pageStarts[page + 1] : words.count
        guard a < b else { return nil }
        let k = lowerBound(b - a) { NSMaxRange(words[a + $0].range) <= c }
        return a + min(k, b - a - 1)
    }

    func anchor(for i: Int) -> TextAnchor {
        guard words.indices.contains(i) else { return .start }
        let quote = (max(0, i - 2)...min(words.count - 1, i + 3)).map { text(of: $0) }.joined(separator: " ")
        return TextAnchor(word: i, page: words[i].page, quote: quote)
    }

    /// Applies a saved anchor. When the text has changed under it (a better extraction moves word numbers),
    /// the same words are looked for nearby, then anywhere; only then its page's start.
    func resolve(_ a: TextAnchor) -> Int { resolveWithSource(a).word }

    /// The first word of the sentence word `i` is in (looking back at most 60 words).
    func sentenceStart(atOrBefore i: Int) -> Int {
        guard !words.isEmpty else { return 0 }
        let i = min(max(0, i), words.count - 1)
        var j = i
        while j > 0, i - j < 60 {
            let prev = text(of: j - 1).trimmingCharacters(in: CharacterSet(charactersIn: "\"'’”)]»"))
            if let c = prev.last, ".!?…".contains(c) { return j }
            j -= 1
        }
        return j == 0 ? 0 : i
    }

    enum ResolveSource: String, Sendable { case exact, quoteNearby, quoteAnywhere, page, start }

    func resolveWithSource(_ a: TextAnchor) -> (word: Int, source: ResolveSource) {
        guard !words.isEmpty else { return (0, .start) }
        if words.indices.contains(a.word), a.quote.isEmpty || anchor(for: a.word).quote == a.quote { return (a.word, .exact) }
        if let w = find(a, within: 4000) { return (w, .quoteNearby) }
        if let w = find(a, within: words.count) { return (w, .quoteAnywhere) }
        if pageStarts.indices.contains(a.page) { return (min(words.count - 1, pageStarts[a.page]), .page) }
        return (0, .start)
    }

    /// The word whose surrounding quote matches the anchor's, nearest its old number, within `range` words.
    private func find(_ a: TextAnchor, within range: Int) -> Int? {
        let tokens = a.quote.split(separator: " ").map(String.init)
        guard tokens.count >= 3 else { return nil }
        let c = min(2, a.word)                       // where the anchored word sits in its quote
        guard tokens.indices.contains(c) else { return nil }
        let centre = min(max(0, a.word), words.count - 1)
        for d in 0...range {
            for i in d == 0 ? [centre] : [centre - d, centre + d] where words.indices.contains(i) {
                if text(of: i) == tokens[c], anchor(for: i).quote == a.quote { return i }
            }
            if centre - d < 0 && centre + d >= words.count { break }
        }
        return nil
    }

    /// Sentence-ish passage around a word, for previews and the Listen view.
    func passage(around i: Int, before: Int = 18, after: Int = 30) -> String {
        guard !words.isEmpty else { return "" }
        let a = max(0, i - before), b = min(words.count - 1, i + after)
        // From the page text itself, so letter-spaced headings ("U N F A I R  G A M E S") can be joined.
        var parts: [String] = []
        var k = a
        while k <= b {
            let p = words[k].page
            var e = k
            while e + 1 <= b, words[e + 1].page == p { e += 1 }
            let start = words[k].range.location, end = NSMaxRange(words[e].range)
            parts.append((pageStrings[p] as NSString).substring(with: NSRange(location: start, length: end - start)))
            k = e + 1
        }
        return Self.joinLetterSpaced(parts.joined(separator: " "))
    }

    /// "U N F A I R  G A M E S" → "UNFAIR GAMES": runs of three or more single capitals joined, the wider
    /// gaps kept as word breaks; then every run of white space made one space.
    static func joinLetterSpaced(_ s: String) -> String {
        let spaced = try! NSRegularExpression(pattern: #"(?<![\p{L}])(?:\p{Lu}[ \u00A0]){2,}\p{Lu}(?![\p{L}])"#)
        let ns = s as NSString
        var out = ""
        var last = 0
        for m in spaced.matches(in: s, range: NSRange(location: 0, length: ns.length)) {
            out += ns.substring(with: NSRange(location: last, length: m.range.location - last))
            out += ns.substring(with: m.range).replacingOccurrences(of: " ", with: "").replacingOccurrences(of: "\u{00A0}", with: "")
            last = NSMaxRange(m.range)
        }
        out += ns.substring(from: last)
        return out.components(separatedBy: .whitespacesAndNewlines).filter { !$0.isEmpty }.joined(separator: " ")
    }

    struct Hit: Identifiable, Sendable { var id: Int { word }; var word: Int; var page: Int; var snippet: String }

    /// Plain text search across pages: case and diacritic insensitive.
    func search(_ q: String, limit: Int = 200) -> [Hit] {
        let q = q.trimmingCharacters(in: .whitespaces)
        guard q.count >= 2 else { return [] }
        var hits: [Hit] = []
        for (p, s) in pageStrings.enumerated() {
            let ns = s as NSString
            var r = NSRange(location: 0, length: ns.length)
            while hits.count < limit {
                let f = ns.range(of: q, options: [.caseInsensitive, .diacriticInsensitive], range: r)
                if f.location == NSNotFound { break }
                if let w = word(page: p, character: f.location) {
                    let lo = max(0, f.location - 50), hi = min(ns.length, NSMaxRange(f) + 70)
                    let snip = ns.substring(with: NSRange(location: lo, length: hi - lo))
                        .components(separatedBy: .whitespacesAndNewlines).filter { !$0.isEmpty }.joined(separator: " ")
                    hits.append(Hit(word: w, page: p, snippet: (lo > 0 ? "…" : "") + Self.joinLetterSpaced(snip) + (hi < ns.length ? "…" : "")))
                }
                r = NSRange(location: NSMaxRange(f), length: ns.length - NSMaxRange(f))
            }
            if hits.count >= limit { break }
        }
        return hits
    }
}
