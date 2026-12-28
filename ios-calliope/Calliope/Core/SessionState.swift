import Foundation

/// The reader's state contract as a pure reducer, so every rule in the spec is a unit test.
/// The session coordinator applies the returned effects to the player and the view.
struct SessionState: Equatable, Sendable {
    var mode: ReaderMode
    /// Saved reading place. Following narration never writes this.
    var reading: TextAnchor
    /// Saved narrator place, global seconds on the playback timeline.
    var narratorTime: Double
    var follow: Bool
    /// The person's intent. Never persisted; every restore starts false.
    var wantsPlay = false
    /// Temporary. Becomes progress only through Read here / Listen here.
    var preview: TextAnchor?
    var hasAudio: Bool
    var hasText: Bool

    init(restoring saved: ReadingState, hasAudio: Bool, hasText: Bool) {
        var mode = saved.mode
        if !hasAudio { mode = .read } else if !hasText { mode = .listen }
        self.mode = mode
        reading = saved.reading
        narratorTime = saved.narratorTime
        follow = mode == .both ? true : saved.follow
        self.hasAudio = hasAudio
        self.hasText = hasText
    }
}

enum ReaderAction: Equatable, Sendable {
    case selectMode(ReaderMode)
    case play
    case pause
    case togglePlay
    /// Search results, taps and bookmarks: silent.
    case preview(TextAnchor)
    case dismissPreview
    case readHere
    case listenHere(time: Double)
    case userScrolled(TextAnchor)
    case returnToNarration
    case narratorMoved(Double)
    /// Interruptions, route loss, sleep timer, end of book.
    case systemPaused
}

enum ReaderEffect: Equatable, Sendable {
    case pause
    case play
    case seek(Double, thenPlay: Bool)
    case showReading(TextAnchor)
    case showNarrator
    case saveNow
    case saveSoon
    case remember(RecentPlace.Kind)
}

extension SessionState {
    /// Before switching to Read: if the person has been following the narrator and the narrator is further on
    /// than the saved reading place, reading picks up at the narrator's word, so changing mode never sends
    /// them back (a place brought in from listening elsewhere can leave the reading place at the start).
    mutating func catchUpReading(toNarrator anchor: TextAnchor, narratorWord: Int, readingWord: Int) {
        guard mode == .listen || (mode == .both && follow), narratorWord > readingWord else { return }
        reading = anchor
    }

    /// Starting the audio from reading (choosing Listen or Both, or pressing Play while reading, or after
    /// scrolling away from the narrator) starts it at the reading place.
    func startsAudioFromReading(_ action: ReaderAction) -> Bool {
        guard hasAudio, hasText else { return false }
        let reading = mode == .read || (mode == .both && !follow)
        switch action {
        case .selectMode(let m): return reading && m != .read && m != mode
        case .play: return reading
        case .togglePlay: return reading && !wantsPlay
        default: return false
        }
    }

    @discardableResult
    mutating func reduce(_ action: ReaderAction) -> [ReaderEffect] {
        switch action {
        case .selectMode(let m):
            if m != .read && !hasAudio { return [] }
            if m != .listen && !hasText { return [] }
            guard m != mode else { return [] }
            mode = m
            switch m {
            case .read:
                wantsPlay = false
                return [.pause, .showReading(reading), .saveNow]
            case .both:
                follow = true
                return [.showNarrator, .saveNow]
            case .listen:
                return [.saveNow]
            }

        case .play:
            guard hasAudio else { return [] }
            var fx: [ReaderEffect] = []
            if mode == .read { mode = .both; follow = true; fx.append(.showNarrator) }
            wantsPlay = true
            return fx + [.play]

        case .pause, .systemPaused:
            let was = wantsPlay
            wantsPlay = false
            return was ? [.pause, .saveNow] : [.pause]

        case .togglePlay:
            return reduce(wantsPlay ? .pause : .play)

        case .preview(let a):
            preview = a
            return []

        case .dismissPreview:
            preview = nil
            return []

        case .readHere:
            guard let p = preview else { return [] }
            preview = nil
            reading = p
            let wasPlaying = wantsPlay
            wantsPlay = false
            if hasText { mode = .read }
            return (wasPlaying ? [.pause] : []) + [.showReading(p), .remember(.readHere), .saveNow]

        case .listenHere(let t):
            guard hasAudio, preview != nil else { return [] }
            preview = nil
            narratorTime = t
            if mode == .read { mode = .both }
            follow = true
            wantsPlay = true
            return [.seek(t, thenPlay: true), .showNarrator, .remember(.listenHere), .saveNow]

        case .userScrolled(let a):
            reading = a
            if mode == .both { follow = false }
            return [.saveSoon]

        case .returnToNarration:
            follow = true
            return [.showNarrator]

        case .narratorMoved(let t):
            narratorTime = t
            return []
        }
    }
}
