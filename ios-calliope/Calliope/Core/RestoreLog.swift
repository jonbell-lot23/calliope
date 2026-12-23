import Foundation

/// The last 20 times a book was opened: where its place was saved, where it was opened, and how the place
/// was found, so a "didn't open where I was" can be looked into afterwards. Kept on this device.
enum RestoreLog {
    struct Entry: Codable, Equatable, Sendable {
        var date: Date
        var book: String
        var savedWord: Int
        var savedPage: Int
        var openedWord: Int
        var source: String
        var savedAt: Date?
    }

    static let key = "restoreLog"
    static let limit = 20

    static func entries(_ d: UserDefaults = .standard) -> [Entry] {
        d.data(forKey: key).flatMap { try? JSONDecoder().decode([Entry].self, from: $0) } ?? []
    }

    static func record(_ e: Entry, _ d: UserDefaults = .standard) {
        let all = Array((entries(d) + [e]).suffix(limit))
        if let data = try? JSONEncoder().encode(all) { d.set(data, forKey: key) }
    }

    /// "21 Dec 23:05 · Tomorrow… · saved word 18225 (p 80, saved 01:45) → opened 18225 · exact"
    static func line(_ e: Entry) -> String {
        let f = DateFormatter(); f.dateFormat = "d MMM HH:mm"
        let t = DateFormatter(); t.dateFormat = "d MMM HH:mm"
        let saved = e.savedAt.map { ", saved " + t.string(from: $0) } ?? ""
        return "\(f.string(from: e.date)) · \(e.book) · saved word \(e.savedWord) (p \(e.savedPage + 1)\(saved)) → opened \(e.openedWord) · \(e.source)"
    }
}
