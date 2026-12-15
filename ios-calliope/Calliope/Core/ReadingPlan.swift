import Foundation

/// A short reading plan that lives next to the library, not inside it: what is being read now, what is next,
/// and a note about the Kobo. It is read from `reading-plan.json` in Calliope's own folder and is copied there
/// from the Mac, so none of it is in the app or the repository. No file, no plan section.
struct ReadingPlan: Codable, Equatable, Sendable {
    struct Item: Codable, Equatable, Identifiable, Sendable {
        var title: String
        var author: String
        var why: String?
        /// "Start here", "Finish": what to do with a Now book.
        var role: String?
        var suggested: Bool?
        /// Something to know before starting.
        var heads: String?
        /// Free text, for when the app cannot say where the reader is.
        var note: String?
        /// A place known from somewhere else, offered when it is further on than this phone's.
        var seed: Seed?
        var id: String { title }
    }

    struct Seed: Codable, Equatable, Sendable {
        var seconds: Double
        var speed: Double?
        /// The whole button label, e.g. "Start at 6:29:07".
        var label: String
        var source: String?
    }

    struct Kobo: Codable, Equatable, Sendable {
        var status: String
        var picks: [String]
        var note: String?
    }

    var asOf: String
    var note: String?
    var now: [Item]
    var next: [Item]
    var loved: [Item]
    var kobo: Kobo?

    static func fileURL(in paths: AppPaths) -> URL { paths.root.appendingPathComponent("reading-plan.json") }

    static func load(from url: URL) -> ReadingPlan? {
        guard let data = try? Data(contentsOf: url) else { return nil }
        return try? JSONDecoder().decode(ReadingPlan.self, from: data)
    }

    // MARK: Matching a plan item to a book in the library

    static func normalize(_ s: String) -> String {
        s.lowercased().filter { $0.isLetter || $0.isNumber }
    }

    /// The book on this phone that a plan item means. Copies are named differently ("Together (new sync)",
    /// "Art of gathering"), so match loosely, and when several match take the one furthest along.
    @MainActor
    static func book(for item: Item, in store: LibraryStore) -> Book? {
        let want = normalize(item.title)
        guard !want.isEmpty else { return nil }
        let hits = store.books.filter {
            let have = normalize($0.title)
            return !have.isEmpty && (have.contains(want) || want.contains(have))
        }
        return hits.max { (store.states[$0.id]?.narratorTime ?? 0) < (store.states[$1.id]?.narratorTime ?? 0) }
    }
}
