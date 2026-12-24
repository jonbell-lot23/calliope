import Foundation

/// Furthest follows reading, not visiting: a place counts once it's reached page by page from somewhere
/// already read, or once you've stayed there a while. A jump (Contents, search, a flick to the end) on its
/// own moves nothing.
struct SustainedReading: Sendable {
    /// About three pages: a move this far forward is still reading on.
    static let stepWords = 1200
    /// After a jump forward, reading around there this long makes it count.
    static let dwell: TimeInterval = 120

    /// The last place reached by reading.
    var trusted: Int
    /// A place jumped to, and when.
    var candidate: (word: Int, since: Date)?

    init(trusted: Int) { self.trusted = trusted }

    /// Takes a new reading place; returns it if it may raise Furthest, nil if not (yet).
    mutating func observe(_ word: Int, at now: Date) -> Int? {
        if word <= trusted + Self.stepWords {
            trusted = word
            candidate = nil
            return word
        }
        if let c = candidate, abs(word - c.word) <= Self.stepWords {
            if now.timeIntervalSince(c.since) >= Self.dwell {
                trusted = word
                candidate = nil
                return word
            }
            return nil
        }
        candidate = (word, now)
        return nil
    }
}
