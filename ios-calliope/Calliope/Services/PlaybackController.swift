import AVFoundation
import MediaPlayer
import Observation

enum RemoteCommand: Equatable { case play, pause, toggle, skip(Double), seek(Double), rate(Double) }

/// The same steps offered in the in-app speed menu, shared so the lock screen matches it.
let availablePlaybackRates: [Double] = [0.5, 0.75, 1, 1.1, 1.25, 1.5, 1.75, 2]

/// Owns the one AVPlayer for the app, outside any view, so navigation can't recreate it.
/// It only plays when told to; interruptions and route loss report back and stay paused.
@MainActor @Observable
final class PlaybackController {
    private(set) var isPlaying = false
    /// Global seconds on the playback timeline. While a seek is pending this is the target.
    private(set) var time: Double = 0
    private(set) var duration: Double = 0
    private(set) var isLoaded = false
    private(set) var isSeeking = false
    var error: String?
    private(set) var rate: Float = 1

    /// Every system or remote request is routed through the reader session so its rules apply.
    @ObservationIgnored var onCommand: ((RemoteCommand) -> Void)?
    /// The system stopped playback (interruption, headphones unplugged, end of book, decode failure).
    @ObservationIgnored var onSystemPause: (() -> Void)?
    @ObservationIgnored var onTick: ((Double) -> Void)?

    @ObservationIgnored private var player = AVPlayer()
    @ObservationIgnored private var urls: [URL] = []
    @ObservationIgnored private var map = TrackMap(durations: [])
    @ObservationIgnored private var current = -1
    @ObservationIgnored private var seekOp = 0
    @ObservationIgnored private var playAfterSeek = false
    @ObservationIgnored private var timeObserver: Any?
    @ObservationIgnored private var statusObservation: NSKeyValueObservation?
    @ObservationIgnored private var itemObservation: NSKeyValueObservation?
    @ObservationIgnored private var endObserver: NSObjectProtocol?
    @ObservationIgnored private var failObserver: NSObjectProtocol?
    @ObservationIgnored private var info: (title: String, author: String, artwork: PlatformImage?) = ("", "", nil)
    @ObservationIgnored private var tokens: [NSObjectProtocol] = []

    init() {
        // Off, so a rate change always takes effect right away instead of being queued until the
        // item reports enough buffer — `playImmediately` has the same goal but hard-fails silently
        // if the item isn't yet `.readyToPlay`, which bit speed changes made right after opening a book.
        player.automaticallyWaitsToMinimizeStalling = false
        configureSession()
        observeSession()
        registerRemoteCommands()
        attachPlayerObservers()
    }

    // MARK: loading

    func load(urls: [URL], durations: [Double], at t: Double, rate: Float, title: String, author: String, artwork: PlatformImage?) {
        unload()
        self.urls = urls
        map = TrackMap(durations: durations)
        duration = map.total
        self.rate = rate
        player.defaultRate = rate
        info = (title, author, artwork)
        isLoaded = !urls.isEmpty
        seek(to: t, thenPlay: false)
        setRemoteEnabled(true)
    }

    func unload() {
        seekOp += 1
        player.pause()
        player.replaceCurrentItem(with: nil)
        current = -1
        urls = []
        isLoaded = false
        isPlaying = false
        isSeeking = false
        time = 0
        duration = 0
        error = nil
        MPNowPlayingInfoCenter.default().nowPlayingInfo = nil
        setRemoteEnabled(false)
    }

    private func useTrack(_ i: Int) {
        guard i != current, urls.indices.contains(i) else { return }
        // Precise timing: without it a long VBR MP3 seeks by bitrate estimate and lands minutes off.
        let item = AVPlayerItem(asset: AVURLAsset(url: urls[i], options: [AVURLAssetPreferPreciseDurationAndTimingKey: true]))
        // .timeDomain is nominally good to 2.0x, but iOS silently drops playback right at that
        // boundary on some devices; .spectral has headroom well past 2x and sounds fine for speech.
        item.audioTimePitchAlgorithm = .spectral
        current = i
        player.replaceCurrentItem(with: item)
        itemObservation = item.observe(\.status) { [weak self] item, _ in
            if item.status == .readyToPlay { Task { @MainActor in self?.recovered() } }
            guard item.status == .failed else { return }
            let why = item.error?.localizedDescription
            Task { @MainActor in self?.decodeFailed(why) }
        }
        if let endObserver { NotificationCenter.default.removeObserver(endObserver) }
        endObserver = NotificationCenter.default.addObserver(forName: AVPlayerItem.didPlayToEndTimeNotification, object: item, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.trackEnded() }
        }
        // A file that decodes at first but breaks partway stops the player without changing the item's
        // status, which left the button showing Pause over silence.
        if let failObserver { NotificationCenter.default.removeObserver(failObserver) }
        failObserver = NotificationCenter.default.addObserver(forName: AVPlayerItem.failedToPlayToEndTimeNotification, object: item, queue: .main) { [weak self] n in
            let why = (n.userInfo?[AVPlayerItemFailedToPlayToEndTimeErrorKey] as? Error)?.localizedDescription
            MainActor.assumeIsolated { self?.decodeFailed(why) }
        }
    }

    // MARK: transport

    func play() {
        guard isLoaded else { return }
        activateSession()
        if isSeeking { playAfterSeek = true; return } // the pending seek starts playback when it lands
        if time >= duration - 0.25 { seek(to: 0, thenPlay: true); return }
        player.playImmediately(atRate: rate)
        publishNowPlaying()
    }

    func pause() {
        player.pause()
        playAfterSeek = false // a seek-then-play must not start after pause
        publishNowPlaying()
    }

    /// Seeks the global timeline; with `thenPlay`, plays only after this — the latest — seek succeeds.
    func seek(to global: Double, thenPlay: Bool) {
        guard isLoaded else { return }
        let target = min(max(0, global), duration)
        let (track, local) = map.locate(target)
        seekOp += 1
        let op = seekOp
        let wasPlaying = player.rate > 0
        if wasPlaying && !thenPlay { player.pause() }
        useTrack(track)
        time = target
        isSeeking = true
        playAfterSeek = thenPlay
        player.seek(to: CMTime(seconds: local, preferredTimescale: 600), toleranceBefore: .zero, toleranceAfter: .zero) { [weak self] _ in
            Task { @MainActor in
                guard let self, op == self.seekOp else { return }
                self.isSeeking = false
                // `finished` is false when a newer seek superseded this one, which the op check already
                // covers; any other unfinished seek still lands somewhere, so honour the Play rather than
                // leaving the session wanting to play over silence.
                if self.playAfterSeek {
                    self.playAfterSeek = false
                    // Landing on the very end (skip or scrub past it while playing): nothing is left to play
                    // and no end-of-item notification will come, so finish the book now.
                    if self.current == self.urls.count - 1, self.time >= self.duration - 0.25 { self.finishedBook(); return }
                    self.activateSession(); self.player.playImmediately(atRate: self.rate)
                }
                self.publishNowPlaying()
            }
        }
    }

    func setRate(_ r: Float) {
        rate = r
        player.defaultRate = r
        // `playImmediately` silently does nothing until the item reports `.readyToPlay`, which
        // dropped speed changes made right after opening a book. Plain `.rate` always takes, now that
        // automaticallyWaitsToMinimizeStalling is off to keep it from being queued instead of applied.
        if player.rate > 0 { player.rate = r }
        publishNowPlaying()
    }

    private func trackEnded() {
        if current + 1 < urls.count {
            let next = map.offsets[current + 1]
            seek(to: next, thenPlay: true)
        } else {
            finishedBook()
        }
    }

    private func finishedBook() {
        player.pause()
        time = duration
        isPlaying = false
        onSystemPause?()
        publishNowPlaying()
    }

    @ObservationIgnored private var retriedAt: Double?

    /// Playback broke. Most often it isn't the file: the audio device changed (the Mac locked or slept, headphones
    /// went away) and the item gave up. So rebuild the item at the same place once, quietly, and only report
    /// the file as damaged if that fails too.
    private func decodeFailed(_ why: String? = nil) {
        let at = time
        player.pause()
        onSystemPause?()
        if retriedAt == nil, urls.indices.contains(current) {
            retriedAt = at
            let i = current
            current = -1
            useTrack(i)
            seek(to: at, thenPlay: false)
            return
        }
        error = "This audio couldn’t be played. The file may be damaged; try replacing it from the book’s details."
            + (why.map { " (\($0))" } ?? "")
    }

    /// The item is playable again: drop any earlier failure.
    private func recovered() {
        if error != nil { error = nil }
        retriedAt = nil
    }

    // MARK: observers

    private func attachPlayerObservers() {
        timeObserver = player.addPeriodicTimeObserver(forInterval: CMTime(value: 1, timescale: 10), queue: .main) { [weak self] cm in
            MainActor.assumeIsolated {
                guard let self, !self.isSeeking, self.current >= 0, cm.seconds.isFinite else { return }
                self.time = self.map.global(track: self.current, local: cm.seconds)
                self.onTick?(self.time)
            }
        }
        statusObservation = player.observe(\.timeControlStatus) { [weak self] p, _ in
            let playing = p.timeControlStatus != .paused
            Task { @MainActor in
                guard let self, self.isPlaying != playing else { return }
                self.isPlaying = playing
                self.publishNowPlaying()
            }
        }
    }

    #if os(iOS)
    private func configureSession() {
        try? AVAudioSession.sharedInstance().setCategory(.playback, mode: .spokenAudio, policy: .longFormAudio)
    }

    private func activateSession() {
        do { try AVAudioSession.sharedInstance().setActive(true) } catch { self.error = "Audio couldn’t start: \(error.localizedDescription)" }
    }
    #else
    // The Mac has no audio session to configure; playback just starts.
    private func configureSession() {}
    private func activateSession() {}
    #endif

    private func observeSession() {
        #if os(iOS)
        let nc = NotificationCenter.default
        let s = AVAudioSession.sharedInstance()
        tokens.append(nc.addObserver(forName: AVAudioSession.interruptionNotification, object: s, queue: .main) { [weak self] n in
            let raw = n.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt
            MainActor.assumeIsolated {
                // Began: pause and save. Ended: stay paused, even if the system offers to resume.
                if raw == AVAudioSession.InterruptionType.began.rawValue { self?.player.pause(); self?.onSystemPause?() }
            }
        })
        tokens.append(nc.addObserver(forName: AVAudioSession.routeChangeNotification, object: s, queue: .main) { [weak self] n in
            let raw = n.userInfo?[AVAudioSessionRouteChangeReasonKey] as? UInt
            MainActor.assumeIsolated {
                if raw == AVAudioSession.RouteChangeReason.oldDeviceUnavailable.rawValue { self?.player.pause(); self?.onSystemPause?() }
            }
        })
        tokens.append(nc.addObserver(forName: AVAudioSession.mediaServicesWereResetNotification, object: s, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.mediaServicesReset() }
        })
        #endif
    }

    private func mediaServicesReset() {
        let (urls, durations, t, r, i) = (urls, map.durations, time, rate, info)
        if let timeObserver { player.removeTimeObserver(timeObserver) }
        player = AVPlayer()
        player.automaticallyWaitsToMinimizeStalling = false
        current = -1
        configureSession()
        attachPlayerObservers()
        onSystemPause?()
        if !urls.isEmpty { load(urls: urls, durations: durations, at: t, rate: r, title: i.title, author: i.author, artwork: i.artwork) }
    }

    // MARK: lock screen

    private func registerRemoteCommands() {
        let c = MPRemoteCommandCenter.shared()
        c.playCommand.addTarget { [weak self] _ in self?.onCommand?(.play); return .success }
        c.pauseCommand.addTarget { [weak self] _ in self?.onCommand?(.pause); return .success }
        c.togglePlayPauseCommand.addTarget { [weak self] _ in self?.onCommand?(.toggle); return .success }
        c.skipForwardCommand.preferredIntervals = [15]
        c.skipBackwardCommand.preferredIntervals = [15]
        c.skipForwardCommand.addTarget { [weak self] _ in self?.onCommand?(.skip(15)); return .success }
        c.skipBackwardCommand.addTarget { [weak self] _ in self?.onCommand?(.skip(-15)); return .success }
        c.changePlaybackPositionCommand.addTarget { [weak self] e in
            guard let e = e as? MPChangePlaybackPositionCommandEvent else { return .commandFailed }
            self?.onCommand?(.seek(e.positionTime)); return .success
        }
        c.nextTrackCommand.isEnabled = false
        c.previousTrackCommand.isEnabled = false
        c.changePlaybackRateCommand.supportedPlaybackRates = availablePlaybackRates.map { NSNumber(value: $0) }
        c.changePlaybackRateCommand.addTarget { [weak self] e in
            guard let e = e as? MPChangePlaybackRateCommandEvent else { return .commandFailed }
            self?.onCommand?(.rate(Double(e.playbackRate))); return .success
        }
        setRemoteEnabled(false)
    }

    private func setRemoteEnabled(_ on: Bool) {
        let c = MPRemoteCommandCenter.shared()
        for cmd in [c.playCommand, c.pauseCommand, c.togglePlayPauseCommand, c.skipForwardCommand, c.skipBackwardCommand,
                    c.changePlaybackPositionCommand, c.changePlaybackRateCommand] {
            cmd.isEnabled = on
        }
    }

    private func publishNowPlaying() {
        guard isLoaded else { MPNowPlayingInfoCenter.default().nowPlayingInfo = nil; return }
        var d: [String: Any] = [
            MPMediaItemPropertyTitle: info.title,
            MPMediaItemPropertyArtist: info.author,
            MPMediaItemPropertyPlaybackDuration: duration,
            MPNowPlayingInfoPropertyElapsedPlaybackTime: time,
            MPNowPlayingInfoPropertyPlaybackRate: player.rate > 0 ? Double(rate) : 0.0,
            MPNowPlayingInfoPropertyDefaultPlaybackRate: Double(rate),
            MPNowPlayingInfoPropertyMediaType: MPNowPlayingInfoMediaType.audio.rawValue,
        ]
        if let art = info.artwork {
            d[MPMediaItemPropertyArtwork] = MPMediaItemArtwork(boundsSize: art.size) { _ in art }
        }
        MPNowPlayingInfoCenter.default().nowPlayingInfo = d
        MPNowPlayingInfoCenter.default().playbackState = player.rate > 0 ? .playing : .paused
    }
}
