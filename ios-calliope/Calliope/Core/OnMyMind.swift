import Foundation

/// The Library's own choices, synced between devices: books marked not interested (`hidden`) and books
/// finished outside Calliope (`finished`). Books are named by title and author, so the same book matches on
/// every device. `pins` is left from the retired "On my mind" feature: still read so older files load, never
/// shown or changed.
struct MindPin: Codable, Equatable, Hashable, Sendable, Identifiable {
    var title: String
    var author: String
    var id: String { MindList.key(title: title, author: author) }
}

/// The whole list, with when it last changed. Each device writes its own copy; the newest wins.
struct MindList: Codable, Equatable, Sendable {
    var pins: [MindPin] = []
    var updated: Date = .distantPast
    /// Books taken off the Library (see `hide`); optional so older saves still read.
    var hidden: [MindPin]? = nil
    /// Books finished that aren't in Calliope (an Up next book read on paper, say), newest first.
    var finished: [FinishedElsewhere]? = nil
    /// Books being read outside Calliope (in Apple Books, say), with how far through they are.
    var elsewhere: [ReadingElsewhere]? = nil

    /// Books being read elsewhere that still belong on the Library: not finished, not taken off, past 10%
    /// (the rest stay recorded and count in Activity), highest % first.
    var readingElsewhere: [ReadingElsewhere] {
        (elsewhere ?? []).filter { !isFinishedElsewhere($0.title) && !isHidden($0.title) && $0.progress > 0.10 }
            .sorted { $0.progress > $1.progress }
    }

    /// "Together (new sync)" and "together" are the same book.
    static func key(title: String, author: String) -> String {
        var t = title.lowercased()
        if let p = t.firstIndex(of: "(") { t = String(t[..<p]) }
        return t.trimmingCharacters(in: .whitespaces) + "|" + author.lowercased().trimmingCharacters(in: .whitespaces)
    }

    func contains(title: String, author: String) -> Bool {
        let k = Self.key(title: title, author: author)
        // An author missing on one side (a plan entry, an imported file) still matches on the title.
        return pins.contains { $0.id == k || (Self.key(title: $0.title, author: "") == Self.key(title: title, author: "")
                                                && ($0.author.isEmpty || author.isEmpty)) }
    }

    mutating func toggle(title: String, author: String, now: Date = .now) {
        // Pinning a book brings it back if it was taken off the Library.
        if let h = hidden { hidden = h.filter { MindList.key(title: $0.title, author: "") != MindList.key(title: title, author: "") } }
        if contains(title: title, author: author) {
            let bare = Self.key(title: title, author: "")
            pins.removeAll { Self.key(title: $0.title, author: "") == bare }
        } else {
            pins.append(MindPin(title: title, author: author))
        }
        updated = now
    }

    mutating func move(from: IndexSet, to: Int, now: Date = .now) {
        let moving = from.map { pins[$0] }
        var rest = pins.enumerated().filter { !from.contains($0.offset) }.map(\.element)
        let at = min(rest.count, to - from.filter { $0 < to }.count)
        rest.insert(contentsOf: moving, at: at)
        pins = rest
        updated = now
    }

    /// The newest of several devices' lists.
    static func newest(_ lists: [MindList]) -> MindList? { lists.max { $0.updated < $1.updated } }
}

extension AppModel {
    private var mindURL: URL { store.paths.root.appendingPathComponent("mind.json") }

    func loadMind() {
        if let d = try? Data(contentsOf: mindURL), let m = try? JSONDecoder().decode(MindList.self, from: d) { mind = m }
    }


    /// Real covers for upcoming books that have none (on the plan, not in Calliope), fetched
    /// once in the background; `coversFetched` ticks when any arrive so covers redraw.
    func fetchMissingCovers(extraHas: @escaping @Sendable (String, String) -> Bool = { _, _ in false }) {
        func inCalliope(_ t: String) -> Bool { store.books.contains { MindList.key(title: $0.title, author: "") == MindList.key(title: t, author: "") } }
        var wanted: [(title: String, author: String)] = []
        for it in (readingPlan?.now ?? []) + (readingPlan?.next ?? []) where !inCalliope(it.title) { wanted.append((it.title, it.author)) }
        for b in mind.elsewhere ?? [] where !inCalliope(b.title) { wanted.append((b.title, b.author)) }
        for f in mind.finished ?? [] where !inCalliope(f.title) { wanted.append((f.title, f.author)) }
        let todo = wanted.filter { CoverFetcher.cached(title: $0.title, author: $0.author) == nil && !extraHas($0.title, $0.author) }
        guard !todo.isEmpty else { return }
        Task { [weak self] in
            let n = await CoverFetcher.shared.fetch(todo)
            if n > 0 { self?.coversFetched += 1 }
        }
    }


    func saveMindNow() { saveMind() }

    private func saveMind() {
        let m = mind, url = mindURL
        let cloud = cloud.flatMap { c in c.root.map { $0.appendingPathComponent("mind/\(c.deviceID).json") } }
        Task.detached(priority: .utility) {
            guard let d = try? JSONEncoder().encode(m) else { return }
            try? d.write(to: url, options: .atomic)
            if let cloud {
                try? FileManager.default.createDirectory(at: cloud.deletingLastPathComponent(), withIntermediateDirectories: true)
                try? d.write(to: cloud, options: .atomic)
            }
        }
    }

    /// Takes the other device's list when it changed more recently.
    func pullMind() {
        guard let root = cloud?.root else { return }
        let dir = root.appendingPathComponent("mind", isDirectory: true)
        let files = (try? FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil)) ?? []
        let lists = files.compactMap { (try? Data(contentsOf: $0)).flatMap { try? JSONDecoder().decode(MindList.self, from: $0) } }
        if let n = MindList.newest(lists), n.updated > mind.updated {
            mind = n
            if let d = try? JSONEncoder().encode(n) { try? d.write(to: mindURL, options: .atomic) }
        }
    }
}

// MARK: Removing and finishing from the Library

extension MindList {
    /// Books taken off the Library's Up next (kept here, synced; the reading plan's file is never edited).
    var hiddenKeys: Set<String> { Set((hidden ?? []).map { MindList.key(title: $0.title, author: "") }) }

    func isHidden(_ title: String) -> Bool { hiddenKeys.contains(MindList.key(title: title, author: "")) }

    func isFinishedElsewhere(_ title: String) -> Bool {
        (finished ?? []).contains { MindList.key(title: $0.title, author: "") == MindList.key(title: title, author: "") }
    }

    /// Marks a book that isn't in Calliope as finished: unpinned, off the Library, onto the Read shelf.
    mutating func finishElsewhere(title: String, author: String, on date: Date = .now, yearOnly: Bool = false, source: String? = nil) {
        unpin(title: title, now: date)
        if !isFinishedElsewhere(title) {
            finished = [FinishedElsewhere(title: title, author: author, finishedOn: date, yearOnly: yearOnly ? true : nil, source: source)] + (finished ?? [])
        }
        updated = date
    }

    /// Adds or updates a book being read elsewhere (matched by title); a finished one is left finished.
    mutating func readElsewhere(_ b: ReadingElsewhere, now: Date = .now) {
        guard !isFinishedElsewhere(b.title) else { return }
        let k = MindList.key(title: b.title, author: "")
        var list = (elsewhere ?? []).filter { MindList.key(title: $0.title, author: "") != k }
        list.append(b)
        elsewhere = list
        updated = now
    }

    /// Takes a book off the Library: unpinned, and hidden from Up next.
    mutating func hide(title: String, author: String, now: Date = .now) {
        let bare = MindList.key(title: title, author: "")
        pins.removeAll { MindList.key(title: $0.title, author: "") == bare }
        if !isHidden(title) { hidden = (hidden ?? []) + [MindPin(title: title, author: author)] }
        updated = now
    }
}

/// A book finished outside Calliope.
struct FinishedElsewhere: Codable, Equatable, Hashable, Sendable {
    var title: String
    var author: String
    var finishedOn: Date
    /// Only the year is known (finishedOn is then 1 January of it); never shown as a day.
    var yearOnly: Bool? = nil
    /// Where it was read, e.g. "Apple Books".
    var source: String? = nil
}

/// A book being read outside Calliope, as last told: how far through, where, and when that was recorded.
struct ReadingElsewhere: Codable, Equatable, Hashable, Sendable, Identifiable {
    var title: String
    var author: String
    /// 0…1.
    var progress: Double
    var source: String
    var recordedOn: Date
    var id: String { MindList.key(title: title, author: "") }
}

/// What a drag onto Remove or Finish did, so Undo can put it back.
struct LibraryUndo: Equatable {
    enum Kind: Equatable { case removedFromReadingNow, hidden, finished, finishedElsewhere }
    var kind: Kind
    var title: String
    var author: String
    var bookID: UUID?
    var priorMind: MindList
    var priorFinish: FinishMark?
    /// When it had last been taken off Reading now before this, if ever.
    var priorHidden: Date?

    var message: String { kind == .finished || kind == .finishedElsewhere ? "Completed \(title)" : "Not interested: \(title)" }
}

extension MindList {
    /// Unpins a book (without hiding it).
    mutating func unpin(title: String, now: Date = .now) {
        let bare = MindList.key(title: title, author: "")
        let before = pins.count
        pins.removeAll { MindList.key(title: $0.title, author: "") == bare }
        if pins.count != before { updated = now }
    }
}

extension AppModel {
    /// Remove from the Library. A book you're reading (the hero, or one in progress) comes off Reading now,
    /// with its place kept, and is unpinned; a book that's only coming up is unpinned and hidden from Up next
    /// here (the reading plan's own file is never edited).
    func removeFromLibrary(title: String, author: String, book: UUID?, reading: Bool) -> LibraryUndo {
        let prior = mind
        if let id = book, reading || PlaceSync.hasRealProgress(store.states[id]) {
            let priorHidden = store.states[id]?.hiddenFromNowAt
            hideFromReadingNow(id)
            // Off every part of the Library, not just Reading now: unpinned, and kept out of Up next too
            // (a book in progress can also be on the plan's Up next). Reading it again puts it back on Reading now.
            mind.hide(title: title, author: author)
            saveMindNow()
            return LibraryUndo(kind: .removedFromReadingNow, title: title, author: author, bookID: id, priorMind: prior, priorHidden: priorHidden)
        }
        mind.hide(title: title, author: author)
        saveMindNow()
        return LibraryUndo(kind: .hidden, title: title, author: author, bookID: book, priorMind: prior)
    }

    /// Finish from the Library: Mark as Finished (it moves to the Read shelf) and unpin it. A book that isn't
    /// in Calliope goes on the synced finished-elsewhere list, and from there into the book collection.
    func finishFromLibrary(title: String, author: String, book: UUID?) -> LibraryUndo {
        let prior = mind
        guard let book else {
            mind.finishElsewhere(title: title, author: author)
            saveMindNow()
            return LibraryUndo(kind: .finishedElsewhere, title: title, author: author, bookID: nil, priorMind: prior)
        }
        let mark = setFinished(book, true)
        mind.unpin(title: title)
        if mind != prior { saveMindNow() }
        return LibraryUndo(kind: .finished, title: title, author: author, bookID: book, priorMind: prior, priorFinish: mark)
    }

    /// Whether a pinned or up-next book belongs in the Library's covers: not taken off, not finished.
    func showsUpcoming(title: String, book: UUID?) -> Bool {
        !mind.isHidden(title) && !mind.isFinishedElsewhere(title) && !(book.map(isFinished) ?? false)
            && !mind.readingElsewhere.contains { MindList.key(title: $0.title, author: "") == MindList.key(title: title, author: "") }
    }

    /// Puts it all back as it was.
    func undo(_ u: LibraryUndo) {
        switch u.kind {
        case .removedFromReadingNow:
            // Back exactly as it was, in its old place: not touched, so it isn't made "most recent".
            if let id = u.bookID { var s = store.state(for: id); s.shownAgainAt = .now; store.setState(s, immediately: true, touch: false) }
        case .finished:
            if let id = u.bookID { restoreFinish(id, u.priorFinish) }
        case .hidden, .finishedElsewhere:
            break
        }
        if mind != u.priorMind {
            var m = u.priorMind
            m.updated = max(.now, mind.updated.addingTimeInterval(0.001))
            mind = m
            saveMindNow()
        }
    }
}
