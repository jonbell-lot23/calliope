import Foundation

/// The books you've already read, as the Mac shares them with the phone through iCloud (Sync/shelf/):
/// read.json plus small cover images. Only ever in your private iCloud container, never in the app.
struct SharedShelf: Codable, Equatable, Sendable {
    struct Entry: Codable, Equatable, Sendable, Identifiable {
        var title: String
        var author: String
        /// "Loved", "Liked" or "Also read".
        var group: String
        /// File name in Sync/shelf/covers, if there's a cover.
        var cover: String?
        /// What the collection says about it, for talking about taste. Optional: older shelves don't have it.
        var rating: Int?
        var genre: String?
        var themes: [String]?
        var vibe: String?
        var why: String?
        var id: String { title + "|" + author }
    }
    var version = 1
    var books: [Entry]
    /// The collection's to-read list, for talking about taste. Not shown as a shelf.
    var toRead: [Entry]?

    /// The shelf as collection books, read and to read, for the taste chat.
    var collection: [CollectionBook] {
        func book(_ e: Entry, read: Bool) -> CollectionBook {
            CollectionBook(title: e.title, author: e.author, read: read,
                           rating: e.rating ?? (e.group == "Loved" ? 5 : e.group == "Liked" ? 4 : read ? 3 : 0),
                           genre: e.genre, themes: e.themes, vibe: e.vibe, why: e.why)
        }
        return books.map { book($0, read: true) } + (toRead ?? []).map { book($0, read: false) }
    }

    static func group(rating: Int) -> String { rating >= 5 ? "Loved" : rating == 4 ? "Liked" : "Also read" }
    static let groups = ["Loved", "Liked", "Also read"]

    static func load(root: URL) -> SharedShelf? {
        let url = root.appendingPathComponent("shelf/read.json")
        if !FileManager.default.fileExists(atPath: url.path) {
            try? FileManager.default.startDownloadingUbiquitousItem(at: url)
            return nil
        }
        return (try? Data(contentsOf: url)).flatMap { try? JSONDecoder().decode(SharedShelf.self, from: $0) }
    }
}
