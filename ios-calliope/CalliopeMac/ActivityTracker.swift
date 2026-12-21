import AppKit

/// Counts reading time for streaks: every second the narrator plays, and in Read mode every second the
/// window is in front with a scroll, key or click in the last 90 seconds. Also counts words moved forward.
@MainActor
final class ActivityTracker {
    private let store: ActivityStore
    private weak var model: AppModel?
    private weak var ui: ReaderUI?
    private var timer: Timer?
    private var monitor: Any?
    private var lastInput = Date.distantPast
    private var lastWord: (UUID, Int)?
    private var sinceSave = 0.0
    static let tick: TimeInterval = 5
    static let idleAfter: TimeInterval = 90

    init(store: ActivityStore) { self.store = store }

    func start(model: AppModel, ui: ReaderUI) {
        guard timer == nil else { return }
        self.model = model; self.ui = ui
        monitor = NSEvent.addLocalMonitorForEvents(matching: [.scrollWheel, .keyDown, .leftMouseDown]) { [weak self] e in
            MainActor.assumeIsolated { self?.lastInput = .now }
            return e
        }
        timer = Timer.scheduledTimer(withTimeInterval: Self.tick, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.step() }
        }
    }

    private func step() {
        guard let model, let ui, !ui.showingHome, let s = model.session, !s.isLoading else { lastWord = nil; return }
        let playing = s.state.wantsPlay && s.player.isLoaded
        let windowFront = NSApp.isActive && NSApp.keyWindow != nil
        let active = windowFront && Date().timeIntervalSince(lastInput) < Self.idleAfter
        var words = 0
        let w = ReaderUI.currentWord(s)
        if let (id, last) = lastWord, id == s.id, w > last, w - last < 4000 { words = w - last }
        lastWord = (s.id, w)
        if playing {
            store.add(listen: Self.tick, words: words, book: s.book.id)
        } else if s.state.mode != .listen, active {
            store.add(read: Self.tick, words: words, book: s.book.id)
        } else {
            return
        }
        sinceSave += Self.tick
        if sinceSave >= 30 { sinceSave = 0; store.save() }
    }

    func flush() { store.save() }
}
