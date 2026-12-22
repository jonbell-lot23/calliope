import SwiftUI

/// Today's reading on one track from morning to midnight: each visit a capsule at its time, as long as it
/// lasted, the one going now pulsing at its end; a line for now. Hover (Mac) or tap (iPhone) a visit for its
/// details.
struct TodayTrack: View {
    let sessions: [ReadingSession]
    var calendar: Calendar = .current
    /// Days back from today: 0 today, 1 yesterday.
    var daysBack = 0
    var muted = false
    @State private var width: CGFloat = 0
    @State private var selected: Int?
    @State private var pulse = false

    var body: some View {
        TimelineView(.periodic(from: .now, by: 30)) { tl in
            let now = tl.date
            let day = calendar.date(byAdding: .day, value: -daysBack, to: now) ?? now
            let visits = TodayTimeline.visits(sessions, day: day, now: now, calendar: calendar)
            let range = TodayTimeline.range(visits, day: day, calendar: calendar)
            VStack(alignment: .leading, spacing: 10) {
                Text(selected.flatMap { visits.indices.contains($0) ? TodayTimeline.detail(visits[$0], calendar: calendar) : nil }
                     ?? TodayTimeline.summary(visits, today: daysBack == 0))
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
                        Capsule().fill(Theme.accent.opacity((selected == nil || selected == i ? 1 : 0.45) * (muted ? 0.6 : 1)))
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
            .accessibilityLabel(TodayTimeline.summary(visits, today: daysBack == 0))
        }
        .onAppear { withAnimation(.easeOut(duration: 1.6).repeatForever(autoreverses: false)) { pulse = true } }
    }
}

/// Today and the day before, stacked; the arrows (or a swipe) step both back a day at a time.
struct RecentDays: View {
    let sessions: [ReadingSession]
    var calendar: Calendar = .current
    @State private var back = 0

    var body: some View {
        VStack(alignment: .leading, spacing: 22) {
            HStack(alignment: .firstTextBaseline) {
                Text(name(back)).font(.system(.title3, design: .serif).weight(.semibold))
                Spacer()
                Button { withAnimation(.easeOut(duration: 0.2)) { back += 1 } } label: { Image(systemName: "chevron.left") }
                    .help("Earlier day").disabled(back >= 60)
                Button { withAnimation(.easeOut(duration: 0.2)) { back = max(0, back - 1) } } label: { Image(systemName: "chevron.right") }
                    .help("Later day").disabled(back == 0)
            }
            .buttonStyle(.borderless)
            TodayTrack(sessions: sessions, calendar: calendar, daysBack: back).id("d\(back)")
            VStack(alignment: .leading, spacing: 10) {
                Text(name(back + 1)).font(.system(.headline, design: .serif)).foregroundStyle(.secondary)
                TodayTrack(sessions: sessions, calendar: calendar, daysBack: back + 1, muted: true).id("d\(back + 1)")
            }
        }
        .contentShape(Rectangle())
        .gesture(DragGesture(minimumDistance: 30).onEnded { v in
            guard abs(v.translation.width) > abs(v.translation.height) * 2 else { return }
            withAnimation(.easeOut(duration: 0.2)) { back = v.translation.width > 0 ? back + 1 : max(0, back - 1) }
        })
    }

    /// Today, Yesterday, then "Monday 15 Dec".
    private func name(_ n: Int) -> String {
        switch n {
        case 0: return "Today"
        case 1: return "Yesterday"
        default:
            let d = calendar.date(byAdding: .day, value: -n, to: ReadingDay.day(of: .now, calendar: calendar)) ?? .now
            let f = DateFormatter(); f.calendar = calendar; f.dateFormat = "EEEE d MMM"
            return f.string(from: d)
        }
    }
}
