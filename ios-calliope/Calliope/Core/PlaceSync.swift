import Foundation

/// A place in a book saved on another device: a copy of that device's library.json. Books are matched by
/// their files' SHA-256 (the PDF or the audio), so word indexes and times mean the same thing on both.
struct OutsidePlace: Equatable, Sendable {
    var source: String
    var state: ReadingState
    /// How far through the book, 0–1, by whichever of the narrator or the reading place is further.
    var fraction: Double
}

enum PlaceSync {
    /// Under 30 s of audio and 50 words of reading counts as not started on this device.
    static func hasRealProgress(_ s: ReadingState?) -> Bool {
        guard let s else { return false }
        return s.narratorTime >= 30 || s.reading.word >= 50
    }

    static func fraction(_ s: ReadingState, book: Book) -> Double {
        var f = 0.0
        if book.totalDuration > 0 { f = s.narratorTime / book.totalDuration }
        if let pages = book.pdf?.pageCount, pages > 0, s.reading.page > 0 { f = max(f, Double(s.reading.page) / Double(pages)) }
        return min(1, max(0, f))
    }

    /// How far through by the furthest place ever reached (what progress labels show).
    static func furthestFraction(_ s: ReadingState?, book: Book) -> Double {
        guard let s else { return 0 }
        var f = fraction(s, book: book)
        if let x = s.furthest {
            var t = s
            t.narratorTime = x.narratorTime
            t.reading = x.reading
            f = max(f, fraction(t, book: book))
        }
        return f
    }

    /// "94%", "Finished", or "New" for a book not started.
    static func percentLabel(_ f: Double) -> String {
        if f < 0.005 { return "New" }
        if f >= 0.995 { return "Finished" }
        return "\(max(1, Int((f * 100).rounded())))%"
    }

    /// Decodes another device's library.json (the same format this app writes).
    static func decode(_ data: Data) -> LibraryFile? {
        try? JSONDecoder.iso.decode(LibraryFile.self, from: data)
    }

    /// The furthest place for each of `books` found in the other libraries.
    static func furthest(for books: [Book], in others: [(source: String, file: LibraryFile)]) -> [UUID: OutsidePlace] {
        var out: [UUID: OutsidePlace] = [:]
        for b in books {
            let mine = Set(([b.pdf].compactMap { $0 } + b.audio).map(\.sha256))
            for o in others {
                for ob in o.file.books where !mine.isDisjoint(with: ([ob.pdf].compactMap { $0 } + ob.audio).map(\.sha256)) {
                    guard let s = o.file.states[ob.id], hasRealProgress(s) else { continue }
                    var st = s
                    st.bookID = b.id
                    st.furthest = nil
                    // Word indexes only carry over when the PDF is the very same file.
                    if b.pdf?.sha256 != ob.pdf?.sha256 { st.reading = .start }
                    // Times only carry over when the audio is the very same.
                    if b.audio.map(\.sha256) != ob.audio.map(\.sha256) { st.narratorTime = 0 }
                    let f = fraction(st, book: b)
                    if f > (out[b.id]?.fraction ?? 0) { out[b.id] = OutsidePlace(source: o.source, state: st, fraction: f) }
                }
            }
        }
        return out
    }
}
