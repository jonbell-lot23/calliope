import AppKit
import Observation
import SwiftUI

/// Window-level reading state that only the Mac has: focus mode, dimming, text size and timed focus sessions.
@MainActor @Observable
final class ReaderUI {
    struct Step: Equatable { var id = UUID(); var delta: Int }
    struct Summary: Identifiable, Equatable {
        var id = UUID()
        var minutes: Int
        var words: Int
        var listened: Double
        var plannedMinutes: Int
    }

    /// Full screen, no sidebar or toolbar, controls only when the pointer moves.
    private(set) var focusMode = false
    /// In focus mode, everything but the paragraph being read fades back.
    var dimOthers = UserDefaults.standard.object(forKey: "dimOthers") as? Bool ?? true {
        didSet { UserDefaults.standard.set(dimOthers, forKey: "dimOthers") }
    }
    /// Keeps the paragraph being read at the same height on screen, like a typewriter.
    var typewriter = UserDefaults.standard.object(forKey: "typewriter") as? Bool ?? true {
        didSet { UserDefaults.standard.set(typewriter, forKey: "typewriter") }
    }
    var textScale: Double = UserDefaults.standard.object(forKey: "textScale") as? Double ?? 1 {
        didSet { UserDefaults.standard.set(textScale, forKey: "textScale") }
    }
    var searching = false
    private(set) var step: Step?
    /// In focus mode the controls fade out until the pointer moves.
    private(set) var chromeVisible = true

    // Focus session
    private(set) var sessionEnd: Date?
    private(set) var sessionMinutes = 0
    var summary: Summary?
    @ObservationIgnored private var sessionStart = Date()
    @ObservationIgnored private var startWord = 0
    @ObservationIgnored private var startTime = 0.0
    @ObservationIgnored private var sessionTask: Task<Void, Never>?
    @ObservationIgnored private var hideTask: Task<Void, Never>?
    @ObservationIgnored private var enteredFullScreen = false

    static let sessionLengths = [15, 25, 45, 60, 90]

    // MARK: home and navigation

    /// Launch lands on Home ("Welcome back"), not on the library.
    var showingHome = true
    var showingLibrary = false
    /// Import progress and results, shown on Home and in the library.
    var notice: String?
    /// The person scrolled or stepped away from the narrator during this session, so "Back to narrator"
    /// means something. A freshly opened book never shows it.
    var movedAway = false
    enum Start: Equatable { case keepReading, listen, session(Int) }
    /// What to do once the book being opened has loaded.
    var pendingStart: Start?
    @ObservationIgnored private var chapterCache: (UUID, [Chapter])?
    /// Places on another device that are further on than this Mac's own progress.
    var pickUp: [UUID: OutsidePlace] = [:]
    /// Where and when each book was last read on another device.
    var elsewhere: [UUID: (source: String, date: Date)] = [:]

    /// Opens a book from Home, the library or the plan, at its place, in its saved mode.
    func open(_ id: UUID, model: AppModel, start: Start = .keepReading) {
        movedAway = false
        pendingStart = start
        if model.selectedBook != id { model.selectedBook = id }
        showingLibrary = false
        showingHome = false
    }

    /// Back to Home: the place is saved and the narrator paused.
    func goHome(model: AppModel) {
        if let s = model.session { s.send(.pause); s.save(now: true) }
        cancelSession()
        setFocus(false)
        showingHome = true
    }

    /// Runs the start action once the opened book is ready.
    func applyPendingStart(_ s: ReaderSession) {
        guard let start = pendingStart, !s.isLoading else { return }
        pendingStart = nil
        switch start {
        case .keepReading: break
        case .listen:
            guard s.book.hasAudio else { return }
            if s.state.mode == .read { s.send(.selectMode(.both)) }
            s.send(.returnToNarration)
            s.send(.play)
        case .session(let m):
            startSession(minutes: m, reader: s)
        }
    }

    func chapters(for s: ReaderSession) -> [Chapter] {
        if let c = chapterCache, c.0 == s.id { return c.1 }
        guard !s.isLoading else { return [] }
        let c = Chapters.build(doc: s.doc, text: s.text, flow: s.flow)
        chapterCache = (s.id, c)
        return c
    }

    // MARK: focus mode

    func toggleFocus() { setFocus(!focusMode) }

    func setFocus(_ on: Bool) {
        guard on != focusMode else { return }
        focusMode = on
        let window = NSApp.keyWindow ?? NSApp.mainWindow
        let isFull = window?.styleMask.contains(.fullScreen) ?? false
        if on, !isFull { enteredFullScreen = true; window?.toggleFullScreen(nil) }
        if !on, enteredFullScreen { enteredFullScreen = false; if isFull { window?.toggleFullScreen(nil) } }
        if on { hideChromeSoon() } else { hideTask?.cancel(); chromeVisible = true }
    }

    /// The pointer moved: show the controls, then fade them again.
    func poke() {
        if !chromeVisible { chromeVisible = true }
        if focusMode { hideChromeSoon() }
    }

    private func hideChromeSoon() {
        hideTask?.cancel()
        hideTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(2.5))
            guard !Task.isCancelled, let self, self.focusMode, !self.searching else { return }
            withAnimation(.easeOut(duration: 0.6)) { self.chromeVisible = false }
            NSCursor.setHiddenUntilMouseMoves(true)
        }
    }

    func stepParagraph(_ d: Int) { movedAway = true; step = Step(delta: d) }

    func changeTextSize(by d: Double) { textScale = min(2.0, max(0.8, ((textScale + d) * 10).rounded() / 10)) }

    // MARK: focus sessions

    var sessionActive: Bool { sessionEnd != nil }

    func startSession(minutes: Int, reader: ReaderSession?) {
        sessionTask?.cancel()
        sessionMinutes = minutes
        sessionStart = .now
        let end = Date().addingTimeInterval(Double(minutes) * 60)
        sessionEnd = end
        startWord = reader.map(Self.currentWord) ?? 0
        startTime = reader?.player.time ?? 0
        summary = nil
        setFocus(true)
        sessionTask = Task { [weak self, weak reader] in
            try? await Task.sleep(until: .now + .seconds(Double(minutes) * 60), clock: .continuous)
            guard !Task.isCancelled, let self else { return }
            self.finishSession(reader: reader, early: false)
        }
    }

    /// Ends the session now (or when its time is up) and shows what got done.
    func finishSession(reader: ReaderSession?, early: Bool) {
        guard sessionEnd != nil else { return }
        sessionTask?.cancel()
        sessionEnd = nil
        if !early { reader?.send(.pause) }
        let minutes = max(1, Int((Date().timeIntervalSince(sessionStart) / 60).rounded()))
        let words = max(0, (reader.map(Self.currentWord) ?? startWord) - startWord)
        let listened = max(0, (reader?.player.time ?? startTime) - startTime)
        summary = Summary(minutes: minutes, words: words, listened: listened, plannedMinutes: sessionMinutes)
        chromeVisible = true
        NSSound(named: "Glass")?.play()
    }

    func cancelSession() {
        sessionTask?.cancel()
        sessionEnd = nil
    }

    /// Where the reader is now: the narrator's word while it's being followed, otherwise the reading place.
    static func currentWord(_ s: ReaderSession) -> Int {
        if s.state.mode != .read, s.state.follow, let n = s.narratorWord { return n }
        return s.text?.resolve(s.state.reading) ?? 0
    }
}
