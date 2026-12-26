import Foundation

/// Looks books up on Open Library (free, no key) so the taste chat can recommend real books beyond the
/// reader's own record. Only the search words the model chooses are sent; nothing from the record.
enum BookLookup {
    struct Book: Equatable, Sendable {
        var title: String
        var author: String?
        var year: Int?
        var subjects: [String]
        var rating: Double?
        var ratings: Int?
    }

    static func url(for query: String, limit: Int = 8) -> URL? {
        var c = URLComponents(string: "https://openlibrary.org/search.json")
        c?.queryItems = [
            .init(name: "q", value: query),
            .init(name: "fields", value: "title,author_name,first_publish_year,subject,ratings_average,ratings_count"),
            .init(name: "limit", value: String(limit)),
            // Books many readers have logged first, so picks are real, findable books rather than obscure editions.
            .init(name: "sort", value: "readinglog"),
        ]
        return c?.url
    }

    /// The search results, best first. Subjects are trimmed to a handful of readable ones.
    static func parse(_ data: Data) -> [Book] {
        struct Doc: Decodable {
            var title: String?
            var author_name: [String]?
            var first_publish_year: Int?
            var subject: [String]?
            var ratings_average: Double?
            var ratings_count: Int?
        }
        struct Response: Decodable { var docs: [Doc] }
        guard let r = try? JSONDecoder().decode(Response.self, from: data) else { return [] }
        return r.docs.compactMap { d in
            guard let t = d.title else { return nil }
            let subjects = (d.subject ?? []).filter { s in
                !s.contains(":") && s.count <= 40 && s.rangeOfCharacter(from: .decimalDigits) == nil
            }
            return Book(title: t, author: d.author_name?.first, year: d.first_publish_year,
                        subjects: Array(subjects.prefix(6)), rating: d.ratings_average, ratings: d.ratings_count)
        }
    }

    /// The results as lines for the model.
    static func describe(_ books: [Book]) -> String {
        guard !books.isEmpty else { return "No books found. Try other words." }
        return books.map { b in
            var s = "- \(b.title)"
            if let a = b.author { s += " by \(a)" }
            if let y = b.year { s += " (\(y))" }
            if let r = b.rating, let n = b.ratings, n >= 5 { s += String(format: "; rated %.1f by %d readers", r, n) }
            if !b.subjects.isEmpty { s += "; " + b.subjects.joined(separator: ", ") }
            return s
        }.joined(separator: "\n")
    }

    /// Open Library matches every word, so a long list of keywords finds nothing: on no results, try again with
    /// the first few words.
    static func search(_ query: String) async -> String {
        let words = query.split(separator: " ").map(String.init)
        var tries = [words.joined(separator: " ")]
        if words.count > 3 { tries.append(words.prefix(3).joined(separator: " ")) }
        if words.count > 2 { tries.append(words.prefix(2).joined(separator: " ")) }
        for q in tries {
            guard let url = url(for: q) else { continue }
            var req = URLRequest(url: url, timeoutInterval: 12)
            req.setValue("Calliope reading app", forHTTPHeaderField: "User-Agent")
            guard let (data, resp) = try? await URLSession.shared.data(for: req),
                  (resp as? HTTPURLResponse)?.statusCode == 200 else { return "Couldn't reach Open Library just now. Answer from what you know." }
            let books = parse(data)
            if !books.isEmpty { return describe(books) }
        }
        return describe([])
    }
}
