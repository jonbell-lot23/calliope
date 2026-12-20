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
    private(set) var session: ReaderSession?
    /// The reading plan copied onto this phone, if there is one (see ReadingPlan.swift).
    private(set) var readingPlan: ReadingPlan?
    /// The book showing in the detail column. The session (and its audio) outlives leaving the reader.
    var selectedBook: UUID? {
        didSet { if let id = selectedBook, id != session?.book.id { open(id) } }
    }

    /// Shown in the library while books dropped into Calliope's Files folder are being added.
    private(set) var inboxStatus: String?
    private var inboxRunning = false

    init(paths: AppPaths = .live) {
        store = LibraryStore(paths: paths)
        readingPlan = ReadingPlan.load(from: ReadingPlan.fileURL(in: paths))
        importer = ImportCoordinator(paths: paths)
        #if os(iOS)
        catalog.backgroundCompletion = AppDelegate.pendingBackgroundCompletion
        #endif
        catalog.onBookReady = { [weak self] in Task { await self?.importInbox() } }
        Task { await importInbox() }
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
            struct Meta: Decodable { var title: String?; var author: String? }
            let meta = (try? Data(contentsOf: folder.appendingPathComponent("calliope.json"))).flatMap { try? JSONDecoder().decode(Meta.self, from: $0) }
            let name = meta?.title ?? ImportCoordinator.titleFromFilename(folder.lastPathComponent)
            inboxStatus = "Adding \(name)…"
            do {
                var d = try await importer.stage(media, move: true) { _ in }
                d.title = name
                if let a = meta?.author { d.author = a }
                let book = try importer.commit(d)
                store.add(book)
                replaceShorterCopies(of: book)
                let cover = folder.appendingPathComponent("cover.jpg")
                if fm.fileExists(atPath: cover.path) {
                    try? fm.createDirectory(at: CoverStore.url(for: book.id).deletingLastPathComponent(), withIntermediateDirectories: true)
                    try? fm.copyItem(at: cover, to: CoverStore.url(for: book.id))
                }
                try? fm.removeItem(at: folder)
            } catch {
                inboxStatus = "“\(name)” couldn’t be added: \(error.localizedDescription)"
                try? await Task.sleep(for: .seconds(4))
            }
        }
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
        guard phase != .active else {
            readingPlan = ReadingPlan.load(from: ReadingPlan.fileURL(in: store.paths))
            Task { await importInbox() }
            return
        }
        session?.save(now: true)
        Task { await store.flush() }
    }
}
