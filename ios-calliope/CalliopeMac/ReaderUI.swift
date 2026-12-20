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

    func stepParagraph(_ d: Int) { step = Step(delta: d) }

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
