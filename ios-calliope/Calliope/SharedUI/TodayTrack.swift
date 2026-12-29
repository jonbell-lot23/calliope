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
    /// Hover or tap a visit for its details. Off where the visits are already listed (a day's details).
    var interactive = true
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
                    Rectangle().fill(Color.primary.opacity(0.07)).frame(height: 16)
                    // Hour ticks.
                    ForEach(Array(TodayTimeline.labels(in: range, calendar: calendar).enumerated()), id: \.offset) { _, l in
                        Rectangle().fill(Color.primary.opacity(0.12)).frame(width: 1, height: 16)
                            .offset(x: TodayTimeline.x(l.0, in: range, width: width))
                    }
                    ForEach(Array(visits.enumerated()), id: \.offset) { i, v in
                        let f = TodayTimeline.frame(v, in: range, width: width)
                        Rectangle().fill(Theme.accent.opacity((selected == nil || selected == i ? 1 : 0.45) * (muted ? 0.6 : 1)))
                            .frame(width: f.width, height: 16)
                            .overlay(alignment: .trailing) {
                                if v.live {
                                    Rectangle().fill(Theme.accent).frame(width: 16, height: 16)
                                        .scaleEffect(pulse ? 1.8 : 1).opacity(pulse ? 0 : 0.5)
                                }
                            }
                            .offset(x: f.x)
                            .contentShape(Rectangle().inset(by: -6))
                            .onTapGesture { if interactive { selected = selected == i ? nil : i } }
                            #if os(macOS)
                            .onHover { h in if interactive { selected = h ? i : (selected == i ? nil : selected) } }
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
    /// Tapping the day opens its details.
    var onOpen: (() -> Void)?
    /// The day's name and count under the blocks (off where the page already says them).
    var caption = true
    @State private var width: CGFloat = 0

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
        let full = CGSize(width: width, height: boxHeight(width))
        let box = Treemap.dayBox(total: total, reference: max(reference, total, 1), full: full)
        let rects = Treemap.layout(minutes, in: CGRect(origin: .zero, size: box))
        // One colour, one strength for every block: nothing dimmed.
        return Plan(visits: visits, rects: rects, box: box, shades: visits.map { _ in 1 })
    }

    var body: some View {
        TimelineView(.periodic(from: .now, by: 30)) { tl in
            content(plan(now: tl.date))
        }
    }

    /// A day's full box (the biggest day of the row fills it): roughly square, a little taller than wide.
    private func boxHeight(_ w: CGFloat) -> CGFloat { min(260, max(90, w * 1.15)) }

    @ViewBuilder private func content(_ p: Plan) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            // Boxes sit on a shared baseline, like bars.
            blocks(p).frame(height: boxHeight(width), alignment: .bottomLeading)
            if caption {
                Text(title).font(.system(.subheadline, design: .serif).weight(.semibold)).lineLimit(1)
                Text(line(p)).font(.caption).foregroundStyle(.secondary).monospacedDigit()
                    .lineLimit(3).frame(minHeight: 16, alignment: .topLeading)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width = $0 }
        .contentShape(Rectangle())
        .onTapGesture { onOpen?() }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(title + ": " + TodayTimeline.summary(p.visits, today: false))
        .accessibilityAddTraits(onOpen == nil ? [] : .isButton)
    }

    private func line(_ p: Plan) -> String {
        guard !p.visits.isEmpty else { return "—" }
        return "\(p.visits.count) · " + TodayTimeline.minutesShort(p.visits.reduce(0) { $0 + $1.seconds })
    }

    @ViewBuilder private func blocks(_ p: Plan) -> some View {
        if p.visits.isEmpty {
            RoundedRectangle(cornerRadius: 3, style: .continuous)
                .fill(Color.primary.opacity(0.05))
                .frame(width: max(0, width), height: 4)
        } else {
            ZStack(alignment: .topLeading) {
                ForEach(Array(p.rects.enumerated()), id: \.offset) { i, r in
                    // Static: no hover or tap; nothing moves when the pointer passes.
                    SittingBlock(visit: p.visits[i], rect: r.insetBy(dx: 1, dy: 1), opacity: 1)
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
        FragmentFill(listening: visit.listenShare, read: Theme.accent, listen: Theme.listen)
            .opacity(opacity)
            .clipShape(RoundedRectangle(cornerRadius: 3, style: .continuous))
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
            .offset(x: rect.minX, y: rect.minY)
            .allowsHitTesting(false)
    }
}

/// The last five reading days as blocks, on one scale (the biggest of the five fills its box), so the days
/// compare at a glance: a row on the Mac, three and two on a phone. The arrows step five days at a time.
struct RecentDays: View {
    let sessions: [ReadingSession]
    var calendar: Calendar = .current
    var reference: Double = 120
    var sideBySide = true
    var gutter: CGFloat = 24
    static let days = 5
    @State private var back = 0
    @State private var opened: OpenedDay?

    struct OpenedDay: Identifiable { let back: Int; var id: Int { back } }

    var body: some View {
        let offsets = (0..<Self.days).map { back + Self.days - 1 - $0 }   // oldest left, today right
        let shown = offsets.map { n in
            TodayTimeline.visits(sessions, day: calendar.date(byAdding: .day, value: -n, to: .now) ?? .now, calendar: calendar)
        }
        let totals = shown.map { $0.reduce(0) { $0 + $1.seconds } / 60 }
        let scale = max(totals.max() ?? 0, 1)
        VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .firstTextBaseline) {
                Text(back == 0 ? "Last five days" : "Five days to \(name(back))").font(.system(.title3, design: .serif).weight(.semibold))
                Spacer()
                Button { withAnimation(.easeOut(duration: 0.2)) { back += Self.days } } label: { Image(systemName: "chevron.left") }
                    .help("Earlier days").disabled(back >= 60)
                Button { withAnimation(.easeOut(duration: 0.2)) { back = max(0, back - Self.days) } } label: { Image(systemName: "chevron.right") }
                    .help("Later days").disabled(back == 0)
            }
            .buttonStyle(.borderless)
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: gutter, alignment: .bottom), count: sideBySide ? Self.days : 3),
                      alignment: .leading, spacing: gutter) {
                ForEach(offsets, id: \.self) { n in
                    DayBlocks(sessions: sessions, calendar: calendar, daysBack: n, reference: scale, title: name(n),
                              onOpen: { opened = OpenedDay(back: n) }).id("d\(n)")
                }
            }
            ReadListenKey(visits: shown.flatMap { $0 })
        }
        .contentShape(Rectangle())
        .gesture(DragGesture(minimumDistance: 30).onEnded { v in
            guard abs(v.translation.width) > abs(v.translation.height) * 2 else { return }
            withAnimation(.easeOut(duration: 0.2)) { back = v.translation.width > 0 ? back + Self.days : max(0, back - Self.days) }
        })
        .sheet(item: $opened) { o in
            DayDetail(sessions: sessions, calendar: calendar, daysBack: o.back, name: name)
        }
        // A day asked for from outside (the fragments widget).
        .onChange(of: DayLink.shared.requested, initial: true) { _, key in
            guard let key else { return }
            DayLink.shared.requested = nil
            let today = ReadingDay.day(of: .now, calendar: calendar)
            let n = Streaks.date(key, calendar: calendar).flatMap { calendar.dateComponents([.day], from: $0, to: today).day } ?? 0
            opened = OpenedDay(back: max(0, n))
        }
    }

    /// Today, Yesterday, then "Mon 22".
    private func name(_ n: Int) -> String {
        switch n {
        case 0: return "Today"
        case 1: return "Yesterday"
        default:
            let d = calendar.date(byAdding: .day, value: -n, to: ReadingDay.day(of: .now, calendar: calendar)) ?? .now
            let f = DateFormatter(); f.calendar = calendar; f.dateFormat = "EEE d"
            return f.string(from: d)
        }
    }
}

/// A day to open, asked for by a link (calliope://day/2026-12-27) before Activity is on screen.
@MainActor @Observable final class DayLink {
    static let shared = DayLink()
    var requested: String?
}

/// One reading day in full: its map of fragments, the day on a track (tap a visit there for its details), and
/// every sitting listed with its time, book, minutes, pages and device.
struct DayDetail: View {
    let sessions: [ReadingSession]
    var calendar: Calendar = .current
    let daysBack: Int
    /// "Today", "Yesterday", "Mon 22" for a number of days back.
    let name: (Int) -> String
    @Environment(\.dismiss) private var dismiss
    @State private var current: Int?

    /// The list of every sitting under the parts. Written, hidden for now; flip to bring it back.
    static var showSittings: Bool { false }

    var body: some View {
        // Swipe between days: right for the day before, left for the day after; from the first day you read
        // to today.
        let first = sessions.map(\.start).min() ?? .now
        let oldest = max(daysBack, min(730, calendar.dateComponents([.day], from: ReadingDay.day(of: first, calendar: calendar),
                                                                          to: ReadingDay.day(of: .now, calendar: calendar)).day ?? 0))
        VStack(spacing: 0) {
            // Done sits in its own row, so a page scrolling up never runs under it.
            HStack {
                Spacer()
                DoneButton { dismiss() }
            }
            .padding(.horizontal, 16).padding(.top, 14).padding(.bottom, 4)
            ScrollView(.horizontal) {
                LazyHStack(spacing: 0) {
                    ForEach((0...oldest).reversed(), id: \.self) { n in
                        DayPage(sessions: sessions, calendar: calendar, daysBack: n, title: name(n))
                            .containerRelativeFrame(.horizontal)
                            .id(n)
                    }
                }
                .scrollTargetLayout()
            }
            .scrollTargetBehavior(.paging)
            .scrollIndicators(.hidden)
            .scrollPosition(id: $current)
        }
        .background(Theme.paper)
        .onAppear { if current == nil { current = daysBack } }
        #if os(macOS)
        .frame(minWidth: 520, minHeight: 560)
        #endif
    }
}

/// One day in the details: the book, the day's count, its map of fragments, then the four parts.
private struct DayPage: View {
    let sessions: [ReadingSession]
    let calendar: Calendar
    let daysBack: Int
    let title: String

    var body: some View {
        let day = calendar.date(byAdding: .day, value: -daysBack, to: .now) ?? .now
        let visits = TodayTimeline.visits(sessions, day: day, calendar: calendar)
        let books = visits.reduce(into: [String]()) { a, v in for b in v.books where !a.contains(b) { a.append(b) } }
        // Usually one book a day: name it once, and only in the rows when the day had more than one.
        let oneBook = books.count <= 1
        ScrollView {
            VStack(alignment: .leading, spacing: 28) {
                VStack(alignment: .leading, spacing: 6) {
                    Text(title).font(.system(.largeTitle, design: .serif).weight(.semibold))
                    if oneBook, let b = books.first {
                        Text(b).font(.system(.title3, design: .serif)).italic().foregroundStyle(.secondary)
                    }
                }
                Text(TodayTimeline.summary(visits, today: daysBack == 0))
                    .font(.callout).foregroundStyle(.secondary).monospacedDigit()
                if !visits.isEmpty {
                    // The whole day as one map of fragments, always.
                    FragmentMap(seconds: visits.map(\.seconds), listening: visits.map(\.listenShare), starts: visits.map(\.start), calendar: calendar)
                    ReadListenKey(visits: visits)
                    // Then the four parts of the day, each a bar across its hours that fills in where you read.
                    VStack(alignment: .leading, spacing: 16) {
                        ForEach(DayPart.allCases, id: \.self) { p in
                            PartBar(part: p, range: p.range(on: day, calendar: calendar),
                                    visits: visits.filter { DayPart.of($0.start, calendar: calendar) == p })
                        }
                    }
                    if DayDetail.showSittings {
                        SittingList(visits: visits, showBooks: !oneBook, calendar: calendar)
                    }
                }
            }
            .padding(20)
            .frame(maxWidth: 640, alignment: .leading)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}

/// A day's sittings as one square-cornered map: each block's area is its minutes, in the order read, with the
/// minutes on blocks big enough to hold them.
private struct FragmentMap: View {
    let seconds: [Double]
    /// The share of each spent listening.
    let listening: [Double]
    var starts: [Date] = []
    var calendar: Calendar = .current
    @State private var width: CGFloat = 0

    var body: some View {
        let size = CGSize(width: width, height: min(320, max(120, width * 0.75)))
        let rects = Treemap.layout(seconds.map { max(12, $0) }, in: CGRect(origin: .zero, size: size))
        ZStack(alignment: .topLeading) {
            ForEach(Array(rects.enumerated()), id: \.offset) { i, r in
                let b = r.insetBy(dx: 1, dy: 1)
                FragmentFill(listening: listening[i], read: Theme.accent, listen: Theme.listen)
                    .overlay(alignment: .topLeading) {
                        // The minutes read, on blocks big enough to hold them.
                        if b.width >= 34, b.height >= 22 {
                            VStack(alignment: .leading, spacing: 1) {
                                Text(TodayTimeline.minutesShort(seconds[i])).font(.caption.weight(.semibold))
                                // When it started, where there's room.
                                if b.width >= 64, b.height >= 40, i < starts.count {
                                    Text(PartTime.text(starts[i], calendar)).font(.caption2).opacity(0.8)
                                }
                            }
                            .monospacedDigit().foregroundStyle(Color.white.opacity(0.92))
                            .padding(.horizontal, 6).padding(.top, 4)
                        }
                    }
                    .frame(width: max(0, b.width), height: max(0, b.height))
                    .offset(x: b.minX, y: b.minY)
            }
        }
        .frame(maxWidth: .infinity, alignment: .topLeading)
        .frame(height: size.height, alignment: .topLeading)
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width = $0 }
        .accessibilityHidden(true)
    }
}

/// Which colour is which, with the minutes of each. Only where there was listening: a day of reading alone
/// needs no key.
struct ReadListenKey: View {
    let visits: [TodayTimeline.Visit]

    var body: some View {
        let heard = visits.reduce(0) { $0 + $1.listenSeconds }
        let read = max(0, visits.reduce(0) { $0 + $1.seconds } - heard)
        if heard > 0 {
            HStack(spacing: 18) {
                if read > 0 { Swatch(color: Theme.accent, text: "Reading \(TodayTimeline.minutesShort(read))") }
                Swatch(color: Theme.listen, text: "Listening \(TodayTimeline.minutesShort(heard))")
            }
            .accessibilityElement(children: .combine)
        }
    }
}

/// One part of the day as a bar across its fixed hours (morning 3am–noon and so on), a thin divider at each
/// hour, filled where you read. Square corners; nothing to tap.
private struct PartBar: View {
    let part: DayPart
    let range: ClosedRange<Date>
    let visits: [TodayTimeline.Visit]
    @State private var width: CGFloat = 0

    var body: some View {
        let total = visits.reduce(0) { $0 + $1.seconds }
        let hours = part.span.to - part.span.from
        VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .firstTextBaseline) {
                Text(part.name).font(.system(.subheadline, design: .serif).weight(.semibold))
                Text(part.hours).font(.caption).foregroundStyle(.secondary)
                Spacer()
                Text(visits.isEmpty ? "—" : TodayTimeline.minutesShort(total))
                    .font(.caption).foregroundStyle(.secondary).monospacedDigit()
            }
            ZStack(alignment: .leading) {
                Rectangle().fill(Color.primary.opacity(0.07))
                ForEach(Array(visits.enumerated()), id: \.offset) { _, v in
                    let f = TodayTimeline.frame(v, in: range, width: width, minWidth: 3)
                    Rectangle().fill(Theme.accent).frame(width: f.width).offset(x: f.x)
                    ForEach(Array(TodayTimeline.listenFrames(v, in: range, width: width, minWidth: 3).enumerated()), id: \.offset) { _, l in
                        Rectangle().fill(Theme.listen).frame(width: l.width).offset(x: l.x)
                    }
                }
                ForEach(1..<max(hours, 2), id: \.self) { h in
                    Rectangle().fill(Theme.paper.opacity(0.9)).frame(width: 1)
                        .offset(x: width * CGFloat(h) / CGFloat(hours) - 0.5)
                }
            }
            .frame(height: 22)
            .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width = $0 }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(part.name): " + (visits.isEmpty ? "no reading" : TodayTimeline.minutes(total)))
    }
}

/// Done, in glass where the system has it.
private struct DoneButton: View {
    let action: () -> Void
    var body: some View {
        if #available(iOS 26, macOS 26, *) {
            Button("Done", action: action).buttonStyle(.glass)
        } else {
            Button("Done", action: action).buttonStyle(.bordered)
        }
    }
}

/// Every sitting of the day on its own line: "6:19–6:26 · 6 min · 8 pages", with the book only on a day of
/// several. Which device doesn't matter.
private struct SittingList: View {
    let visits: [TodayTimeline.Visit]
    let showBooks: Bool
    let calendar: Calendar

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            ForEach(Array(visits.enumerated()), id: \.offset) { i, v in
                if i > 0 { Divider() }
                Text(row(v)).font(.callout).monospacedDigit()
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.vertical, 9)
            }
        }
    }

    private func row(_ v: TodayTimeline.Visit) -> String {
        let f = DateFormatter(); f.calendar = calendar; f.timeZone = calendar.timeZone; f.dateFormat = "h:mm"
        var parts = ["\(f.string(from: v.start))–\(v.live ? "now" : f.string(from: v.end))"]
        if showBooks, !v.books.isEmpty { parts.append(v.books.joined(separator: ", ")) }
        parts.append(TodayTimeline.minutes(v.seconds))
        if v.pages > 0 { parts.append("\(v.pages) \(v.pages == 1 ? "page" : "pages")") }
        return parts.joined(separator: " · ")
    }
}

/// "11:32am"
enum PartTime {
    static func text(_ d: Date, _ c: Calendar) -> String {
        let f = DateFormatter(); f.calendar = c; f.timeZone = c.timeZone; f.dateFormat = "h:mma"
        f.amSymbol = "am"; f.pmSymbol = "pm"
        return f.string(from: d)
    }
}
