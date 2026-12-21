import Foundation

/// The reader's little countdown ring: time in this sitting against your average sitting. Pure, fed by the
/// activity trackers every few seconds, so every rule is a unit test.
struct SessionCountdown: Equatable, Sendable {
    /// Seconds to count down from (your average sitting), or nil when there's no average yet.
    var target: Double?
    /// Active seconds in this sitting so far.
    var elapsed: Double = 0
    /// When the ring reached zero this sitting.
    var finishedAt: Date?
    /// The sitting was already past the average when the ring could first show, so it stays away.
    var skipped = false
    var lastActive: Date?

    /// The average to count down to: this book's when there are at least three sittings with it, else the
    /// overall average once there are two sittings, else none.
    static func target(book: [Sitting], all: [Sitting]) -> Double? {
        if book.count >= 3, let m = SittingStats.mean(book) { return m * 60 }
        if all.count >= 2, let m = SittingStats.mean(all) { return m * 60 }
        return nil
    }

    var remaining: Double { max(0, (target ?? 0) - elapsed) }
    var progress: Double { guard let t = target, t > 0 else { return 0 } ; return min(1, elapsed / t) }
    var isFinished: Bool { finishedAt != nil }
    /// Showing: there's an average, the sitting hasn't passed it before the ring began, and it hasn't finished
    /// long enough ago to have faded.
    func isVisible(now: Date, fadeAfter: Double = 3) -> Bool {
        guard target != nil, !skipped else { return false }
        if let f = finishedAt { return now.timeIntervalSince(f) < fadeAfter }
        return true
    }

    /// One look from the tracker. Returns true the moment the ring reaches zero.
    @discardableResult
    mutating func step(now: Date, active: Bool, seconds: Double, target newTarget: () -> Double?) -> Bool {
        guard active else { return false }
        // A gap longer than the sittings' join rule starts a new sitting.
        if lastActive == nil || now.timeIntervalSince(lastActive!) - seconds > SittingSnapshot.joinGap {
            self = SessionCountdown(target: newTarget())
        }
        lastActive = now
        elapsed += max(0, seconds)
        guard let t = target, finishedAt == nil, !skipped else { return false }
        if elapsed >= t {
            finishedAt = now
            return true
        }
        return false
    }

    /// The sitting carried on from before the ring could show (a relaunch mid-sitting) and is already past.
    mutating func adopt(elapsedSoFar: Double) {
        elapsed = elapsedSoFar
        if let t = target, elapsed >= t { skipped = true }
    }
}
