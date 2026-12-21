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
        let heads = flow.paragraphs.filter(\.isHeading).map { p in
            Chapter(title: (flow.string as NSString).substring(with: p.range).trimmingCharacters(in: .whitespacesAndNewlines),
                    firstWord: p.firstWord)
        }.filter { $0.title.count >= 3 && $0.title.contains { $0.isLetter } }
        let cleaned = dedupe(heads)
        if cleaned.count <= 80 { return cleaned }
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

    /// The chapter holding a word, and how far through it (0–1) the word is.
    static func locate(_ word: Int, in chapters: [Chapter], wordCount: Int) -> (index: Int, progress: Double)? {
        guard let i = chapters.lastIndex(where: { $0.firstWord <= word }) else { return nil }
        let start = chapters[i].firstWord
        let end = i + 1 < chapters.count ? chapters[i + 1].firstWord : wordCount
        let p = end > start ? Double(word - start) / Double(end - start) : 0
        return (i, min(1, max(0, p)))
    }
}
