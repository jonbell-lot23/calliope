import Foundation

/// Where you were in the app, so every launch (a cold start, or after the system closed it in the background)
/// goes straight back there: the book you were reading, or the library, or Activity, or Home.
enum AppRoute: Codable, Equatable, Sendable {
    case home
    case library
    case activity
    case taste
    case reader(book: UUID)

    /// The section of the strip this route shows.
    var section: AppSection {
        switch self {
        case .home, .reader: .read
        case .library: .library
        case .activity: .activity
        case .taste: .taste
        }
    }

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

    /// What a launch opens: always the book you were reading, at your place, whenever there is one (the saved
    /// book, else the current one, chosen by the caller); the Library only with no books at all.
    static func opening(books: [Book], defaults: UserDefaults = .standard) -> AppRoute {
        if let id = load(from: defaults)?.bookID, books.contains(where: { $0.id == id }) { return .reader(book: id) }
        return books.isEmpty ? .library : .home
    }

    /// The saved route, checked against the library; Home if there's none.
    static func launch(books: [Book], defaults: UserDefaults = .standard) -> AppRoute {
        load(from: defaults)?.resolved(bookIDs: Set(books.map(\.id))) ?? .home
    }
}

/// The app's four main sections, side by side in one horizontal strip, in this order. Going from one to
/// another slides the strip through any in between. ⌘1–⌘4 on the Mac.
enum AppSection: Int, CaseIterable, Codable, Sendable {
    case read, library, activity, taste

    var title: String {
        switch self {
        case .read: "Read"
        case .library: "Library"
        case .activity: "Activity"
        case .taste: "Taste"
        }
    }

    var symbol: String {
        switch self {
        case .read: "book"
        case .library: "books.vertical"
        case .activity: "chart.bar.xaxis"
        case .taste: "text.bubble"
        }
    }

    /// The digit for its ⌘-shortcut: 1 Read, 2 Library, 3 Activity, 4 Taste.
    var digit: Character { Character(String(rawValue + 1)) }

    /// The section a ⌘-digit goes to.
    init?(digit: Character) {
        guard let n = digit.wholeNumberValue, let s = AppSection(rawValue: n - 1) else { return nil }
        self = s
    }

    /// One section along (⌘] / ⌘[, a swipe); nil past either end.
    func moved(_ d: Int) -> AppSection? { AppSection(rawValue: rawValue + d) }

    /// The route to save for it: in Read, the book that's open.
    func route(book: UUID?) -> AppRoute {
        switch self {
        case .read: book.map { .reader(book: $0) } ?? .home
        case .library: .library
        case .activity: .activity
        case .taste: .taste
        }
    }
}
