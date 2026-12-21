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
        var id: String { title + "|" + author }
    }
    var version = 1
    var books: [Entry]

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
