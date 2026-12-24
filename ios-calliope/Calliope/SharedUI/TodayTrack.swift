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

/// One reading day as blocks: each sitting a block whose area is its minutes, in the order read (first
/// top-left), in a box whose size is the day's total against your best day, so short days look short.
struct DayBlocks: View {
    let sessions: [ReadingSession]
    var calendar: Calendar = .current
    var daysBack = 0
    /// Minutes that fill the whole box (your best day).
    var reference: Double
    var title: String
    @State private var width: CGFloat = 0
    @State private var selected: Int?

    struct Plan {
        var visits: [TodayTimeline.Visit]
        var rects: [CGRect]
        var box: CGSize
        var shades: [Double]
    }

    private func plan(now: Date) -> Plan {
        let day = calendar.date(byAdding: .day, value: -daysBack, to: now) ?? now
        let visits = TodayTimeline.visits(sessions, day: day, now: now, calendar: calendar)
        let minutes = visits.map { max(0.2, $0.seconds / 60) }
        let total = minutes.reduce(0, +)
        let full = CGSize(width: width, height: min(280, max(140, width * 0.62)))
        let box = Treemap.dayBox(total: total, reference: max(reference, total, 30), full: full)
        let rects = Treemap.layout(minutes, in: CGRect(origin: .zero, size: box))
        let books = Array(Set(visits.compactMap(\.books.first))).sorted()
        let palette = [1.0, 0.72, 0.52, 0.86, 0.62]
        let shades = visits.map { v in v.books.first.flatMap { books.firstIndex(of: $0) }.map { palette[$0 % palette.count] } ?? 1 }
        return Plan(visits: visits, rects: rects, box: box, shades: shades)
    }

    var body: some View {
        TimelineView(.periodic(from: .now, by: 30)) { tl in
            content(plan(now: tl.date))
        }
    }

    @ViewBuilder private func content(_ p: Plan) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(title).font(.system(.title3, design: .serif).weight(.semibold))
            Text(line(p)).font(.callout).foregroundStyle(.secondary).monospacedDigit()
                .lineLimit(2).frame(minHeight: 20, alignment: .topLeading)
            blocks(p)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width = $0 }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(title + ": " + TodayTimeline.summary(p.visits, today: false))
    }

    private func line(_ p: Plan) -> String {
        if let i = selected, p.visits.indices.contains(i) { return TodayTimeline.detail(p.visits[i], calendar: calendar) }
        return TodayTimeline.summary(p.visits, today: false)
    }

    @ViewBuilder private func blocks(_ p: Plan) -> some View {
        if p.visits.isEmpty {
            RoundedRectangle(cornerRadius: 4, style: .continuous)
                .strokeBorder(Color.primary.opacity(0.12), style: StrokeStyle(lineWidth: 1, dash: [4, 4]))
                .frame(width: 120, height: 72)
                .overlay { Text(daysBack == 0 ? "Nothing yet" : "No reading").font(.caption).foregroundStyle(.secondary) }
        } else {
            ZStack(alignment: .topLeading) {
                ForEach(Array(p.rects.enumerated()), id: \.offset) { i, r in
                    SittingBlock(visit: p.visits[i], rect: r.insetBy(dx: 1, dy: 1),
                                 opacity: p.shades[i] * (selected == nil || selected == i ? 1 : 0.55))
                        .onTapGesture { selected = selected == i ? nil : i }
                        #if os(macOS)
                        .onHover { selected = $0 ? i : (selected == i ? nil : selected) }
                        #endif
                }
            }
            .frame(width: p.box.width, height: p.box.height, alignment: .topLeading)
        }
    }
}

/// One sitting: a block of the accent colour, its minutes inside when there's room.
private struct SittingBlock: View {
    let visit: TodayTimeline.Visit
    let rect: CGRect
    let opacity: Double

    var body: some View {
        RoundedRectangle(cornerRadius: 3, style: .continuous)
            .fill(Theme.accent.opacity(opacity))
            .overlay(alignment: .topLeading) {
                if rect.width >= 34, rect.height >= 22 {
                    Text(TodayTimeline.minutesShort(visit.seconds)).font(.caption.weight(.semibold)).monospacedDigit()
                        .foregroundStyle(Color.white.opacity(0.92)).padding(.horizontal, 5).padding(.top, 3)
                }
            }
            .overlay {
                if visit.live { RoundedRectangle(cornerRadius: 3, style: .continuous).strokeBorder(Color.white.opacity(0.7), lineWidth: 1.5) }
            }
            .frame(width: max(0, rect.width), height: max(0, rect.height))
            .contentShape(Rectangle())
            .offset(x: rect.minX, y: rect.minY)
    }
}

/// Today and the day before, each as blocks at its own size: side by side on a Mac, stacked on a phone.
/// The arrows (or a swipe) step both back a day at a time.
struct RecentDays: View {
    let sessions: [ReadingSession]
    var calendar: Calendar = .current
    /// Minutes of your best day: the size of a full box.
    var reference: Double = 120
    var sideBySide = true
    var gutter: CGFloat = 24
    @State private var back = 0

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                Spacer()
                Button { withAnimation(.easeOut(duration: 0.2)) { back += 1 } } label: { Image(systemName: "chevron.left") }
                    .help("Earlier days").disabled(back >= 60)
                Button { withAnimation(.easeOut(duration: 0.2)) { back = max(0, back - 1) } } label: { Image(systemName: "chevron.right") }
                    .help("Later days").disabled(back == 0)
            }
            .buttonStyle(.borderless)
            let layout = sideBySide ? AnyLayout(HStackLayout(alignment: .top, spacing: gutter)) : AnyLayout(VStackLayout(alignment: .leading, spacing: gutter))
            layout {
                DayBlocks(sessions: sessions, calendar: calendar, daysBack: back, reference: reference, title: name(back)).id("d\(back)")
                DayBlocks(sessions: sessions, calendar: calendar, daysBack: back + 1, reference: reference, title: name(back + 1)).id("d\(back + 1)")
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
