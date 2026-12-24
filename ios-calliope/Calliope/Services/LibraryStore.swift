import Foundation
import Observation

/// App-owned folders. Source media lives in Application Support and is never treated as cache.
extension AppPaths {
    /// DEBUG only: CALLIOPE_ROOT points Calliope at a copy of a library; nothing syncs or writes outside it.
    static var sandboxRoot: String? {
        #if DEBUG
        ProcessInfo.processInfo.environment["CALLIOPE_ROOT"]
        #else
        nil
        #endif
    }
}

struct AppPaths: Sendable {
    let root: URL
    var books: URL { root.appendingPathComponent("Books", isDirectory: true) }
    var staging: URL { root.appendingPathComponent("Staging", isDirectory: true) }
    var trash: URL { root.appendingPathComponent("Recently Removed", isDirectory: true) }
    var libraryFile: URL { root.appendingPathComponent("library.json") }
    func folder(for id: UUID) -> URL { books.appendingPathComponent(id.uuidString, isDirectory: true) }
    func url(for asset: Asset, in book: UUID) -> URL { folder(for: book).appendingPathComponent(asset.relativePath) }

    static var live: AppPaths {
        #if DEBUG
        // A copy of a library to look at (screenshots, checks) without touching the real one.
        if let r = sandboxRoot { return AppPaths(root: URL(fileURLWithPath: r, isDirectory: true)) }
        #endif
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        return AppPaths(root: base.appendingPathComponent("Calliope", isDirectory: true))
    }

    func prepare() throws {
        let fm = FileManager.default
        for d in [root, books, staging, trash] {
            #if os(iOS)
            try fm.createDirectory(at: d, withIntermediateDirectories: true,
                                   attributes: [.protectionKey: FileProtectionType.completeUntilFirstUserAuthentication])
            #else
            try fm.createDirectory(at: d, withIntermediateDirectories: true)
            #endif
        }
    }
}

struct LibraryFile: Codable, Sendable {
    var version = 1
    var books: [Book] = []
    var states: [UUID: ReadingState] = [:]
    var lastQuery = ""
}

/// Serializes writes and drops any that are older than one already written.
actor LibraryWriter {
    private let url: URL
    private var written = -1
    init(url: URL) { self.url = url }

    func write(_ file: LibraryFile, revision: Int) throws {
        guard revision > written else { return }
        let enc = JSONEncoder()
        enc.dateEncodingStrategy = .iso8601
        let data = try enc.encode(file)
        #if os(iOS)
        try data.write(to: url, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
        #else
        try data.write(to: url, options: [.atomic])
        #endif
        written = revision
    }
}

@MainActor @Observable
final class LibraryStore {
    let paths: AppPaths
    private(set) var books: [Book] = []
    private(set) var states: [UUID: ReadingState] = [:]
    var lastQuery = "" { didSet { if oldValue != lastQuery { scheduleSave() } } }
    var loadError: String?

    @ObservationIgnored private var revision = 0
    @ObservationIgnored private let writer: LibraryWriter
    @ObservationIgnored private var pending: Task<Void, Never>?
    /// Called after every save, so places can be published to other devices.
    @ObservationIgnored var onSave: (() -> Void)?
    /// Called when a book is added (an import), so its text can be checked.
    @ObservationIgnored var onAdd: ((Book) -> Void)?

    init(paths: AppPaths) {
        self.paths = paths
        writer = LibraryWriter(url: paths.libraryFile)
        do { try paths.prepare() } catch { loadError = error.localizedDescription }
        load()
        recover()
    }

    private func load() {
        guard let data = try? Data(contentsOf: paths.libraryFile) else { return }
        let dec = JSONDecoder()
        dec.dateDecodingStrategy = .iso8601
        do {
            let f = try dec.decode(LibraryFile.self, from: data)
            books = f.books; states = f.states; lastQuery = f.lastQuery
        } catch {
            // Keep the unreadable file for diagnosis rather than overwriting progress.
            let keep = paths.root.appendingPathComponent("library-unreadable-\(Int(Date().timeIntervalSince1970)).json")
            try? FileManager.default.copyItem(at: paths.libraryFile, to: keep)
            loadError = "Your library file couldn’t be read. A copy was kept."
        }
    }

    /// Import journal recovery: staged imports never committed are removed; a committed folder whose
    /// metadata save didn't land is restored from the manifest written before the move.
    private func recover() {
        let fm = FileManager.default
        for d in (try? fm.contentsOfDirectory(at: paths.staging, includingPropertiesForKeys: nil)) ?? [] {
            try? fm.removeItem(at: d)
        }
        let known = Set(books.map(\.id))
        var changed = false
        for d in (try? fm.contentsOfDirectory(at: paths.books, includingPropertiesForKeys: nil)) ?? [] {
            guard let id = UUID(uuidString: d.lastPathComponent), !known.contains(id) else { continue }
            let manifest = d.appendingPathComponent(ImportCoordinator.manifestName)
            if let data = try? Data(contentsOf: manifest),
               let book = try? JSONDecoder.iso.decode(Book.self, from: data), book.id == id {
                books.append(book); changed = true
            } else {
                try? fm.removeItem(at: d)
            }
        }
        // Removed books are recoverable for a week.
        for d in (try? fm.contentsOfDirectory(at: paths.trash, includingPropertiesForKeys: [.contentModificationDateKey])) ?? [] {
            let date = (try? d.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate ?? .now
            if date < Date().addingTimeInterval(-7 * 86400) { try? fm.removeItem(at: d) }
        }
        if changed { scheduleSave() }
    }

    /// A book you've never opened starts at the speed you last listened at elsewhere, not 1x —
    /// you set your speed once and it sticks, instead of redoing it for every new book.
    func state(for id: UUID) -> ReadingState {
        if let s = states[id] { return s }
        var s = ReadingState(bookID: id)
        if let last = states.values.max(by: { $0.updatedAt < $1.updatedAt }) { s.speed = last.speed }
        return s
    }

    func book(_ id: UUID) -> Book? { books.first { $0.id == id } }

    func add(_ book: Book) {
        books.append(book)
        saveNow()
        onAdd?(book)
    }

    func update(_ book: Book) {
        guard let i = books.firstIndex(where: { $0.id == book.id }) else { return }
        books[i] = book
        scheduleSave()
    }

    func markOpened(_ id: UUID) {
        guard let i = books.firstIndex(where: { $0.id == id }) else { return }
        books[i].lastOpenedAt = .now
        scheduleSave()
    }

    /// `touch: false` keeps the place's own date: for changes that aren't you reading (a furthest place
    /// arriving from another device), so this device doesn't look as if it read just now.
    /// Per book, the last place reached by reading, so jumps don't move Furthest.
    @ObservationIgnored private var sustained: [UUID: SustainedReading] = [:]

    func setState(_ s: ReadingState, immediately: Bool, touch: Bool = true) {
        var s = s
        // Whatever this save says, the furthest place never goes back; a furthest place passed in (from
        // another device) can only raise it.
        let incoming = s.furthest
        s.furthest = states[s.bookID]?.furthest ?? incoming
        if let incoming { var o = ReadingState(bookID: s.bookID); o.furthest = incoming; s.raiseFurthest(with: o) }
        // This device's own reading raises it only when read, not when jumped to (see SustainedReading).
        var gate = sustained[s.bookID] ?? SustainedReading(trusted: states[s.bookID]?.reading.word ?? s.reading.word)
        let readTo = touch ? gate.observe(s.reading.word, at: .now) : nil
        sustained[s.bookID] = gate
        var counted = s
        if readTo == nil { counted.reading = s.furthest?.reading ?? .start }
        counted.raiseFurthest()
        s.furthest = counted.furthest
        // An open book saves its own copy of the state, which can predate a change made from the library or
        // another device: the newest "taken off Reading now" and finish decision always survive.
        if let old = states[s.bookID] {
            s.hiddenFromNowAt = [old.hiddenFromNowAt, s.hiddenFromNowAt].compactMap { $0 }.max()
            s.shownAgainAt = [old.shownAgainAt, s.shownAgainAt].compactMap { $0 }.max()
            s.finish = Finish.newer(old.finish, s.finish)
        }
        if touch { s.updatedAt = .now } else { s.updatedAt = states[s.bookID]?.updatedAt ?? s.updatedAt }
        s.revision = (states[s.bookID]?.revision ?? 0) + 1
        states[s.bookID] = s
        immediately ? saveNow() : scheduleSave()
    }

    /// Moves the book's files to Recently Removed (kept seven days). Never touches the original in Files.
    func remove(_ id: UUID) {
        let fm = FileManager.default
        let src = paths.folder(for: id)
        if fm.fileExists(atPath: src.path) {
            try? fm.moveItem(at: src, to: paths.trash.appendingPathComponent(id.uuidString))
            try? fm.setAttributes([.modificationDate: Date()], ofItemAtPath: paths.trash.appendingPathComponent(id.uuidString).path)
        }
        books.removeAll { $0.id == id }
        states[id] = nil
        saveNow()
    }

    func isAvailable(_ book: Book) -> Bool {
        book.allAssets.allSatisfy { FileManager.default.fileExists(atPath: paths.url(for: $0, in: book.id).path) }
    }

    func duplicate(ofHashes hashes: Set<String>) -> Book? {
        books.first { b in !hashes.isDisjoint(with: b.allAssets.filter { $0.role != .alignment }.map(\.sha256)) }
    }

    // MARK: saving

    private func snapshot() -> LibraryFile { LibraryFile(books: books, states: states, lastQuery: lastQuery) }

    func saveNow() {
        pending?.cancel(); pending = nil
        revision += 1
        let file = snapshot(), rev = revision, writer = writer
        Task.detached(priority: .userInitiated) { try? await writer.write(file, revision: rev) }
        onSave?()
    }

    func scheduleSave() {
        pending?.cancel()
        pending = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(600))
            guard !Task.isCancelled else { return }
            self?.saveNow()
        }
    }

    /// Synchronous flush for scene transitions.
    func flush() async {
        pending?.cancel(); pending = nil
        revision += 1
        try? await writer.write(snapshot(), revision: revision)
    }
}

extension JSONDecoder {
    static var iso: JSONDecoder { let d = JSONDecoder(); d.dateDecodingStrategy = .iso8601; return d }
}
extension JSONEncoder {
    static var iso: JSONEncoder { let e = JSONEncoder(); e.dateEncodingStrategy = .iso8601; e.outputFormatting = .prettyPrinted; return e }
}
