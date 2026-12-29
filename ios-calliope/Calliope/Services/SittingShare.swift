import Foundation
import WidgetKit

extension SittingSnapshot {
    /// Builds sittings from recorded sessions: measured ones only (estimates aren't sittings), joined when they
    /// follow one another within `joinGap`, kept if they add up to `minimumSeconds`.
    static func build(_ sessions: [ReadingSession], now: Date = Date()) -> SittingSnapshot {
        let since = now.addingTimeInterval(-Double(keepDays + 1) * 86400)
        let real = sessions.filter { !$0.estimated && $0.activeSeconds > 0 && $0.end >= since }
            .sorted { $0.start < $1.start }
        var out: [Sitting] = []
        var readSeconds = 0.0
        func flush() {
            guard let last = out.last else { return }
            if last.seconds < minimumSeconds { out.removeLast() }
        }
        for s in real {
            let listen = s.mode == .listen
            if var cur = out.last, s.start.timeIntervalSince(cur.end) <= joinGap {
                cur.end = max(cur.end, s.end)
                cur.seconds += s.activeSeconds
                if !listen { readSeconds += s.activeSeconds }
                // A joined sitting counts as listening only if most of it was.
                cur.listening = readSeconds < cur.seconds / 2
                if cur.book == nil || !listen { cur.book = s.bookTitle ?? cur.book }
                out[out.count - 1] = cur
            } else {
                flush()
                readSeconds = listen ? 0 : s.activeSeconds
                out.append(Sitting(start: s.start, end: s.end, seconds: s.activeSeconds, listening: listen, book: s.bookTitle))
            }
        }
        flush()
        return SittingSnapshot(updated: now, sittings: out)
    }
}

/// Keeps the widgets' snapshot current: rebuilt from every device's sessions a moment after they change, and
/// the widgets told to redraw only when the sittings actually changed.
extension SittingSnapshot {
    /// Adds today's and yesterday's fragments and the best recent day, from the same visits Activity draws.
    func withFragments(_ sessions: [ReadingSession], now: Date = Date(), calendar: Calendar) -> SittingSnapshot {
        var s = self
        func day(_ back: Int) -> (FragmentDay, Double) {
            // An instant inside the day (as Activity does): the bounds and key work out the reading day from it.
            let d = calendar.date(byAdding: .day, value: -back, to: now) ?? now
            let b = TodayTimeline.bounds(d, calendar: calendar)
            let v = TodayTimeline.visits(sessions, day: d, now: now, calendar: calendar)
            let f = FragmentDay(key: ReadingDay.key(d, calendar: calendar), start: b.lowerBound, end: b.upperBound,
                                seconds: v.map(\.seconds), listenSeconds: v.map(\.listenSeconds))
            return (f, f.total / 60)
        }
        s.days = [day(1).0, day(0).0]
        s.bestDayMinutes = (0..<30).map { day($0).1 }.max()
        return s
    }
}

@MainActor
enum SittingShare {
    private static var pending: Task<Void, Never>?

    private static let testing = NSClassFromString("XCTestCase") != nil

    /// Hands the widgets the colour theme, and has them redraw in it.
    static func share(_ theme: ColourTheme) {
        guard !testing, AppPaths.sandboxRoot == nil else { return }
        if theme.share() { WidgetCenter.shared.reloadAllTimelines() }
    }

    static func schedule(_ sessions: @escaping @MainActor () -> [ReadingSession]) {
        guard !testing else { return }
        pending?.cancel()
        pending = Task { @MainActor in
            try? await Task.sleep(for: .seconds(4))
            guard !Task.isCancelled else { return }
            let all = sessions()
            let cal = ActivityView.calendar
            let changed = await Task.detached(priority: .utility) {
                SittingFile.save(SittingSnapshot.build(all).withFragments(all, calendar: cal))
            }.value
            if changed { WidgetCenter.shared.reloadAllTimelines() }
        }
    }
}
