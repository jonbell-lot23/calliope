import AppKit
import Observation
import SwiftUI

/// Window-level reading state that only the Mac has: Home, the library, text size and paragraph steps.
@MainActor @Observable
final class ReaderUI {
    struct Step: Equatable { var id = UUID(); var delta: Int; var page = false }

    var textScale: Double = UserDefaults.standard.object(forKey: "textScale") as? Double ?? 1 {
        didSet { UserDefaults.standard.set(textScale, forKey: "textScale") }
    }
    var searching = false
    /// Listen mode without the text: just the cover and the player.
    var hideListenText = UserDefaults.standard.bool(forKey: "hideListenText") {
        didSet { UserDefaults.standard.set(hideListenText, forKey: "hideListenText") }
    }
    func toggleListenText() { withAnimation(Self.listenSpring) { hideListenText.toggle() } }
    /// Listen mode without the cover.
    var hideListenCover = UserDefaults.standard.bool(forKey: "hideListenCover") {
        didSet { UserDefaults.standard.set(hideListenCover, forKey: "hideListenCover") }
    }
    func toggleListenCover() { withAnimation(Self.listenSpring) { hideListenCover.toggle() } }
    static let listenSpring = Animation.spring(response: 0.5, dampingFraction: 0.88)
    @ObservationIgnored private var lyricCache: (UUID, [Int])?
    func lyricLines(for s: ReaderSession) -> [Int] {
        if let c = lyricCache, c.0 == s.id { return c.1 }
        guard !s.isLoading, let text = s.text, !text.isEmpty else { return [] }
        let starts = Lyrics.lineStarts(words: (0..<text.words.count).map { text.text(of: $0) })
        lyricCache = (s.id, starts)
        return starts
    }
    private(set) var step: Step?
    // MARK: home and navigation

    /// Home's cover-and-facts layer over the reader. No longer a stop of its own: the strip's first section is
    /// the reader. Kept (always false) while Home's code stays around.
    var showingHome = false
    /// The window toolbar arrives only after the text has landed, and leaves at once.
    var toolbarShown = false
    /// Import progress and results, shown on Home and in the library.
    var notice: String?
    /// The person scrolled or stepped away from the narrator during this session, so "Back to narrator"
    /// means something. A freshly opened book never shows it.
    var movedAway = false
    enum Start: Equatable { case keepReading, listen }
    /// What to do once the book being opened has loaded.
    var pendingStart: Start?
    @ObservationIgnored private var chapterCache: (UUID, [Chapter])?
    /// Places on another device that are further on than this Mac's own progress.
    var pickUp: [UUID: OutsidePlace] = [:]
    /// Where and when each book was last read on another device.
    var elsewhere: [UUID: (source: String, date: Date)] = [:]

    // MARK: the strip: Read · Library · Activity · Taste

    /// Which of the four sections is showing. They sit side by side; changing this slides the strip.
    var section: AppSection = .read
    var showingLibrary: Bool { section == .library }
    var showingActivity: Bool { section == .activity }
    var showingTaste: Bool { section == .taste }
    /// Library, Activity or Taste is showing rather than the book.
    var showingPage: Bool { section != .read }

    /// Slides to a section, through any in between, in one eased motion however far.
    func go(_ s: AppSection) {
        guard s != section else { return }
        if s == .read { showingHome = false; toolbarShown = true }
        #if DEBUG
        TransitionRecorder.captureIfEnabled()
        #endif
        withAnimation(Self.stripAnimation) { section = s }
    }
    /// One section left or right (⌘[ ⌘], a two-finger swipe).
    func move(_ d: Int) { if let s = section.moved(d) { go(s) } }

    func openLibrary() { go(.library) }
    func openActivity() { go(.activity) }
    func openTaste() { go(.taste) }
    func closeTaste() { go(.read) }
    func closeActivity() { go(.read) }
    func closeLibrary() { go(.read) }

    /// The strip's motion: about 0.6 s, the same for one section or three; a short ease with Reduce Motion.
    static var stripAnimation: Animation {
        NSWorkspace.shared.accessibilityDisplayShouldReduceMotion ? .easeInOut(duration: 0.2) : .spring(response: 0.6, dampingFraction: 0.92)
    }
    static let libraryAnimation = Animation.spring(response: 0.5, dampingFraction: 0.9)

    /// Opens a book from Home, the library or the plan, at its place, in its saved mode.
    func open(_ id: UUID, model: AppModel, start: Start = .keepReading) {
        movedAway = false
        pendingStart = start
        if model.selectedBook != id { model.selectedBook = id }
        go(.read)
        #if DEBUG
        TransitionRecorder.captureIfEnabled()
        #endif
        withAnimation(Self.homeAnimation) { showingHome = false }
        Task { @MainActor [weak self] in
            try? await Task.sleep(for: .milliseconds(560))
            guard let self, !self.showingHome else { return }
            self.toolbarShown = true
        }
    }

    /// Where you are now, saved so the next launch comes straight back here.
    func route(model: AppModel) -> AppRoute { section.route(book: model.session?.book.id) }

    /// Launch: back where you were, with no Home first and no transition. A book you were reading opens at
    /// your place in its mode, paused.
    func restore(_ r: AppRoute, model: AppModel) {
        var t = Transaction()
        t.disablesAnimations = true
        withTransaction(t) {
            section = r.section
            showingHome = false
            toolbarShown = true
            if case .reader(let id) = r {
                pendingStart = .keepReading
                if model.selectedBook != id { model.selectedBook = id }
            }
        }
    }

    /// Home ⇄ reader: one eased motion, or a short cross-fade with Reduce Motion on.
    static var homeAnimation: Animation {
        NSWorkspace.shared.accessibilityDisplayShouldReduceMotion ? .easeInOut(duration: 0.2) : .timingCurve(0.45, 0, 0.2, 1, duration: 0.55)
    }

    /// The reader's controls arrive only once its text has landed, and leave at once.
    var chromeAnimation: Animation {
        showingHome ? .easeOut(duration: 0.12) : .easeOut(duration: 0.25).delay(0.45)
    }

    /// Back to Home: the place is saved and the narrator paused.
    func goHome(model: AppModel) {
        if let s = model.session { s.send(.pause); s.save(now: true) }
        #if DEBUG
        TransitionRecorder.captureIfEnabled()
        #endif
        toolbarShown = false
        withAnimation(Self.homeAnimation) { showingHome = true }
    }

    /// The Mac has only Read and Listen; Both becomes Listen (playing state kept).
    func noBoth(_ s: ReaderSession) {
        guard !s.isLoading, s.state.mode == .both, s.book.hasAudio else { return }
        s.send(.selectMode(.listen))
    }

    /// Runs the start action once the opened book is ready.
    func applyPendingStart(_ s: ReaderSession) {
        guard let start = pendingStart, !s.isLoading else { return }
        pendingStart = nil
        switch start {
        case .keepReading: break
        case .listen:
            guard s.book.hasAudio else { return }
            if s.state.mode != .listen { s.send(.selectMode(.listen)) }
            s.send(.play)
        }
    }

    func chapters(for s: ReaderSession) -> [Chapter] {
        if let c = chapterCache, c.0 == s.id { return c.1 }
        guard !s.isLoading else { return [] }
        let c = Chapters.build(doc: s.doc, text: s.text, flow: s.flow)
        chapterCache = (s.id, c)
        return c
    }

    func stepParagraph(_ d: Int) { movedAway = true; step = Step(delta: d) }
    /// Space / Shift-Space, Page Down / Page Up: a screenful on or back.
    func page(_ d: Int) { movedAway = true; step = Step(delta: d, page: true) }

    func changeTextSize(by d: Double) { textScale = min(2.0, max(0.8, ((textScale + d) * 10).rounded() / 10)) }

    /// Where the reader is now: the narrator's word while it's being followed, otherwise the reading place.
    static func currentWord(_ s: ReaderSession) -> Int {
        if s.state.mode != .read, s.state.follow, let n = s.narratorWord { return n }
        return s.text?.resolve(s.state.reading) ?? 0
    }
}
