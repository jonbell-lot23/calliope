import Foundation

/// Where you are in a book, for Home: chapter, time left in it and in the book, and how long your sittings
/// with this book usually last.
struct HomeFacts: Equatable, Sendable {
    var chapter: Int?
    var chapters: Int?
    /// How far through the chapter, 0–1.
    var chapterProgress: Double?
    var chapterLeft: Double?
    var bookLeft: Double?
    /// Average minutes per sitting with this book.
    var averageSitting: Double?

    var isEmpty: Bool { chapterLeft == nil && bookLeft == nil && averageSitting == nil }

    /// 43 min, 1h 05m, 8h 36m; under a minute as "<1 min".
    static func duration(_ seconds: Double) -> String {
        let m = Int((max(0, seconds) / 60).rounded())
        if m < 1 { return "<1 min" }
        if m < 60 { return "\(m) min" }
        return String(format: "%dh %02dm", m / 60, m % 60)
    }

    /// Minutes as a sitting length: "24 min", "1h 05m".
    static func sitting(_ minutes: Double) -> String { duration(minutes * 60) }
}

extension ActivityStore {
    /// Average minutes per sitting with one book, from every device's sessions (measured ones only).
    func averageSitting(book: UUID) -> Double? {
        let mine = sessions.filter { $0.bookID == book }
        return SittingStats.mean(SittingSnapshot.build(mine).sittings)
    }
}
