import AVFoundation
import Foundation
import Observation
import SwiftUI

@MainActor @Observable
final class AppModel {
    let store: LibraryStore
    let player = PlaybackController()
    let importer: ImportCoordinator
    let catalog = CatalogDownloader()
    let chapterTimes: ChapterTimes
    private(set) var session: ReaderSession?
    /// The reading plan copied onto this phone, if there is one (see ReadingPlan.swift).
    private(set) var readingPlan: ReadingPlan?
    /// The book showing in the detail column. The session (and its audio) outlives leaving the reader.
    var selectedBook: UUID? {
        didSet { if let id = selectedBook, id != session?.book.id { open(id) } }
    }

    // MARK: sync

    /// iCloud sync between this device and your others.
    private(set) var cloud: CloudSync?
    /// Places on other devices worth offering rather than moving to silently, by book.
    var syncOffers: [UUID: OutsidePlace] = [:]
    /// Each book's most recent place on another device (shown in the Mac's Contents rail).
    var remotePlaces: [UUID: OutsidePlace] = [:]
    /// Where and when each book was last read on another device.
    private(set) var syncSeen: [UUID: (source: String, date: Date)] = [:]
    /// A one-line note after a place was taken from another device.
    var syncNote: String?

    /// Books kept in view at the top of the Library (see OnMyMind).
    var mind = MindList()
    /// A question asked from the Library's box, for the taste chat to pick up when it opens.
    var tasteQuestion: String?
    /// Ticks when real covers have been fetched for upcoming books.
    var coversFetched = 0

    /// This device's reading activity, once the app has created it.
    @ObservationIgnored weak var activity: ActivityStore?

    func startSync(activity: ActivityStore?, deviceName: String, platform: String, root: URL? = nil) {
        guard cloud == nil else { return }
        self.activity = activity
        let c = CloudSync(store: store, activity: activity, deviceName: deviceName, platform: platform, root: root)
        c.onMerge = { [weak self] results, seen in self?.applySync(results, seen); self?.checkFinishes(); self?.pullMind() }
        activity?.onFinishedSession = { [weak self] in self?.checkFinishes() }
        cloud = c
        c.start()
        checkFinishes()
        pullMind()
        checkText()
    }

    /// Takes places from other devices: furthest always raised; newer-and-not-behind adopted (unless that
    /// book is playing here, when it's offered instead); anything else offered.
    func applySync(_ results: [UUID: PlaceMerge.Result], _ seen: [UUID: (source: String, date: Date)]) {
        syncSeen = seen
        for (id, r) in results {
            guard store.book(id) != nil else { continue }
            if let l = r.latest { remotePlaces[id] = l }
            if r.furthest != nil || r.hiddenAt != nil || r.shownAt != nil || r.finish != nil {
                var s = store.state(for: id)
                if let f = r.furthest { s.furthest = f }
                if let h = r.hiddenAt { s.hiddenFromNowAt = h }
                if let a = r.shownAt { s.shownAgainAt = a }
                if let m = r.finish { s.finish = m }
                store.setState(s, immediately: false, touch: false)
            }
            // Follow the other device quietly: a newer place further on is taken with no badge or prompt. Never
            // under someone mid-read (or listening): it waits for the next time Calliope comes to the front.
            if let a = r.adopt {
                if readingNow(id) { pendingPlaces[id] = a } else { followQuietly(a) }
            }
            syncOffers[id] = nil
        }
    }

    /// Works out where each chapter starts in the audio for every book that doesn't have it yet, quietly in the
    /// background one book at a time, so every cover can say how long is left in its chapter.
    func warmChapterTimes() {
        let todo = store.books.filter { $0.hasAudio && $0.pdf != nil && chapterTimes.starts[$0.id] == nil }
        guard !todo.isEmpty else { return }
        let paths = store.paths
        let corrections = Dictionary(uniqueKeysWithValues: todo.map { ($0.id, store.state(for: $0.id).correction) })
        Task.detached(priority: .background) { [weak self] in
            for b in todo {
                let r = await ReaderSession.prepare(book: b, paths: paths)
                guard let text = r.text, let map = r.map, !text.isEmpty else { continue }
                let chapters = Chapters.build(doc: r.doc, text: text, flow: r.flow)
                let c = corrections[b.id] ?? SyncCorrection()
                let times = chapters.map { min(max(0, c.playback(fromSource: map.time(forWord: $0.firstWord))), b.totalDuration) }
                await MainActor.run { if !times.isEmpty { self?.chapterTimes.record(b.id, times) } }
            }
        }
    }

    /// Takes a book off Reading now (not out of the library). It comes back when it's read again.
    func hideFromReadingNow(_ id: UUID) {
        var s = store.state(for: id)
        s.hiddenFromNowAt = .now
        store.setState(s, immediately: true, touch: false)
    }

    /// Marks every book the finished rule caught (a session on any device that reached the end, or a
    /// furthest place at the very end) as finished, once, on the day it happened.
    func checkFinishes() {
        var finishedOn: [UUID: Date] = [:]
        for x in activity?.sessions ?? [] where x.finishedBook {
            guard let id = x.bookID else { continue }
            let d = x.finishedAt ?? x.end
            finishedOn[id] = min(finishedOn[id] ?? d, d)
        }
        for b in store.books {
            let s = store.states[b.id]
            guard s?.finish == nil else { continue }
            let on = finishedOn[b.id] ?? (PlaceSync.furthestFraction(s, book: b) >= Finish.threshold ? s?.updatedAt : nil)
            guard let on else { continue }
            var st = store.state(for: b.id)
            if Finish.auto(&st, on: on) { store.setState(st, immediately: true, touch: false) }
        }
    }

    var finishedBooks: [Book] {
        store.books.filter { Finish.isFinished(store.states[$0.id]) }
            .sorted { (store.states[$0.id]?.finish?.finishedOn ?? .distantPast) > (store.states[$1.id]?.finish?.finishedOn ?? .distantPast) }
    }

    func isFinished(_ id: UUID) -> Bool { Finish.isFinished(store.states[id]) }

    /// Mark as Finished / Not Finished. Returns the previous mark, for undo.
    @discardableResult
    func setFinished(_ id: UUID, _ finished: Bool, on date: Date? = nil) -> FinishMark? {
        var s = store.state(for: id)
        let before = s.finish
        Finish.mark(&s, finished: finished, on: date)
        store.setState(s, immediately: true, touch: false)
        return before
    }

    /// Puts a previous mark back (as a new decision, so it syncs).
    func restoreFinish(_ id: UUID, _ mark: FinishMark?) {
        var s = store.state(for: id)
        Finish.mark(&s, finished: mark?.finished ?? false, on: mark?.finishedOn)
        if let mark, mark.finished { s.finish?.finishedOn = mark.finishedOn }
        store.setState(s, immediately: true, touch: false)
    }

    /// The label under a cover: "94% · 12m/3h" (chapter and book left), "Finished 21 Dec", or "New".
    func coverLabel(_ b: Book) -> String {
        let s = store.states[b.id]
        if Finish.isFinished(s) {
            return s?.finish?.finishedOn.map { "Finished " + $0.formatted(.dateTime.day().month(.abbreviated)) } ?? "Finished"
        }
        let pct = PlaceSync.percentLabel(PlaceSync.furthestFraction(s, book: b))
        let left = PlaceSync.timeLeft(s, book: b, chapterStarts: chapterTimes.starts[b.id])
        guard let t = PlaceSync.leftLabel(chapter: left.chapter, book: left.book) else { return pct }
        return pct + " · " + t
    }

    /// Moves a book to a place from elsewhere (reading place, narrator, mode, speed), keeping this device's
    /// sync correction and recent places. An open copy is reopened so it can't save over it.
    /// Places from the other device waiting for the next activation (this book was being read when they came).
    var pendingPlaces: [UUID: ReadingState] = [:]
    /// Where each book was before a quiet move to the other device's place, for "Back to where I was".
    var placeBeforeSync: [UUID: ReadingState] = [:]

    /// This book is open and being read or listened to right now.
    func readingNow(_ id: UUID) -> Bool {
        guard let s = session, s.book.id == id else { return false }
        if s.state.wantsPlay { return true }
        // Just opened or brought to the front: not mid-read yet, so the other device's place can be taken.
        guard appActive, Date().timeIntervalSince(activatedAt) > 10 else { return false }
        return Date().timeIntervalSince(store.state(for: id).updatedAt) < 120
    }
    private var appActive = true
    private var activatedAt = Date()

    func followQuietly(_ place: ReadingState) {
        placeBeforeSync[place.bookID] = store.state(for: place.bookID)
        adoptPlace(place)
    }

    /// Calliope came to the front: take any place that waited.
    func applyPendingPlaces() {
        let waiting = pendingPlaces
        pendingPlaces = [:]
        for (_, p) in waiting { followQuietly(p) }
    }

    /// Back to where this device was before the last quiet move.
    func backToBeforeSync(_ id: UUID) {
        guard let before = placeBeforeSync.removeValue(forKey: id) else { return }
        adoptPlace(before)
    }

    func adoptPlace(_ place: ReadingState) {
        let id = place.bookID
        var s = store.state(for: id)
        s.reading = place.reading
        s.narratorTime = place.narratorTime
        s.mode = place.mode
        s.follow = true
        s.speed = place.speed
        let reopen = session?.book.id == id
        if reopen { closeSession() }
        store.setState(s, immediately: true)
        if reopen { selectedBook = nil; selectedBook = id }
    }

    /// Shown in the library while books dropped into Calliope's Files folder are being added.
    private(set) var inboxStatus: String?
    private var inboxRunning = false

    init(paths: AppPaths = .live) {
        store = LibraryStore(paths: paths)
        chapterTimes = ChapterTimes(paths: paths)
        readingPlan = ReadingPlan.load(from: ReadingPlan.fileURL(in: paths))
        importer = ImportCoordinator(paths: paths)
        #if os(iOS)
        catalog.backgroundCompletion = AppDelegate.pendingBackgroundCompletion
        #endif
        catalog.onBookReady = { [weak self] in Task { await self?.importInbox() } }
        store.onAdd = { [weak self] _ in self?.checkText() }
        loadMind()
        textChecksURL = paths.root.appendingPathComponent("text-check.json")
        textChecks = (try? Data(contentsOf: textChecksURL)).flatMap { try? JSONDecoder().decode([String: TextCheck].self, from: $0) } ?? [:]
        Task { await importInbox() }
    }

    /// The last text check of each book (keyed by book id), redone when its PDF or the checker changes.
    struct TextCheck: Codable, Sendable {
        var title: String
        var pdf: String
        var version: Int
        var quality: TextQuality
    }
    static let textCheckVersion = 2
    private(set) var textChecks: [String: TextCheck] = [:]
    @ObservationIgnored private var textChecksURL = URL(fileURLWithPath: "/dev/null")
    @ObservationIgnored private var checkingText = false

    /// Checks every book's reflowed text that hasn't been checked (on launch and after an import), in the
    /// background one at a time, and logs any book that scores badly. Text Check… on the Mac shows them.
    func checkText(force: Bool = false) {
        guard !checkingText else { return }
        let todo = store.books.filter { b in
            guard let sha = b.pdf?.sha256 else { return false }
            let c = textChecks[b.id.uuidString]
            return force || c?.pdf != sha || c?.version != Self.textCheckVersion
        }
        guard !todo.isEmpty else { return }
        checkingText = true
        let paths = store.paths, url = textChecksURL
        Task.detached(priority: .background) { [weak self] in
            var results: [(Book, TextQuality)] = []
            for b in todo {
                let r = await ReaderSession.prepare(book: b, paths: paths)
                guard let text = r.text, let flow = r.flow else { continue }
                let q = TextQuality.check(flow: flow, chapters: Chapters.build(doc: r.doc, text: text, flow: flow))
                if q.isBad { print("Calliope text check: \(b.title) — \(q.summary)") }
                results.append((b, q))
            }
            await MainActor.run {
                guard let self else { return }
                for (b, q) in results {
                    self.textChecks[b.id.uuidString] = TextCheck(title: b.title, pdf: b.pdf?.sha256 ?? "", version: Self.textCheckVersion, quality: q)
                }
                try? JSONEncoder().encode(self.textChecks).write(to: url, options: .atomic)
                self.checkingText = false
            }
        }
    }

    /// Books put in On My iPhone › Calliope (or copied there from the Mac) are added automatically:
    /// one folder per book holding its PDF, audio, optional .words.json, optional cover.jpg and an
    /// optional calliope.json with {"title", "author"}. Files are moved, not copied, so nothing is stored twice.
    func importInbox() async {
        guard !inboxRunning else { return }
        inboxRunning = true
        defer { inboxRunning = false; inboxStatus = nil }
        let fm = FileManager.default
        let docs = AppPaths.inboxRoot
        try? fm.createDirectory(at: docs, withIntermediateDirectories: true)
        let folders = ((try? fm.contentsOfDirectory(at: docs, includingPropertiesForKeys: [.isDirectoryKey])) ?? [])
            .filter { (try? $0.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true
                && $0.lastPathComponent != "Inbox" && !$0.lastPathComponent.hasSuffix(".part") }
        for folder in folders {
            let files = (try? fm.contentsOfDirectory(at: folder, includingPropertiesForKeys: [.contentModificationDateKey])) ?? []
            let media = files.filter { ImportCoordinator.role(of: $0) != nil && $0.lastPathComponent != "calliope.json" }
            guard media.contains(where: { ImportCoordinator.role(of: $0) != .alignment }) else { continue }
            // Still arriving? Leave it for the next launch or foreground.
            let newest = files.compactMap { try? $0.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate }.max() ?? .distantPast
            if newest > Date().addingTimeInterval(-20) {
                // Just arrived: look again once it has settled.
                Task { [weak self] in try? await Task.sleep(for: .seconds(25)); await self?.importInbox() }
                continue
            }
            // A half-copied audiobook is shorter than its transcript says. Leave it until it's whole.
            if await Self.audioLooksIncomplete(media) { continue }
            let name = Self.folderMeta(folder).title
            inboxStatus = "Adding \(name)…"
            do {
                _ = try await importBookFolder(folder, move: true)
                try? fm.removeItem(at: folder)
            } catch {
                inboxStatus = "“\(name)” couldn’t be added: \(error.localizedDescription)"
                try? await Task.sleep(for: .seconds(4))
            }
        }
    }

    enum FolderImportResult: Sendable { case added(Book), alreadyInLibrary(String), noMedia }

    /// One book folder (PDF, audio, optional .words.json, cover.jpg, calliope.json) becomes one book.
    /// `move` is for Calliope's own inbox; anything the person chose is copied and left where it was.
    @discardableResult
    func importBookFolder(_ folder: URL, move: Bool) async throws -> FolderImportResult {
        let fm = FileManager.default
        let files = (try? fm.contentsOfDirectory(at: folder, includingPropertiesForKeys: [.isDirectoryKey])) ?? []
        let media = files.filter {
            (try? $0.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) != true
                && ImportCoordinator.role(of: $0) != nil && $0.lastPathComponent != "calliope.json"
        }
        guard media.contains(where: { ImportCoordinator.role(of: $0) != .alignment }) else { return .noMedia }
        let meta = Self.folderMeta(folder)
        if !move, let existing = store.books.first(where: { ReadingPlan.normalize($0.title) == ReadingPlan.normalize(meta.title) && $0.hasAudio }) {
            return .alreadyInLibrary(existing.title)
        }
        var d = try await importer.stage(media, move: move) { _ in }
        if !move, let dup = store.duplicate(ofHashes: Set(([d.pdf].compactMap { $0 } + d.audio).map(\.sha256))) {
            importer.discard(d)
            return .alreadyInLibrary(dup.title)
        }
        d.title = meta.title
        if let a = meta.author { d.author = a }
        let book = try importer.commit(d)
        store.add(book)
        replaceShorterCopies(of: book)
        let cover = folder.appendingPathComponent("cover.jpg")
        if fm.fileExists(atPath: cover.path) {
            try? fm.createDirectory(at: CoverStore.url(for: book.id).deletingLastPathComponent(), withIntermediateDirectories: true)
            try? fm.copyItem(at: cover, to: CoverStore.url(for: book.id))
        }
        return .added(book)
    }

    /// Imports chosen folders, copying: a folder holding a book is one book; a folder of book folders is all of them.
    /// Returns one line per book for the person to read.
    func importFolders(_ urls: [URL]) async -> [String] {
        let fm = FileManager.default
        var books: [URL] = []
        for u in urls {
            let scoped = u.startAccessingSecurityScopedResource()
            defer { if scoped { u.stopAccessingSecurityScopedResource() } }
            let kids = (try? fm.contentsOfDirectory(at: u, includingPropertiesForKeys: [.isDirectoryKey], options: .skipsHiddenFiles)) ?? []
            if kids.contains(where: { ImportCoordinator.role(of: $0) == .pdf || ImportCoordinator.role(of: $0) == .audio }) {
                books.append(u)
            } else {
                books += kids.filter { (try? $0.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true }
                    .sorted { $0.lastPathComponent < $1.lastPathComponent }
            }
        }
        var report: [String] = []
        for f in books {
            let name = Self.folderMeta(f).title
            inboxStatus = "Adding \(name)…"
            do {
                switch try await importBookFolder(f, move: false) {
                case .added(let b): report.append("Added \(b.title)")
                case .alreadyInLibrary(let t): report.append("\(t) is already in your library")
                case .noMedia: report.append("\(f.lastPathComponent): no PDF or audio inside")
                }
            } catch {
                report.append("\(name) couldn’t be added: \(error.localizedDescription)")
            }
        }
        inboxStatus = nil
        cancelRedundantDownloads()
        return report
    }

    /// A hosted book that is now in the library needn't keep downloading.
    func cancelRedundantDownloads() {
        let offered = Set(downloadableBooks.map(\.slug))
        for c in catalog.books where catalog.status[c.slug] != nil && !offered.contains(c.slug) {
            catalog.cancel(c)
            try? FileManager.default.removeItem(at: CatalogDownloader.partDir(c))
        }
    }

    /// Title and author from the folder's calliope.json, else from a books.json beside the folder's parent
    /// (the web reader's list), else from the folder name.
    nonisolated static func folderMeta(_ folder: URL) -> (title: String, author: String?) {
        struct Meta: Decodable { var title: String?; var author: String?; var pdf: String? }
        if let m = (try? Data(contentsOf: folder.appendingPathComponent("calliope.json"))).flatMap({ try? JSONDecoder().decode(Meta.self, from: $0) }),
           let t = m.title { return (t, m.author) }
        var dir = folder.deletingLastPathComponent()
        for _ in 0..<2 {
            let list = dir.appendingPathComponent("books.json")
            if let all = (try? Data(contentsOf: list)).flatMap({ try? JSONDecoder().decode([Meta].self, from: $0) }),
               let m = all.first(where: { ($0.pdf as NSString?)?.deletingLastPathComponent.hasSuffix("/" + folder.lastPathComponent) == true }),
               let t = m.title { return (t, m.author) }
            dir = dir.deletingLastPathComponent()
        }
        return (ImportCoordinator.titleFromFilename(folder.lastPathComponent), nil)
    }

    /// Opening always restores a paused session; a newer open cancels an older one.
    func open(_ id: UUID) {
        guard let book = store.book(id) else { return }
        if session?.book.id == id { return }
        session?.close()
        let s = ReaderSession(book: book, store: store, player: player)
        session = s
        s.load { [weak self, weak s] in self?.session === s && s != nil }
    }

    /// An earlier, cut-short copy of the same book is replaced, keeping its places.
    private func replaceShorterCopies(of book: Book) {
        for old in store.books where old.id != book.id && old.title == book.title && old.totalDuration < book.totalDuration * 0.97 {
            var s = store.state(for: old.id)
            s.bookID = book.id
            store.setState(s, immediately: true)
            remove(old.id)
        }
    }

    nonisolated static func audioLooksIncomplete(_ files: [URL]) async -> Bool {
        guard let words = files.first(where: { ImportCoordinator.role(of: $0) == .alignment }),
              let data = try? Data(contentsOf: words),
              let t = try? TranscriptValidator.decode(data), let declared = t.files?.reduce(0, { $0 + $1.duration }), declared > 0
        else { return false }
        var actual = 0.0
        for a in files where ImportCoordinator.role(of: a) == .audio {
            actual += (try? await AVURLAsset(url: a).load(.duration).seconds) ?? 0
        }
        return actual < declared * 0.97
    }

    /// Hosted books still worth offering: not in the library, or only as a cut-short copy.
    var downloadableBooks: [CatalogBook] {
        catalog.books.filter { c in
            !store.books.contains { $0.title == c.title && $0.hasAudio && $0.pdf != nil && $0.totalDuration >= (c.duration ?? 0) * 0.97 }
        }
    }

    func closeSession() {
        session?.close()
        session = nil
    }

    func remove(_ id: UUID) {
        if session?.book.id == id { closeSession() }
        if selectedBook == id { selectedBook = nil }
        try? FileManager.default.removeItem(at: CoverStore.url(for: id))
        store.remove(id)
    }

    func sceneChanged(_ phase: ScenePhase) {
        appActive = phase == .active
        guard phase != .active else {
            activatedAt = .now
            applyPendingPlaces()
            readingPlan = ReadingPlan.load(from: ReadingPlan.fileURL(in: store.paths))
            Task { await importInbox() }
            cloud?.pull()
            return
        }
        session?.save(now: true)
        Task { await store.flush() }
        cloud?.publishNow()
    }
}
