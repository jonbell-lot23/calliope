import Foundation
import Observation
import PDFKit

/// One open book. Main-actor coordinator for visible state and playback commands;
/// every change goes through `SessionState.reduce` so the state contract holds everywhere.
@MainActor @Observable
final class ReaderSession: Identifiable {
    struct ScrollRequest: Equatable { var id = UUID(); var word: Int; var animated: Bool }

    nonisolated let id = UUID()
    let book: Book
    private(set) var state: SessionState
    private(set) var isLoading = true
    private(set) var loadError: String?
    private(set) var doc: PDFDocument?
    private(set) var text: BookText?
    private(set) var flow: FlowText?
    private(set) var map: AlignmentMap?
    private(set) var alignmentWarnings: [String] = []
    private(set) var correction: SyncCorrection
    private(set) var narratorWord: Int?
    private(set) var scrollRequest: ScrollRequest?
    private(set) var cover: PlatformImage?
    private(set) var speed: Double
    private(set) var recent: [RecentPlace]
    private(set) var sleepDeadline: Date?
    var syncMessage: String?

    let player: PlaybackController
    @ObservationIgnored private let store: LibraryStore
    @ObservationIgnored private var lastCheckpoint = Date.distantPast
    @ObservationIgnored private var sleepTimer: Timer?
    @ObservationIgnored private var loadTask: Task<Void, Never>?

    var quality: AlignmentQuality {
        guard book.hasAudio else { return .unavailable }
        return map?.quality ?? .estimated
    }
    var hasText: Bool { !(text?.isEmpty ?? true) }

    init(book: Book, store: LibraryStore, player: PlaybackController) {
        self.book = book
        self.store = store
        self.player = player
        let saved = store.state(for: book.id)
        correction = saved.correction
        speed = saved.speed
        recent = saved.recent
        state = SessionState(restoring: saved, hasAudio: book.hasAudio, hasText: book.pdf != nil)
    }

    // MARK: opening

    /// Loads off the main actor; `isCurrent` lets a newer open win so a stale load can't play or save.
    func load(isCurrent: @escaping @MainActor () -> Bool) {
        let paths = store.paths, book = book
        loadTask = Task { [weak self] in
            let result = await Task.detached(priority: .userInitiated) { () -> LoadResult in
                await ReaderSession.prepare(book: book, paths: paths)
            }.value
            guard let self, isCurrent(), !Task.isCancelled else { return }
            self.install(result)
        }
    }

    func cancelLoad() { loadTask?.cancel() }

    struct LoadResult: @unchecked Sendable {
        var doc: PDFDocument?
        var text: BookText?
        var flow: FlowText?
        var map: AlignmentMap?
        var warnings: [String] = []
        var cover: PlatformImage?
        var error: String?
    }

    nonisolated static func prepare(book: Book, paths: AppPaths) async -> LoadResult {
        var r = LoadResult()
        let fm = FileManager.default
        if let pdf = book.pdf {
            let url = paths.url(for: pdf, in: book.id)
            guard fm.fileExists(atPath: url.path), let doc = PDFDocument(url: url) else {
                r.error = "The PDF for this book is missing. Your place is safe; re-import the PDF from Details."
                return r
            }
            r.doc = doc
            r.text = BookText.extract(from: doc, isCancelled: { Task.isCancelled })
            if let t = r.text, !t.isEmpty { r.flow = FlowText.build(text: t, doc: doc, isCancelled: { Task.isCancelled }) }
            r.cover = CoverStore.cover(for: book, doc: doc, paths: paths)
        }
        for a in book.audio where !fm.fileExists(atPath: paths.url(for: a, in: book.id).path) {
            r.error = "The audio file “\(a.originalFilename)” is missing. Your place is safe."
            return r
        }
        if let text = r.text, !text.isEmpty, book.hasAudio {
            if let a = book.alignment, let data = try? Data(contentsOf: paths.url(for: a, in: book.id)),
               let t = try? TranscriptValidator.decode(data) {
                let v = TranscriptValidator.validate(t, actualDuration: book.totalDuration)
                r.warnings = v.warnings
                r.map = AlignmentMap(bookNorms: text.norms, transcript: v.words, duration: book.totalDuration)
            } else {
                r.map = AlignmentMap(anchors: [], wordCount: text.words.count, duration: book.totalDuration)
            }
        }
        return r
    }

    private func install(_ r: LoadResult) {
        doc = r.doc; text = r.text; flow = r.flow; map = r.map; cover = r.cover
        alignmentWarnings = r.warnings
        loadError = r.error
        state.hasText = hasText
        if !hasText, state.mode != .listen, book.hasAudio { state.mode = .listen }
        isLoading = false
        guard r.error == nil else { return }
        // Read on (here or on the other device) since the audio last played: Listen opens at the reading
        // place, not back where the narrator stopped.
        if state.mode != .read, let text, !text.isEmpty, let map {
            let r = text.resolve(state.reading)
            let n = map.word(forTime: correction.source(fromPlayback: state.narratorTime)) ?? 0
            if r > n + 30, let t = time(forWord: text.sentenceStart(atOrBefore: r)) { state.narratorTime = t }
        }
        if book.hasAudio {
            let urls = book.audio.map { store.paths.url(for: $0, in: book.id) }
            player.load(urls: urls, durations: book.audio.map { $0.duration ?? 0 }, at: state.narratorTime,
                        rate: Float(speed), title: book.title, author: book.author, artwork: cover)
            wirePlayer()
        }
        updateNarratorWord()
        if let text {
            let found = text.resolveWithSource(state.reading)
            let w = found.word
            RestoreLog.record(.init(date: .now, book: book.title, savedWord: state.reading.word, savedPage: state.reading.page,
                                    openedWord: w, source: found.source.rawValue, savedAt: store.states[book.id]?.updatedAt))
            if state.mode == .both, state.follow, let n = narratorWord { scrollRequest = .init(word: n, animated: false) }
            else { scrollRequest = .init(word: w, animated: false) }
        }
        store.markOpened(book.id)
    }

    func wirePlayer() {
        player.onCommand = { [weak self] c in self?.remote(c) }
        player.onSystemPause = { [weak self] in self?.send(.systemPaused) }
        player.onTick = { [weak self] t in self?.tick(t) }
    }

    /// Called when another book replaces this one.
    func close() {
        cancelLoad()
        if player.isLoaded { state.narratorTime = player.time }
        send(.pause)
        save(now: true)
        cancelSleep()
        player.onCommand = nil; player.onSystemPause = nil; player.onTick = nil
        player.unload()
    }

    // MARK: actions

    func send(_ action: ReaderAction) {
        // A timer that ran out while nothing was ticking (paused, app suspended) is disarmed here,
        // and the Play that noticed it still plays: it's a new request, not the one the timer ended.
        // Only a toggle aimed at audio the timer has just stopped is absorbed, so it can't restart it.
        let wasPlaying = state.wantsPlay
        if sleepExpired(), wasPlaying, action == .togglePlay { return }
        if player.isLoaded, !player.isSeeking { state.narratorTime = player.time }
        if action == .selectMode(.read), let n = narratorWord, let text {
            state.catchUpReading(toNarrator: text.anchor(for: n), narratorWord: n, readingWord: text.resolve(state.reading))
        }
        if state.startsAudioFromReading(action) { startAudioAtReading() }
        let fx = state.reduce(action)
        for e in fx { apply(e) }
    }

    /// Listen picks up where you were reading: the start of the sentence at the top of the page, not
    /// wherever the narrator last stopped.
    private func startAudioAtReading() {
        guard let text, !text.isEmpty else { return }
        let w = text.sentenceStart(atOrBefore: text.resolve(state.reading))
        if let n = narratorWord, abs(n - w) < 3 { return } // already there
        guard let t = time(forWord: w) else { return }
        state.narratorTime = t
        if player.isLoaded { player.seek(to: t, thenPlay: false) }
        updateNarratorWord(at: t)
    }

    private func apply(_ e: ReaderEffect) {
        switch e {
        case .pause: player.pause()
        case .play: player.play()
        case .seek(let t, let thenPlay): player.seek(to: t, thenPlay: thenPlay); updateNarratorWord(at: t)
        case .showReading(let a): if let text { scrollRequest = .init(word: text.resolve(a), animated: true) }
        case .showNarrator: if let n = narratorWord { scrollRequest = .init(word: n, animated: true) }
        case .saveNow: save(now: true)
        case .saveSoon: save(now: false)
        case .remember(let kind):
            recent.insert(RecentPlace(kind: kind, anchor: state.reading, narratorTime: state.narratorTime), at: 0)
            if recent.count > 10 { recent.removeLast(recent.count - 10) }
        }
    }

    private func remote(_ c: RemoteCommand) {
        switch c {
        case .play: send(.play)
        case .pause: send(.pause)
        case .toggle: send(.togglePlay)
        case .skip(let d): skip(d)
        case .seek(let t): seek(to: t)
        case .rate(let r): setSpeed(r)
        }
    }

    func skip(_ d: Double) { seek(to: player.time + d) }

    /// Explicit narrator moves (scrubber, skips, go-to-time). Keeps play state.
    func seek(to t: Double) {
        guard player.isLoaded else { return }
        let t = min(max(0, t), player.duration)
        state.narratorTime = t
        player.seek(to: t, thenPlay: state.wantsPlay)
        updateNarratorWord(at: t)
        if state.follow, state.mode == .both, let n = narratorWord { scrollRequest = .init(word: n, animated: true) }
        save(now: false)
    }

    func goToTime(_ t: Double) {
        seek(to: t)
        apply(.remember(.skip))
    }

    /// Goes straight to a place chosen from Contents, search or Listen: no preview card to confirm. The place
    /// you left is kept for one step back (⌘Z on the Mac).
    func preview(word: Int) {
        guard let text else { return }
        backPlace = state.reading
        send(.preview(text.anchor(for: word)))
        if state.mode == .listen, book.hasAudio { listenHere() } else { send(.readHere) }
    }

    /// Where you were before the last jump, for one step back.
    var backPlace: TextAnchor?

    func goBack() {
        guard let b = backPlace, let text else { return }
        backPlace = nil
        send(.preview(b))
        send(.readHere)
        _ = text
    }

    func listenHere() {
        guard let p = state.preview, let t = time(forWord: text?.resolve(p) ?? 0) else { return }
        send(.listenHere(time: t))
        updateNarratorWord(at: t)
    }

    func userScrolled(toWord w: Int) {
        guard let text else { return }
        send(.userScrolled(text.anchor(for: w)))
    }

    /// Snapped to the menu's steps, so a rate from a headset, CarPlay or an older save always shows
    /// as a ticked choice in the speed menu instead of leaving it with nothing selected.
    func setSpeed(_ requested: Double) {
        guard requested.isFinite, requested > 0 else { return }
        let s = availablePlaybackRates.min { abs($0 - requested) < abs($1 - requested) } ?? 1
        speed = s
        player.setRate(Float(s))
        save(now: true)
    }

    // MARK: alignment

    func time(forWord w: Int) -> Double? {
        guard let map, player.isLoaded || book.hasAudio else { return nil }
        let t = correction.playback(fromSource: map.time(forWord: w))
        return min(max(0, t), book.totalDuration)
    }

    /// The word the narrator is on at a playback time, when the book is aligned.
    func word(atTime t: Double) -> Int? {
        map?.word(forTime: correction.source(fromPlayback: t))
    }

    private func updateNarratorWord(at t: Double? = nil) {
        guard let map else { narratorWord = nil; return }
        narratorWord = map.word(forTime: correction.source(fromPlayback: t ?? liveNarratorTime))
    }

    /// Fix sync: the narrator is on the previewed word right now.
    func alignPreviewToNarrator() {
        guard let p = state.preview, let map, let text else { return }
        let w = text.resolve(p)
        guard let c = SyncCorrection.align(word: w, sourceTime: map.time(forWord: w), audioTime: player.time, duration: player.duration) else {
            syncMessage = "That correction would put the narrator outside the audio."
            return
        }
        correction = c
        send(.dismissPreview)
        updateNarratorWord()
        syncMessage = "Sync adjusted by \(String(format: "%+.1f", c.offset)) s."
        save(now: true)
    }

    func resetCorrection() {
        correction = SyncCorrection()
        updateNarratorWord()
        save(now: true)
    }

    // MARK: ticks, saving

    /// Runs ten times a second while playing, and deliberately leaves `state` alone. `state` is one
    /// observed value, so writing any field of it redraws every view that reads any other field (the
    /// toolbar, the mode picker, the transport bar with its speed menu) ten times a second, and a Menu
    /// redrawn that often drops the tap that opens it. That is why changing speed needed a pause first.
    /// The narrator's time reaches `state` whenever something acts on it (`send`, `seek`) and every save
    /// reads the player directly.
    private func tick(_ t: Double) {
        if sleepExpired() { return }
        updateNarratorWord(at: t)
        if Date().timeIntervalSince(lastCheckpoint) >= 5 { save(now: false) }
    }

    /// The narrator's place now: the player's while it holds this book, else the saved one.
    private var liveNarratorTime: Double { player.isLoaded ? player.time : state.narratorTime }

    func save(now: Bool) {
        guard !isLoading, loadError == nil else { return } // a failed or unfinished open never writes progress
        lastCheckpoint = .now
        var s = store.state(for: book.id)
        let before = s
        s.reading = state.reading
        s.narratorTime = liveNarratorTime
        s.mode = state.mode
        s.follow = state.follow
        s.speed = speed
        s.correction = correction
        s.recent = recent
        // Only a real move (place, narrator, mode) makes the book "just read". Merely opening it, as launch
        // does, mustn't, or a book you took off Reading now would come straight back.
        let moved = s.reading != before.reading || abs(s.narratorTime - before.narratorTime) > 0.5 || s.mode != before.mode
        store.setState(s, immediately: now, touch: moved)
    }

    // MARK: sleep timer

    func setSleep(minutes: Int?) {
        setSleep(until: minutes.map { Date().addingTimeInterval(Double($0) * 60) })
    }

    func setSleep(until deadline: Date?) {
        sleepTimer?.invalidate(); sleepTimer = nil
        guard let deadline else { sleepDeadline = nil; return }
        sleepDeadline = deadline
        sleepTimer = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { _ = self?.sleepExpired() }
        }
    }

    private func cancelSleep() { setSleep(minutes: nil) }

    /// At expiry: pause and disarm. Checked on every tick and before accepting Play.
    @discardableResult
    private func sleepExpired(now: Date = .now) -> Bool {
        guard let d = sleepDeadline, now >= d else { return false }
        cancelSleep()
        let fx = state.reduce(.systemPaused)
        for e in fx { apply(e) }
        return true
    }
}

enum CoverStore {
    static func url(for id: UUID) -> URL {
        let caches = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
        return caches.appendingPathComponent("covers-v2/\(id.uuidString).jpg")
    }

    /// Makes the cached cover for every book that doesn't have one yet, in the background.
    nonisolated static func warm(_ books: [Book], paths: AppPaths) async {
        await Task.detached(priority: .utility) {
            for b in books where !FileManager.default.fileExists(atPath: url(for: b.id).path) {
                _ = cover(for: b, paths: paths)
            }
        }.value
    }

    /// Somewhere else to find a book's real cover when its own first page isn't one (on the Mac, the book
    /// collection's covers). Set once at launch.
    nonisolated(unsafe) static var alternate: (@Sendable (Book) -> URL?)?

    /// The book's cover, cached. In order: a cover kept from before (a cover.jpg that came with the book),
    /// the PDF's first page if it looks like a cover, another source's cover, nil (the typographic cover).
    static func cover(for book: Book, doc: PDFDocument? = nil, paths: AppPaths) -> PlatformImage? {
        let u = url(for: book.id)
        if let img = PlatformImage(contentsOfFile: u.path) { return img }
        func keep(_ cg: CGImage) -> PlatformImage {
            let t = CoverTrim.trimMatte(cg)
            #if canImport(UIKit)
            let img = UIImage(cgImage: t)
            #else
            let img = NSImage(cgImage: t, size: NSSize(width: t.width, height: t.height))
            #endif
            try? FileManager.default.createDirectory(at: u.deletingLastPathComponent(), withIntermediateDirectories: true)
            try? img.jpegData(compressionQuality: 0.85)?.write(to: u)
            return img
        }
        func cg(_ img: PlatformImage) -> CGImage? {
            #if canImport(UIKit)
            img.cgImage
            #else
            img.cgImage(forProposedRect: nil, context: nil, hints: nil)
            #endif
        }
        // The previous cache: may hold the cover.jpg imported with the book.
        let old = u.deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent("covers/\(book.id.uuidString).jpg")
        if let img = PlatformImage(contentsOfFile: old.path), let c = cg(img), CoverTrim.looksLikeCover(c) { return keep(c) }
        // The first page, drawn at its own shape (no letterbox).
        var page: CGImage?
        if let pdf = book.pdf, let d = doc ?? PDFDocument(url: paths.url(for: pdf, in: book.id)), let p = d.page(at: 0) {
            let box = p.bounds(for: .mediaBox)
            let scale = 600 / max(box.height, 1)
            page = cg(p.thumbnail(of: CGSize(width: box.width * scale, height: 600), for: .mediaBox))
        }
        if let page, CoverTrim.looksLikeCover(page) { return keep(page) }
        if let url = alternate?(book), let img = PlatformImage(contentsOfFile: url.path), let c = cg(img) { return keep(c) }
        return nil
    }
}
