import SwiftUI
import WidgetKit

// Today's fragments: the day's sittings as blocks, the same map as a day in Activity. Each block's area is its
// minutes, in the order read; the box grows with the day against your best recent day. No labels on the map.

struct FragmentEntry: TimelineEntry {
    let date: Date
    let day: FragmentDay?
    let best: Double
}

struct FragmentProvider: TimelineProvider {
    func placeholder(in context: Context) -> FragmentEntry { Self.sample() }

    func getSnapshot(in context: Context, completion: @escaping (FragmentEntry) -> Void) {
        let e = entry(at: Date())
        completion(context.isPreview && (e.day?.seconds.isEmpty ?? true) ? Self.sample() : e)
    }

    /// The app asks for a reload when the day changes; the timeline also turns over at the day boundary, so a
    /// new day starts empty even if the app isn't opened.
    func getTimeline(in context: Context, completion: @escaping (Timeline<FragmentEntry>) -> Void) {
        let now = Date()
        let e = entry(at: now)
        let next = e.day?.end ?? now.addingTimeInterval(3600)
        completion(Timeline(entries: [e, entry(at: next)], policy: .after(next)))
    }

    private func entry(at date: Date) -> FragmentEntry {
        let snap = SittingFile.load()
        return FragmentEntry(date: date, day: snap?.fragments(at: date), best: snap?.bestDayMinutes ?? 0)
    }

    static func sample(now: Date = Date()) -> FragmentEntry {
        let mins: [Double] = [3, 12, 2, 7, 18, 4]
        return FragmentEntry(date: now, day: FragmentDay(key: "", start: now.addingTimeInterval(-36000),
                                                         end: now.addingTimeInterval(36000), seconds: mins.map { $0 * 60 },
                                                         listenSeconds: [0, 720, 0, 0, 0, 240]),
                             best: 60)
    }
}

struct FragmentsWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "calliope.fragments.today", provider: FragmentProvider()) { e in
            FragmentsView(entry: e)
                .containerBackground(for: .widget) { Palette.paper }
        }
        .configurationDisplayName("Today's fragments")
        .description("Each sitting today as a block, sized by its minutes.")
        .supportedFamilies([.systemSmall, .systemMedium, .systemLarge])
    }
}

struct FragmentsView: View {
    let entry: FragmentEntry

    private var seconds: [Double] { entry.day?.seconds ?? [] }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .firstTextBaseline) {
                Text("Today").font(.label).foregroundStyle(.secondary)
                Spacer()
                if !seconds.isEmpty {
                    Text("\(seconds.count) · \(SittingFormat.short(seconds.reduce(0, +) / 60))")
                        .font(.caption2.monospacedDigit()).foregroundStyle(.secondary)
                }
            }
            if seconds.isEmpty {
                Text("No reading yet today").font(.serif(13)).italic().foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomLeading)
            } else {
                GeometryReader { g in
                    let minutes = seconds.map { max(0.2, $0 / 60) }
                    let total = minutes.reduce(0, +)
                    let box = Treemap.dayBox(total: total, reference: max(entry.best, total, 1), full: g.size)
                    let rects = Treemap.layout(minutes, in: CGRect(origin: .zero, size: box))
                    ZStack(alignment: .topLeading) {
                        ForEach(Array(rects.enumerated()), id: \.offset) { i, r in
                            let b = r.insetBy(dx: 1, dy: 1)
                            FragmentFill(listening: entry.day?.listenShare(i) ?? 0, read: Palette.accent, listen: Palette.listen)
                                .frame(width: max(0, b.width), height: max(0, b.height))
                                .clipShape(RoundedRectangle(cornerRadius: 3, style: .continuous))
                                .offset(x: b.minX, y: b.minY)
                        }
                    }
                    .frame(width: box.width, height: box.height, alignment: .topLeading)
                    // Boxes sit on the baseline, like the days in Activity.
                    .frame(width: g.size.width, height: g.size.height, alignment: .bottomLeading)
                }
            }
        }
    }
}
