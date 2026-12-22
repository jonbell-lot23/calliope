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

    /// Hidden from Reading now: taken off, and not read since (here or, by `lastRead`, anywhere).
    static func hiddenFromNow(_ s: ReadingState?, lastRead: Date? = nil) -> Bool {
        guard let s, let h = s.hiddenFromNowAt else { return false }
        if let again = s.shownAgainAt, again >= h { return false }
        // Marked not finished after it was taken off: that puts it back too.
        let unmarked = s.finish?.finished == false ? s.finish?.decidedAt : nil
        return [s.updatedAt, lastRead, unmarked].compactMap { $0 }.max()! <= h
    }

    /// "12m/3h": time to the end of the chapter and of the book, compact. Either part may be missing.
    static func leftLabel(chapter: Double?, book: Double?) -> String? {
        let parts = [chapter, book].compactMap { $0 }.map(compactDuration)
        return parts.isEmpty ? nil : parts.joined(separator: "/")
    }

    /// 12m, 1h20m, 3h.
    static func compactDuration(_ seconds: Double) -> String {
        let m = Int((max(0, seconds) / 60).rounded())
        if m < 60 { return "\(max(m, 0))m" }
        if m < 120 { return m % 60 == 0 ? "1h" : "1h\(m % 60)m" }
        return "\(Int((Double(m) / 60).rounded()))h"
    }

    /// Time left from the furthest place (the same place the percentage uses), at the book's speed:
    /// to the end of its chapter (when chapter start times are known) and of the book. Without audio,
    /// reading time at 250 words a minute (about 300 words a page).
    static func timeLeft(_ s: ReadingState?, book: Book, chapterStarts: [Double]?) -> (chapter: Double?, book: Double?) {
        let speed = max(s?.speed ?? 1, 0.5)
        let f = furthestFraction(s, book: book)
        guard f > 0.005, f < 0.995 else { return (nil, nil) }
        if book.hasAudio, book.totalDuration > 0 {
            let t = max(s?.furthest?.narratorTime ?? 0, s?.narratorTime ?? 0, f * book.totalDuration)
            let next = chapterStarts?.first { $0 > t + 1 }
            let chapter = chapterStarts == nil ? nil : ((next ?? book.totalDuration) - t) / speed
            return (chapter, (book.totalDuration - t) / speed)
        }
        guard let pages = book.pdf?.pageCount, pages > 0 else { return (nil, nil) }
        return (nil, (1 - f) * Double(pages) * 300 / 250 * 60)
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

/// Finished books: they leave Reading now and go to the top of the Read shelf.
enum Finish {
    /// 95% of the way through, by reading place or audio, whichever is further, counts as finished.
    static let threshold = 0.95

    static func isFinished(_ s: ReadingState?) -> Bool { s?.finish?.finished == true }

    /// The finished rule fired (here or on another device). Only the first time: once a book has any mark,
    /// including "not finished" by hand, the rule leaves it alone.
    @discardableResult
    static func auto(_ s: inout ReadingState, on date: Date, now: Date = .now) -> Bool {
        guard s.finish == nil else { return false }
        s.finish = FinishMark(finished: true, finishedOn: date, decidedAt: now, automatic: true)
        return true
    }

    /// Mark as Finished / Not Finished by hand. Not finished keeps the place and puts it back on Reading now.
    static func mark(_ s: inout ReadingState, finished: Bool, on date: Date? = nil, now: Date = .now) {
        let on = finished ? (date ?? s.finish?.finishedOn ?? now) : s.finish?.finishedOn
        s.finish = FinishMark(finished: finished, finishedOn: on, decidedAt: now)
    }

    /// The newer of two decisions.
    static func newer(_ a: FinishMark?, _ b: FinishMark?) -> FinishMark? {
        guard let a else { return b }
        guard let b else { return a }
        return b.decidedAt > a.decidedAt ? b : a
    }
}
