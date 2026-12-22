import Foundation

/// The book collection's list of books (src/data/books.ts in Jon's collection folder): adds a book finished in
/// Calliope as read. Pure text in, text out, so the rule is a unit test. Nothing about any real book lives here.
enum CollectionEntry {
    static let header = #"  // READ - finished in Calliope, added by the Calliope Mac app. A rating of 3 ("Also read") is a placeholder until Jon rates the book."#

    static func escape(_ s: String) -> String {
        s.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\"")
    }

    enum Change: Equatable { case added, markedRead }

    /// Adds the book as read, or marks an existing unread entry read (matched on title and author, ignoring
    /// case). nil when it's already there as read, or the file isn't the shape expected.
    static func apply(to src: String, title: String, author: String, finishedOn: Date,
                      timeZone: TimeZone = .current, whyRead: String? = nil) -> (text: String, change: Change)? {
        var lines = src.components(separatedBy: "\n")
        let t = "title: \"\(escape(title))\"", a = "author: \"\(escape(author))\""
        if let i = lines.firstIndex(where: {
            $0.range(of: t, options: .caseInsensitive) != nil && $0.range(of: a, options: .caseInsensitive) != nil
        }) {
            guard lines[i].contains(#"status: "unread""#) else { return nil }
            lines[i] = lines[i].replacingOccurrences(of: #"status: "unread""#, with: #"status: "read""#)
            return (lines.joined(separator: "\n"), .markedRead)
        }
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX"); f.timeZone = timeZone; f.dateFormat = "d MMM yyyy"
        let entry = "  { \(t), \(a), source: \"calliope\", status: \"read\", rating: 3, genrePrimary: \"\", "
            + "genreSecondary: \"\", themes: [], vibe: \"\", energyLevel: \"\", "
            + "whyRead: \"\(escape(whyRead ?? "Finished in Calliope on \(f.string(from: finishedOn))."))\", goodreadsUrl: \"https://www.goodreads.com/\" },"
        func end() -> Int? { lines.lastIndex { $0.trimmingCharacters(in: .whitespaces) == "];" } }
        guard var e = end() else { return nil }
        if !lines.contains(header) {
            lines.insert(contentsOf: ["", header], at: e)
            e = end()!
        }
        lines.insert(entry, at: e)
        return (lines.joined(separator: "\n"), .added)
    }

    /// The same book under a slightly different title ("Together (new sync)", "together").
    static func sameTitle(_ a: String, _ b: String) -> Bool {
        func norm(_ s: String) -> String {
            var x = s.lowercased()
            if let p = x.firstIndex(of: "(") { x = String(x[..<p]) }
            return x.trimmingCharacters(in: .whitespaces)
        }
        return norm(a) == norm(b)
    }
}
