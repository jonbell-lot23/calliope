import Foundation

enum AssetRole: String, Codable, Sendable { case pdf, audio, alignment }

struct Asset: Codable, Hashable, Identifiable, Sendable {
    var id: UUID
    var role: AssetRole
    /// Relative to the book's folder inside Application Support. Never an external URL.
    var relativePath: String
    var originalFilename: String
    var byteCount: Int64
    var sha256: String
    var duration: Double?
    var pageCount: Int?
}

struct Book: Codable, Hashable, Identifiable, Sendable {
    static let schemaVersion = 1
    var id: UUID
    var title: String
    var author: String
    var createdAt: Date
    var lastOpenedAt: Date?
    var pdf: Asset?
    var audio: [Asset]
    var alignment: Asset?
    var schemaVersion: Int = Book.schemaVersion

    var hasAudio: Bool { !audio.isEmpty }
    var totalDuration: Double { audio.reduce(0) { $0 + ($1.duration ?? 0) } }
    var allAssets: [Asset] { [pdf, alignment].compactMap { $0 } + audio }
    var formats: String {
        [pdf != nil ? "PDF" : nil, hasAudio ? "Audio" : nil, alignment != nil ? "Synced" : nil]
            .compactMap { $0 }.joined(separator: " · ")
    }
}

enum ReaderMode: String, Codable, CaseIterable, Sendable {
    case read, listen, both
    var title: String { switch self { case .read: "Read"; case .listen: "Listen"; case .both: "Both" } }
}

/// A place in the text: a native word index, its page, and a quote to detect staleness.
struct TextAnchor: Codable, Hashable, Sendable {
    var word: Int
    var page: Int
    var quote: String
    static let start = TextAnchor(word: 0, page: 0, quote: "")
}

/// Saved per-book progress. The reading place and the narrator are independent.
/// Playing is never persisted: every restore is paused.
struct ReadingState: Codable, Equatable, Sendable {
    var bookID: UUID
    var reading: TextAnchor = .start
    var narratorTime: Double = 0
    var mode: ReaderMode = .both
    var speed: Double = 1
    var follow: Bool = true
    var correction = SyncCorrection()
    var recent: [RecentPlace] = []
    var updatedAt: Date = .now
    var revision: Int = 0
    /// The furthest you have ever been, by narrator and by reading place. Only ever moves forward, so
    /// jumping back to an earlier chapter never loses it. Optional, so older saves still read.
    var furthest: Furthest?
    /// When this book was taken off Reading now. It comes back by itself once it's read again after this.
    var hiddenFromNowAt: Date?
    /// When taking it off was undone. Like the date above, the newest survives every merge and sync, so an
    /// Undo can't be overruled by a copy that still has the taken-off date.
    var shownAgainAt: Date?
    /// Finished, or marked not finished, and when that was decided. The newest decision wins across devices.
    var finish: FinishMark?

    struct Furthest: Codable, Equatable, Sendable {
        var narratorTime: Double = 0
        var reading: TextAnchor = .start
    }

    /// Raises `furthest` to include this state's own places and any other furthest place given.
    mutating func raiseFurthest(with other: ReadingState? = nil) {
        var f = furthest ?? Furthest()
        let candidates: [(Double, TextAnchor)] = [(narratorTime, reading)]
            + [other.map { ($0.narratorTime, $0.reading) }, other?.furthest.map { ($0.narratorTime, $0.reading) }].compactMap { $0 }
        for (t, r) in candidates {
            if t > f.narratorTime { f.narratorTime = t }
            if r.word > f.reading.word { f.reading = r }
        }
        if let o = furthest?.reading, o.word > f.reading.word { f.reading = o }
        furthest = f
    }
}

/// Whether a book is finished. `decidedAt` orders decisions across devices (a later "not finished" beats an
/// earlier "finished"); `finishedOn` is the date shown, kept when a book is unmarked and marked again.
struct FinishMark: Codable, Equatable, Sendable {
    var finished: Bool
    var finishedOn: Date?
    var decidedAt: Date
    /// Set by the finished rule rather than by hand.
    var automatic = false
}

struct RecentPlace: Codable, Hashable, Identifiable, Sendable {
    enum Kind: String, Codable, Sendable { case readHere, listenHere, search, skip }
    var id = UUID()
    var kind: Kind
    var anchor: TextAnchor?
    var narratorTime: Double?
    var createdAt: Date = .now
}
