import AppKit

/// Looks at the reader every 5 seconds and feeds the session recorder: listening while the narrator plays,
/// reading while the window is in front with a scroll, key or click in the last 90 seconds. Sessions close on
/// pause, book switch, going Home, idling, sleep, screen lock and quit; open ones are checkpointed every 30 s.
@MainActor
final class ActivityTracker {
    private let store: ActivityStore
    private weak var model: AppModel?
    private weak var ui: ReaderUI?
    private var recorder = SessionRecorder(device: .mac)
    private var timer: Timer?
    private var monitor: Any?
    private var observers: [(NotificationCenter, NSObjectProtocol)] = []
    private var lastInput = Date.distantPast
    private var lastTick = Date()
    private var geometry: (UUID, BookGeometry)?
    static let tick: TimeInterval = 5
    static let idleAfter: TimeInterval = 90

    init(store: ActivityStore) { self.store = store }

    func start(model: AppModel, ui: ReaderUI) {
        guard timer == nil else { return }
        self.model = model; self.ui = ui
        lastTick = .now
        monitor = NSEvent.addLocalMonitorForEvents(matching: [.scrollWheel, .keyDown, .leftMouseDown]) { [weak self] e in
            MainActor.assumeIsolated { self?.lastInput = .now }
            return e
        }
        timer = Timer.scheduledTimer(withTimeInterval: Self.tick, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.step() }
        }
        let ws = NSWorkspace.shared.notificationCenter
        for n in [NSWorkspace.willSleepNotification, NSWorkspace.screensDidSleepNotification,
                  NSWorkspace.sessionDidResignActiveNotification] {
            observe(ws, n)
        }
        observe(DistributedNotificationCenter.default(), Notification.Name("com.apple.screenIsLocked"))
        observe(NotificationCenter.default, NSApplication.willTerminateNotification)
    }

    private func observe(_ center: NotificationCenter, _ name: Notification.Name) {
        let token = center.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.closeSession() }
        }
        observers.append((center, token))
    }

    private func step() {
        let now = Date()
        let elapsed = now.timeIntervalSince(lastTick)
        lastTick = now
        let x = sample(at: now, elapsed: elapsed)
        for s in recorder.observe(x) { store.record(s) }
        SessionRing.shared.step(now: now, active: x.mode != nil, seconds: min(elapsed, SessionRecorder.maxCredit), book: x.book, activity: store)
    }

    private func sample(at now: Date, elapsed: Double) -> ActivitySample {
        var x = ActivitySample(date: now, timeZone: .current, elapsed: elapsed)
        guard let model, let ui, !ui.showingHome, let s = model.session, !s.isLoading else { return x }
        let book = s.book
        x.book = book.id
        x.title = book.title
        let playing = s.state.wantsPlay && s.player.isLoaded
        let windowFront = NSApp.isActive && NSApp.keyWindow != nil
        // Only time with the book in front counts as reading: not the Library, Activity or Taste, where
        // clicks and drags would otherwise mark the open book as just read (and undo taking it off Reading now).
        let reading = windowFront && !ui.showingPage && now.timeIntervalSince(lastInput) < Self.idleAfter
        x.mode = playing ? .listen : (s.state.mode != .listen && reading ? .read : nil)
        if let text = s.text, !text.isEmpty {
            x.word = ReaderUI.currentWord(s)
            if geometry?.0 != s.id {
                let chapters = ui.chapters(for: s)
                geometry = (s.id, BookGeometry(wordCount: text.words.count, pageStarts: text.pageStarts,
                                               chapterStarts: chapters.map(\.firstWord), chapterTitles: chapters.map(\.title),
                                               totalDuration: book.totalDuration))
            }
            x.geometry = geometry?.1
        } else if book.hasAudio {
            x.geometry = BookGeometry(wordCount: 0, pageStarts: [], totalDuration: book.totalDuration)
        }
        if book.hasAudio, s.player.isLoaded { x.narratorTime = s.player.time }
        x.speed = s.speed
        let furthest = model.store.state(for: book.id).furthest
        x.furthestWord = furthest?.reading.word
        x.furthestNarrator = furthest?.narratorTime
        return x
    }

    /// Closes the open session now (sleep, screen lock, quit) and writes the summary.
    func closeSession() {
        if let s = recorder.close() { store.record(s) }
        store.save()
    }

    func flush() { store.save() }
}
