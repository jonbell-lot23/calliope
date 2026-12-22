import SwiftUI

/// Today's reading on one track from morning to midnight: each visit a capsule at its time, as long as it
/// lasted, the one going now pulsing at its end; a line for now. Hover (Mac) or tap (iPhone) a visit for its
/// details.
struct TodayTrack: View {
    let sessions: [ReadingSession]
    var calendar: Calendar = .current
    @State private var width: CGFloat = 0
    @State private var selected: Int?
    @State private var pulse = false

    var body: some View {
        TimelineView(.periodic(from: .now, by: 30)) { tl in
            let now = tl.date
            let visits = TodayTimeline.visits(sessions, day: now, now: now, calendar: calendar)
            let range = TodayTimeline.range(visits, day: now, calendar: calendar)
            VStack(alignment: .leading, spacing: 10) {
                Text(selected.flatMap { visits.indices.contains($0) ? TodayTimeline.detail(visits[$0], calendar: calendar) : nil }
                     ?? TodayTimeline.summary(visits))
                    .font(.callout).foregroundStyle(.secondary).monospacedDigit()
                    .lineLimit(2).frame(minHeight: 20, alignment: .leading)
                ZStack(alignment: .leading) {
                    Capsule().fill(Color.primary.opacity(0.07)).frame(height: 16)
                    // Hour ticks.
                    ForEach(Array(TodayTimeline.labels(in: range, calendar: calendar).enumerated()), id: \.offset) { _, l in
                        Rectangle().fill(Color.primary.opacity(0.12)).frame(width: 1, height: 16)
                            .offset(x: TodayTimeline.x(l.0, in: range, width: width))
                    }
                    ForEach(Array(visits.enumerated()), id: \.offset) { i, v in
                        let f = TodayTimeline.frame(v, in: range, width: width)
                        Capsule().fill(Theme.accent.opacity(selected == nil || selected == i ? 1 : 0.45))
                            .frame(width: f.width, height: 16)
                            .overlay(alignment: .trailing) {
                                if v.live {
                                    Circle().fill(Theme.accent).frame(width: 16, height: 16)
                                        .scaleEffect(pulse ? 1.8 : 1).opacity(pulse ? 0 : 0.5)
                                }
                            }
                            .offset(x: f.x)
                            .contentShape(Rectangle().inset(by: -6))
                            .onTapGesture { selected = selected == i ? nil : i }
                            #if os(macOS)
                            .onHover { selected = $0 ? i : (selected == i ? nil : selected) }
                            #endif
                    }
                    // Now.
                    if range.contains(now) {
                        Rectangle().fill(Color.primary.opacity(0.55)).frame(width: 1.5, height: 26)
                            .offset(x: TodayTimeline.x(now, in: range, width: width) - 0.75)
                    }
                }
                .frame(height: 26)
                ZStack(alignment: .leading) {
                    ForEach(Array(TodayTimeline.labels(in: range, calendar: calendar).enumerated()), id: \.offset) { _, l in
                        Text(l.1).font(.caption2).foregroundStyle(.secondary).fixedSize()
                            .offset(x: TodayTimeline.x(l.0, in: range, width: width))
                    }
                }
                .frame(height: 14, alignment: .leading)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width = $0 }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(TodayTimeline.summary(visits))
        }
        .onAppear { withAnimation(.easeOut(duration: 1.6).repeatForever(autoreverses: false)) { pulse = true } }
    }
}
