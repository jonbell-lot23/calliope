import Foundation

/// Where you were in the app, so every launch (a cold start, or after the system closed it in the background)
/// goes straight back there: the book you were reading, or the library, or Activity, or Home.
enum AppRoute: Codable, Equatable, Sendable {
    case home
    case library
    case activity
    case reader(book: UUID)

    static let key = "calliope.route"

    var bookID: UUID? { if case .reader(let id) = self { id } else { nil } }

    static func load(from d: UserDefaults = .standard) -> AppRoute? {
        d.data(forKey: key).flatMap { try? JSONDecoder().decode(AppRoute.self, from: $0) }
    }

    func save(to d: UserDefaults = .standard) {
        if let data = try? JSONEncoder().encode(self) { d.set(data, forKey: Self.key) }
    }

    /// The route to open: a book that's no longer in the library goes Home instead.
    func resolved(bookIDs: Set<UUID>) -> AppRoute {
        if let id = bookID, !bookIDs.contains(id) { return .home }
        return self
    }

    /// The saved route, checked against the library; Home if there's none.
    static func launch(books: [Book], defaults: UserDefaults = .standard) -> AppRoute {
        load(from: defaults)?.resolved(bookIDs: Set(books.map(\.id))) ?? .home
    }
}
