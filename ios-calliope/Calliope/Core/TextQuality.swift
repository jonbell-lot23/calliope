import Foundation

/// Checks a book's reflowed text for the ways PDF extraction goes wrong: paragraphs split mid-sentence, words
/// split at an apostrophe or hyphen, stray fragments, fake headings and chapters, repeated running heads.
/// Runs on every book (at launch and on import); a book that scores badly gets the safe behaviour (no chapter
/// rail rather than a fake one) and shows up in Text Check… on the Mac.
struct TextQuality: Codable, Equatable, Sendable {
    enum Kind: String, Codable, CaseIterable, Sendable {
        case lowercaseStart = "Paragraph starts lowercase"
        case brokenSentence = "Sentence split across paragraphs"
        case splitWord = "Word split at an apostrophe or hyphen"
        case tinyParagraph = "Paragraph under 3 characters"
        case fragmentHeading = "Heading that looks like a fragment"
        case implausibleChapters = "Implausible chapters"
        case repeatedLine = "Repeated running head or page number"
        case duplicatedText = "Sentence repeated back to back"
        case letterSpaced = "Letter-spaced word not joined"
        case frontMatterChapter = "Chapter taken from the copyright page"
    }
    struct Issue: Codable, Equatable, Sendable {
        var kind: Kind
        var count: Int
        var examples: [String]
    }
    var paragraphs = 0
    var chapters = 0
    var issues: [Issue] = []

    var total: Int { issues.reduce(0) { $0 + $1.count } }
    func count(_ k: Kind) -> Int { issues.first { $0.kind == k }?.count ?? 0 }
    /// Issues per thousand paragraphs, plus any sign of fake chapters.
    var isBad: Bool {
        count(.implausibleChapters) > 0 || Double(total) > max(5, Double(paragraphs) * 0.01)
    }

    static func check(flow: FlowText, chapters: [Chapter]) -> TextQuality {
        var q = TextQuality(paragraphs: flow.paragraphs.count, chapters: chapters.count)
        let ns = flow.string as NSString
        var found: [Kind: (Int, [String])] = [:]
        func note(_ k: Kind, _ example: String) {
            var e = found[k] ?? (0, [])
            e.0 += 1
            if e.1.count < 3 { e.1.append(String(example.prefix(90))) }
            found[k] = e
        }
        var prev: String?
        var seen: [String: Int] = [:]
        let split = try! NSRegularExpression(pattern: #"\p{L}[’'] (s|re|d|ll|ve|m|t)\b|\p{Ll}- \p{Ll}{2,}"#)
        for p in flow.paragraphs {
            let body = ns.substring(with: p.range).trimmingCharacters(in: .whitespaces)
            let starts = body.first { !"“‘\"'([".contains($0) }
            if starts?.isLowercase == true {
                note(.lowercaseStart, body)
                if let prev, !FlowText.endsSentence(prev) { note(.brokenSentence, String(prev.suffix(40)) + " ¶ " + body) }
            }
            // A part or section label on its own ("II", "4", "1B") is a heading, not a fragment.
            if body.count < 3, !body.allSatisfy({ $0.isNumber || "IVXLC".contains($0) }), !body.contains(where: \.isNumber) {
                note(.tinyParagraph, body)
            }
            for m in split.matches(in: body, range: NSRange(location: 0, length: (body as NSString).length)) {
                // "pre- and post-" style is fine; only a lowercase word right after a broken one counts.
                let s = (body as NSString).substring(with: m.range)
                if s.hasSuffix("and") || s.hasSuffix("or") || s.hasSuffix("to") { continue }
                note(.splitWord, s)
            }
            if p.isHeading, isFragmentHeading(body) { note(.fragmentHeading, body) }
            if body.split(separator: " ").count <= 6 { seen[body, default: 0] += 1 }
            prev = body
        }
        // Running heads: the same short unpunctuated line over and over (dialogue like “Why?” repeats too).
        for (line, n) in seen where n >= 4 && !line.isEmpty && line.count < 60
            && !line.contains(where: { "“”\"?!.,".contains($0) }) {
            for _ in 0..<n { note(.repeatedLine, line) }
        }
        if implausible(chapters) {
            let f = chapters.map(\.title).first(where: isFragmentHeading)
            note(.implausibleChapters, "\(chapters.count) chapters" + (f.map { ", e.g. “\($0)”" } ?? ""))
        }
        // Letter-spaced words left as single letters ("P I O N E E R S").
        let spaced = try! NSRegularExpression(pattern: #"(?<![\p{L}\d])(\p{Lu} ){4,}\p{Lu}(?![\p{L}\d])"#)
        for p in flow.paragraphs {
            let body = ns.substring(with: p.range)
            for m in spaced.matches(in: body, range: NSRange(location: 0, length: (body as NSString).length)) {
                note(.letterSpaced, (body as NSString).substring(with: m.range))
            }
        }
        for c in chapters where c.title.range(of: #"Library of Congress|Cataloging|ISBN|Copyright|Description:"#, options: [.regularExpression, .caseInsensitive]) != nil {
            note(.frontMatterChapter, c.title)
        }
        // The same sentence twice in a row (a line the PDF repeats across a page break, a doubled text layer).
        var lastSentence = ""
        flow.string.enumerateSubstrings(in: flow.string.startIndex..., options: .bySentences) { sub, _, _, _ in
            guard let x = sub?.trimmingCharacters(in: .whitespacesAndNewlines), x.count >= 25 else { return }
            if x == lastSentence { note(.duplicatedText, x) }
            lastSentence = x
        }
        q.issues = Kind.allCases.compactMap { k in found[k].map { Issue(kind: k, count: $0.0, examples: $0.1) } }
        return q
    }

    /// A copyright, cataloguing or ISBN page: never a source of chapters.
    static func isFrontMatterPage(_ s: String) -> Bool {
        s.range(of: #"Library of Congress|Cataloging-in-Publication|ISBN|All rights reserved|Copyright ©|©\s*\d{4}"#,
                options: [.regularExpression, .caseInsensitive]) != nil
    }

    /// Fake chapters: fragments, the same title three times, or far too many (unless the book numbers them).
    static func implausible(_ chapters: [Chapter]) -> Bool {
        let titles = chapters.map(\.title)
        let fragments = titles.filter(isFragmentHeading)
        let repeats = Dictionary(grouping: titles, by: { $0.lowercased() }).values.contains { $0.count >= 3 }
        let numbered = titles.filter { $0.range(of: #"^\d{1,3}\. "#, options: .regularExpression) != nil }.count
        return (chapters.count > 80 && numbered < chapters.count) || fragments.count > 1 || repeats
    }

    /// A heading or chapter title that is really a piece of a sentence.
    static func isFragmentHeading(_ title: String) -> Bool {
        let t = title.trimmingCharacters(in: .whitespaces)
        if t.split(separator: " ").count > 12 { return true }
        if t.range(of: #"[’'](s|re|d|ll|ve|m|t)?$"#, options: .regularExpression) != nil { return true }
        // Dialogue: a quote closing on a comma, question or exclamation (“Yes,” Tom said).
        if t.range(of: #"[,?!][”"]"#, options: .regularExpression) != nil { return true }
        // A sentence break inside: a word of two or more lowercase letters then . ! ? and a space ("said. OTTO"),
        // not an abbreviation ("vs. ", "Dr. ") or initials ("H. G. Wells").
        if let r = t.range(of: #"\b(?!(?:vs|mr|mrs|ms|dr|st|no|etc|jr|sr)[.])\p{Ll}{2,}[.!?]\s|[!?]\s"#,
                           options: .regularExpression), r.lowerBound > t.startIndex { return true }
        if let first = t.first, first.isLowercase { return true }
        return false
    }

    var summary: String {
        issues.isEmpty ? "No problems found." : issues.map { "\($0.kind.rawValue): \($0.count)" }.joined(separator: ", ")
    }
}
