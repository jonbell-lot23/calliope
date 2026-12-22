import Foundation

/// Finding a real cover for a book that has none (one on the reading plan, not yet in
/// Calliope): Open Library's search, then Google Books. Only the title and author are sent.
enum CoverLookup {
    struct OpenLibraryDoc: Decodable {
        var title: String?
        var author_name: [String]?
        var cover_i: Int?
        var edition_count: Int?
    }
    struct OpenLibraryResponse: Decodable { var docs: [OpenLibraryDoc] }

    struct GoogleResponse: Decodable {
        struct Item: Decodable {
            struct Info: Decodable {
                var title: String?
                var authors: [String]?
                var imageLinks: [String: String]?
            }
            var volumeInfo: Info
        }
        var items: [Item]?
    }

    static func normal(_ s: String) -> String {
        s.lowercased().folding(options: .diacriticInsensitive, locale: nil)
            .replacingOccurrences(of: "&", with: "and")
            .components(separatedBy: CharacterSet.alphanumerics.inverted).filter { !$0.isEmpty }.joined(separator: " ")
    }

    /// The author's surname appears among the result's authors.
    static func authorMatches(_ wanted: String, _ found: [String]) -> Bool {
        guard let surname = normal(wanted).split(separator: " ").last else { return true }
        return found.contains { normal($0).split(separator: " ").contains(surname) }
    }

    /// The best Open Library cover: same title (or one that starts with it), same author, with a cover, and
    /// among those the work with the most editions (the common one). Large size.
    static func openLibraryCover(_ data: Data, title: String, author: String) -> URL? {
        guard let r = try? JSONDecoder().decode(OpenLibraryResponse.self, from: data) else { return nil }
        let t = normal(title)
        let candidates = r.docs.filter { d in
            guard d.cover_i != nil, let dt = d.title.map(normal) else { return false }
            return (dt == t || dt.hasPrefix(t + " ")) && (author.isEmpty || authorMatches(author, d.author_name ?? []))
        }
        let exact = candidates.filter { normal($0.title ?? "") == t }
        let pool = exact.isEmpty ? candidates : exact
        guard let best = pool.max(by: { ($0.edition_count ?? 0) < ($1.edition_count ?? 0) }), let id = best.cover_i else { return nil }
        return URL(string: "https://covers.openlibrary.org/b/id/\(id)-L.jpg?default=false")
    }

    /// A Google Books thumbnail, asked for at the largest size it serves.
    static func googleCover(_ data: Data, title: String, author: String) -> URL? {
        guard let r = try? JSONDecoder().decode(GoogleResponse.self, from: data) else { return nil }
        let t = normal(title)
        for item in r.items ?? [] {
            let i = item.volumeInfo
            guard normal(i.title ?? "").hasPrefix(t), author.isEmpty || authorMatches(author, i.authors ?? []) else { continue }
            guard let link = i.imageLinks?["extraLarge"] ?? i.imageLinks?["large"] ?? i.imageLinks?["medium"] ?? i.imageLinks?["thumbnail"] else { continue }
            var s = link.replacingOccurrences(of: "http://", with: "https://").replacingOccurrences(of: "&edge=curl", with: "")
            s = s.replacingOccurrences(of: "zoom=1", with: "zoom=3")
            return URL(string: s)
        }
        return nil
    }

    struct AppleResponse: Decodable {
        struct Result: Decodable { var trackName: String?; var artistName: String?; var artworkUrl100: String? }
        var results: [Result]
    }

    /// Apple Books' artwork for the book, asked for at 1000px.
    static func appleCover(_ data: Data, title: String, author: String) -> URL? {
        guard let r = try? JSONDecoder().decode(AppleResponse.self, from: data) else { return nil }
        let t = normal(title)
        for x in r.results {
            guard normal(x.trackName ?? "") == t || normal(x.trackName ?? "").hasPrefix(t + " "),
                  author.isEmpty || authorMatches(author, [x.artistName ?? ""]),
                  let art = x.artworkUrl100 else { continue }
            return URL(string: art.replacingOccurrences(of: "100x100bb", with: "1000x1000bb"))
        }
        return nil
    }

    static func appleSearch(title: String, author: String) -> URL? {
        var c = URLComponents(string: "https://itunes.apple.com/search")!
        c.queryItems = [.init(name: "term", value: title + " " + author), .init(name: "entity", value: "ebook"), .init(name: "limit", value: "5")]
        return c.url
    }

    static func openLibrarySearch(title: String, author: String) -> URL? {
        var c = URLComponents(string: "https://openlibrary.org/search.json")!
        c.queryItems = [.init(name: "title", value: title), .init(name: "author", value: author),
                        .init(name: "fields", value: "title,author_name,cover_i,edition_count"), .init(name: "limit", value: "10")]
        return c.url
    }

    static func googleSearch(title: String, author: String) -> URL? {
        var c = URLComponents(string: "https://www.googleapis.com/books/v1/volumes")!
        c.queryItems = [.init(name: "q", value: "intitle:\(title)" + (author.isEmpty ? "" : " inauthor:\(author)")),
                        .init(name: "maxResults", value: "5"), .init(name: "printType", value: "books")]
        return c.url
    }
}
