import Foundation

/// One device's reading places, as it publishes them to the shared iCloud folder. Each device writes only its
/// own file and reads everyone else's, so two devices can never overwrite each other.
struct DevicePlaces: Codable, Equatable, Sendable {
    struct Entry: Codable, Equatable, Sendable {
        /// This device's id for the book (used to map its activity sessions), not shared across devices.
        var bookID: UUID
        var title: String
        var pdfSHA: String?
        var audioSHAs: [String]
        var state: ReadingState
        /// Pages in this device's copy, so a place can be carried over to a different copy of the same book.
        var pageCount: Int? = nil
    }
    var version = 1
    var deviceID: String
    var deviceName: String
    /// "mac" or "iphone".
    var platform: String
    var written: Date
    var books: [Entry]

    init(deviceID: String, deviceName: String, platform: String, written: Date = .now, books: [Book], states: [UUID: ReadingState]) {
        self.deviceID = deviceID
        self.deviceName = deviceName
        self.platform = platform
        self.written = written
        self.books = books.compactMap { b in
            states[b.id].map { Entry(bookID: b.id, title: b.title, pdfSHA: b.pdf?.sha256, audioSHAs: b.audio.map(\.sha256), state: $0,
                                     pageCount: b.pdf?.pageCount) }
        }
    }
}

/// How places from other devices combine with this one's. Pure, so every rule is a test.
enum PlaceMerge {
    struct Result: Equatable {
        /// Take this place now (it's newer and not behind, or this device hasn't really started the book).
        var adopt: ReadingState?
        /// Offer this place instead of moving there silently ("Pick up where you left off on iPhone").
        var offer: OutsidePlace?
        /// The furthest place across all devices, when it's further than this device knew.
        var furthest: ReadingState.Furthest?
        /// Taken off Reading now on another device, more recently than here.
        var hiddenAt: Date?
        var shownAt: Date?
        /// Finished (or not) on another device, decided more recently than here.
        var finish: FinishMark?
        /// The most recent real place on another device, whatever was done with it (for "Last read on iPhone").
        var latest: OutsidePlace?
        var isEmpty: Bool { adopt == nil && offer == nil && furthest == nil && hiddenAt == nil && shownAt == nil && finish == nil }
    }

    /// Clocks on two devices can disagree; saves this close together count as simultaneous.
    static let skew: TimeInterval = 120

    /// The same book on another device: the very same PDF, or the very same audio.
    static func matches(_ e: DevicePlaces.Entry, _ b: Book) -> Bool {
        if let p = e.pdfSHA, p == b.pdf?.sha256 { return true }
        if !e.audioSHAs.isEmpty && e.audioSHAs == b.audio.map(\.sha256) { return true }
        return sameTitle(e, b)
    }

    /// A different copy of the same book (an EPUB-made PDF on one device, another PDF on the other):
    /// matched by title, its place carried over by its words.
    static func sameTitle(_ e: DevicePlaces.Entry, _ b: Book) -> Bool {
        let a = MindList.key(title: e.title, author: ""), c = MindList.key(title: b.title, author: "")
        return a.count > 3 && a == c
    }

    /// A place in another copy, put at the same point of this one: the page in proportion, the word number
    /// scaled the same way, and the quote kept, so opening finds the very words (BookText.resolve).
    static func carry(_ a: TextAnchor, from remotePages: Int, to localPages: Int) -> TextAnchor {
        guard remotePages > 0, localPages > 0 else { return .start }
        let r = Double(localPages) / Double(remotePages)
        return TextAnchor(word: Int((Double(a.word) * r).rounded()), page: min(localPages - 1, Int((Double(a.page) * r).rounded())), quote: a.quote)
    }

    /// A remote entry's state, made safe to use for a local book: word places only carry over for the same
    /// PDF, narrator times only for the same audio.
    static func translate(_ e: DevicePlaces.Entry, for b: Book) -> ReadingState {
        var s = e.state
        s.bookID = b.id
        if e.pdfSHA != b.pdf?.sha256 {
            if sameTitle(e, b), let rp = e.pageCount, let lp = b.pdf?.pageCount {
                s.reading = carry(s.reading, from: rp, to: lp)
                if let f = s.furthest?.reading { s.furthest?.reading = carry(f, from: rp, to: lp) }
            } else {
                s.reading = .start; s.furthest?.reading = .start
            }
        }
        if e.audioSHAs != b.audio.map(\.sha256) { s.narratorTime = 0; s.furthest?.narratorTime = 0 }
        return s
    }

    static func merge(local: ReadingState?, book: Book, remotes: [(source: String, state: ReadingState)]) -> Result {
        var r = Result()
        guard !remotes.isEmpty else { return r }

        // Furthest: the max of everything anyone has reached. Never lowered.
        var f = local ?? ReadingState(bookID: book.id)
        let before = f.furthest
        for x in remotes { f.raiseFurthest(with: x.state) }
        if f.furthest != before, f.furthest != local?.furthest { r.furthest = f.furthest }
        if let h = remotes.compactMap({ $0.state.hiddenFromNowAt }).max(), h > (local?.hiddenFromNowAt ?? .distantPast) {
            r.hiddenAt = h
        }
        if let a = remotes.compactMap({ $0.state.shownAgainAt }).max(), a > (local?.shownAgainAt ?? .distantPast) {
            r.shownAt = a
        }
        if let m = remotes.compactMap({ $0.state.finish }).max(by: { $0.decidedAt < $1.decidedAt }),
           m.decidedAt > (local?.finish?.decidedAt ?? .distantPast) {
            r.finish = m
        }

        let real = remotes.filter { PlaceSync.hasRealProgress($0.state) }
        guard let newest = real.max(by: { $0.state.updatedAt < $1.state.updatedAt }) else { return r }
        func place(_ x: (source: String, state: ReadingState)) -> OutsidePlace {
            OutsidePlace(source: x.source, state: x.state, fraction: PlaceSync.fraction(x.state, book: book))
        }
        r.latest = place(newest)

        // Nothing real here yet: take the most recent place from anywhere.
        guard let local, PlaceSync.hasRealProgress(local) else { r.adopt = newest.state; return r }

        let mine = PlaceSync.fraction(local, book: book)
        let theirs = PlaceSync.fraction(newest.state, book: book)
        if newest.state.updatedAt > local.updatedAt.addingTimeInterval(skew) {
            // Read more recently elsewhere. Forward (or the same): just take it. Behind: they went back on
            // purpose there, but never move anyone backwards silently here; offer it.
            if theirs + 0.002 >= mine {
                if !same(newest.state, local) { r.adopt = newest.state }
            } else {
                r.offer = place(newest)
            }
            return r
        }
        // This device is the most recent (or level, within the skew). A further place elsewhere is an offer.
        if let ahead = real.max(by: { PlaceSync.fraction($0.state, book: book) < PlaceSync.fraction($1.state, book: book) }),
           PlaceSync.fraction(ahead.state, book: book) > mine + 0.005 {
            r.offer = place(ahead)
        }
        return r
    }

    private static func same(_ a: ReadingState, _ b: ReadingState) -> Bool {
        abs(a.narratorTime - b.narratorTime) < 2 && a.reading.word == b.reading.word && a.mode == b.mode
    }

    /// Remote sessions, re-keyed to this device's book ids (by the remote device's own book list), deduped by id.
    static func sessions(_ remote: [ReadingSession], from places: DevicePlaces, books: [Book]) -> [ReadingSession] {
        var map: [UUID: UUID] = [:]
        for e in places.books { if let b = books.first(where: { matches(e, $0) }) { map[e.bookID] = b.id } }
        return remote.map { s in
            var s = s
            if let id = s.bookID { s.bookID = map[id] ?? id }
            return s
        }
    }
}
