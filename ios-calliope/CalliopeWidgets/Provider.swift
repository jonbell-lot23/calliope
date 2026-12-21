import AppIntents
import SwiftUI
import WidgetKit

/// The two choices every sitting widget offers: what a good sitting is, and whether listening counts.
struct SittingOptions: WidgetConfigurationIntent {
    static let title: LocalizedStringResource = "Sittings"
    static let description = IntentDescription("How long each sitting lasts.")

    @Parameter(title: "Goal (minutes)", default: 15, inclusiveRange: (1, 180))
    var goal: Int

    @Parameter(title: "Count listening", default: false)
    var listening: Bool

    init() {}
    init(goal: Int, listening: Bool) { self.goal = goal; self.listening = listening }
}

struct SittingEntry: TimelineEntry {
    let date: Date
    let stats: SittingStats
    let goal: Double
    /// Gallery and placeholder entries show made-up sittings.
    var sample = false
}

struct SittingProvider: AppIntentTimelineProvider {
    func placeholder(in context: Context) -> SittingEntry { Self.sampleEntry(goal: 15) }

    func snapshot(for o: SittingOptions, in context: Context) async -> SittingEntry {
        let real = entry(o, at: Date())
        return context.isPreview && real.stats.isEmpty ? Self.sampleEntry(goal: Double(o.goal)) : real
    }

    /// The numbers only change when the app writes new sittings (it asks for a reload), but the 7-day window
    /// moves on its own, so redraw each midnight too.
    func timeline(for o: SittingOptions, in context: Context) async -> Timeline<SittingEntry> {
        let now = Date()
        let midnight = Calendar.current.nextDate(after: now, matching: DateComponents(hour: 0, minute: 1),
                                                 matchingPolicy: .nextTime) ?? now.addingTimeInterval(86400)
        return Timeline(entries: [entry(o, at: now), entry(o, at: midnight)], policy: .after(midnight))
    }

    private func entry(_ o: SittingOptions, at date: Date) -> SittingEntry {
        let snap = SittingFile.load() ?? SittingSnapshot(updated: .distantPast, sittings: [])
        return SittingEntry(date: date, stats: SittingStats(snap, includeListening: o.listening, now: date),
                            goal: Double(o.goal))
    }

    /// Three weeks of plausible sittings that start short and lengthen, for the gallery.
    static func sampleEntry(goal: Double, now: Date = Date()) -> SittingEntry {
        let minutes: [Double] = [2, 1.5, 3, 2.5, 6, 2, 4, 3.5, 8, 2, 5, 7, 3, 9, 6, 12, 4, 8, 11, 7, 14, 9, 6, 16, 10, 13]
        var t = now.addingTimeInterval(-21 * 86400)
        let step = 21 * 86400 / Double(minutes.count)
        let sittings = minutes.map { m -> Sitting in
            t += step
            return Sitting(start: t, end: t + m * 60, seconds: m * 60, listening: false, book: "Middlemarch")
        }
        let snap = SittingSnapshot(updated: now, sittings: sittings)
        return SittingEntry(date: now, stats: SittingStats(snap, includeListening: false, now: now), goal: goal, sample: true)
    }
}
