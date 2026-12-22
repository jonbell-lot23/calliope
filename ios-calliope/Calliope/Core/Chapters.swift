import Foundation
import PDFKit

/// A book's chapters as word positions: from the PDF's outline when it has one, else from headings in the flow.
struct Chapter: Identifiable, Equatable, Sendable {
    var title: String
    var firstWord: Int
    var id: Int { firstWord }
}

enum Chapters {
    static func build(doc: PDFDocument?, text: BookText?, flow: FlowText?) -> [Chapter] {
        guard let text, !text.isEmpty else { return [] }
        if let doc, let root = doc.outlineRoot {
            var items = outlineItems(root)
            // A single wrapper entry ("Contents", the book's title) holding the real chapters.
            if items.count == 1, let only = root.child(at: 0), only.numberOfChildren > 1 { items = outlineItems(only) }
            // Parts hold their chapters one level down.
            items = items.flatMap { [$0] + outlineItems($0) }
            var out: [Chapter] = []
            for it in items where !frontMatter(it.label ?? "") {
                guard let page = it.destination?.page, let title = it.label?.trimmingCharacters(in: .whitespacesAndNewlines), !title.isEmpty else { continue }
                let p = doc.index(for: page)
                guard text.pageStarts.indices.contains(p) else { continue }
                out.append(Chapter(title: title, firstWord: min(text.pageStarts[p], max(0, text.words.count - 1))))
            }
            let cleaned = dedupe(out)
            if cleaned.count >= 2 { return cleaned }
        }
        guard let flow else { return [] }
        // The book's own part openings ("IX" over a letter-spaced "PIONEERS"): those are its sections, and
        // anything else that looks like a heading (in-story headlines, copyright lines) is not.
        let parts = flow.paragraphs.compactMap { p -> Chapter? in
            guard let label = p.partLabel else { return nil }
            var body = (flow.string as NSString).substring(with: p.range).trimmingCharacters(in: .whitespaces)
            if body.hasPrefix(label) { body = String(body.dropFirst(label.count)).trimmingCharacters(in: .whitespaces.union(.punctuationCharacters)) }
            return Chapter(title: body.isEmpty ? label : "\(label). \(ChapterTitle.clean(body))", firstWord: p.firstWord)
        }
        // A contents page can look like a part opening too: each part counts once, at its last appearance.
        let lastOfEach = Dictionary(parts.map { ($0.title, $0) }, uniquingKeysWith: { a, b in a.firstWord > b.firstWord ? a : b })
        let distinct = parts.filter { lastOfEach[$0.title]?.firstWord == $0.firstWord }
        if distinct.count >= 2 { return distinct }
        // The book's own numbered chapter openings, however many.
        let opened = flow.paragraphs.compactMap { p -> Chapter? in
            guard let n = p.chapterNumber else { return nil }
            let title = ChapterTitle.clean((flow.string as NSString).substring(with: p.range))
            return Chapter(title: "\(n). \(title)", firstWord: p.firstWord)
        }
        if opened.count >= 2 { return opened }
        // Never from the copyright, cataloguing or ISBN pages.
        let heads = flow.paragraphs.filter { $0.isHeading && !TextQuality.isFrontMatterPage(text.pageStrings.indices.contains($0.page) ? text.pageStrings[$0.page] : "") }.map { p in
            Chapter(title: (flow.string as NSString).substring(with: p.range).trimmingCharacters(in: .whitespacesAndNewlines),
                    firstWord: p.firstWord)
        }.filter { $0.title.count >= 3 && $0.title.contains { $0.isLetter } && !TextQuality.isFragmentHeading($0.title) }
        let cleaned = dedupe(heads)
        // When the book numbers its chapters ("CHAPTER 8"), those are the chapters; the other headings are
        // sections within them.
        let numbered = cleaned.filter { number(in: $0.title) != nil && $0.title.range(of: #"\bchapter\b"#, options: [.regularExpression, .caseInsensitive]) != nil }
        if numbered.count >= 2 { return numbered }
        // The same title three times over is a running head, not a chapter: no rail beats a fake one.
        if Dictionary(grouping: heads, by: { $0.title.lowercased() }).values.contains(where: { $0.count >= 3 }) { return [] }
        // Fragments that slipped through mean the guess is wrong: no rail rather than a fake one.
        if cleaned.count <= 80 { return TextQuality.implausible(cleaned) ? [] : cleaned }
        // Dozens of "headings" means the guess is picking up running heads and captions: keep only the
        // ones that name themselves as chapters or parts, or none.
        let named = cleaned.filter {
            $0.title.range(of: #"^(chapter|part|book|prologue|epilogue|introduction|conclusion)\b|^\d{1,2}[\s.:]"#,
                           options: [.regularExpression, .caseInsensitive]) != nil
        }
        return (2...80).contains(named.count) ? named : []
    }

    private static func frontMatter(_ label: String) -> Bool {
        let l = label.lowercased().trimmingCharacters(in: .whitespaces)
        return ["cover", "cover page", "title page", "copyright", "copyright page", "praise", "dedication",
                "dedication page", "contents", "table of contents", "also by", "epigraph"].contains(l)
    }

    private static func outlineItems(_ o: PDFOutline) -> [PDFOutline] {
        (0..<o.numberOfChildren).compactMap { o.child(at: $0) }
    }

    /// In order, one per starting word, and no two neighbours with the same title.
    private static func dedupe(_ cs: [Chapter]) -> [Chapter] {
        var out: [Chapter] = []
        for c in cs.sorted(by: { $0.firstWord < $1.firstWord }) {
            if let last = out.last, last.firstWord == c.firstWord || last.title == c.title { continue }
            out.append(c)
        }
        return out
    }

    /// The number a chapter calls itself ("CHAPTER 8", "Chapter Eight", "8. Home"), if it does.
    static func number(in title: String) -> Int? {
        let t = title.lowercased().trimmingCharacters(in: .whitespaces)
        let words = ["one", "two", "three", "four", "five", "six", "seven", "eight", "nine", "ten", "eleven", "twelve",
                     "thirteen", "fourteen", "fifteen", "sixteen", "seventeen", "eighteen", "nineteen", "twenty"]
        var rest = Substring(t)
        if let r = t.range(of: #"\bchapter\s+"#, options: .regularExpression) { rest = t[r.upperBound...] }
        else if !(rest.first?.isNumber ?? false) { return nil }
        let token = rest.prefix { $0.isLetter || $0.isNumber }
        if let n = Int(token) { return n }
        if let i = words.firstIndex(of: String(token)) { return i + 1 }
        return nil
    }

    /// "Chapter 8 of 12": the book's own numbering when its chapters name themselves, else their order.
    static func position(_ index: Int, in chapters: [Chapter]) -> (number: Int, of: Int) {
        let nums = chapters.map { number(in: $0.title) }
        if let n = nums[index], let most = nums.compactMap({ $0 }).max(), most >= n { return (n, most) }
        return (index + 1, chapters.count)
    }

    /// The chapter holding a word, and how far through it (0–1) the word is.
    static func locate(_ word: Int, in chapters: [Chapter], wordCount: Int) -> (index: Int, progress: Double)? {
        guard let i = chapters.lastIndex(where: { $0.firstWord <= word }) else { return nil }
        let start = chapters[i].firstWord
        let end = i + 1 < chapters.count ? chapters[i + 1].firstWord : wordCount
        let p = end > start ? Double(word - start) / Double(end - start) : 0
        return (i, min(1, max(0, p)))
    }
}

/// Tidies a chapter title for display.
enum ChapterTitle {
    /// "CHAPTER 8" → "Chapter 8"; trims leader dots, trailing page numbers and doubled spaces.
    static func clean(_ raw: String) -> String {
        var s = raw.replacingOccurrences(of: #"\s+"#, with: " ", options: .regularExpression)
            .replacingOccurrences(of: #"[\s.·…]{2,}\d*\s*$"#, with: "", options: .regularExpression)
            .trimmingCharacters(in: .whitespacesAndNewlines.union(CharacterSet(charactersIn: ".:;,")))
        let letters = s.filter(\.isLetter)
        if letters.count > 3, letters == letters.uppercased() {
            let small: Set<String> = ["a", "an", "and", "as", "at", "but", "by", "for", "in", "of", "on", "or", "the", "to", "with"]
            s = s.lowercased().split(separator: " ").enumerated().map { i, w in
                let word = String(w)
                if i > 0 && small.contains(word) { return word }
                // An acronym (no vowels: NPC, TV) stays in capitals.
                if word.count <= 4, !word.contains(where: { "aeiouy".contains($0) }), word.allSatisfy(\.isLetter) { return word.uppercased() }
                return word.prefix(1).uppercased() + word.dropFirst()
            }.joined(separator: " ")
        }
        return s.isEmpty ? raw : s
    }
}

/// The book as short lines for a lyrics-style view: sentence by sentence, long sentences broken at a comma
/// or, failing that, every `maxWords` words.
enum Lyrics {
    static let maxWords = 26

    static func lineStarts(words: [String]) -> [Int] {
        guard !words.isEmpty else { return [] }
        var starts = [0]
        var since = 0, lastComma: Int?
        for (i, w) in words.enumerated() {
            since += 1
            let end = w.trimmingCharacters(in: CharacterSet(charactersIn: "”’\"')]"))
            let next = i + 1
            guard next < words.count else { break }
            if let c = end.last, ".!?…".contains(c), since >= 3 {
                starts.append(next); since = 0; lastComma = nil
            } else if since >= maxWords {
                let cut = lastComma.map { $0 + 1 } ?? next
                starts.append(cut); since = next - cut; lastComma = nil
            } else if end.hasSuffix(","), since >= 8 {
                lastComma = i
            }
        }
        return starts
    }

    /// The line holding word w.
    static func line(of w: Int, in starts: [Int]) -> Int {
        guard !starts.isEmpty else { return 0 }
        var lo = 0, hi = starts.count - 1
        while lo < hi {
            let mid = (lo + hi + 1) / 2
            if starts[mid] <= w { lo = mid } else { hi = mid - 1 }
        }
        return lo
    }
}
