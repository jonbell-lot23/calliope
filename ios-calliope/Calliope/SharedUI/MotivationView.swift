import Charts
import SwiftUI

/// Activity: one page that makes you want to beat your own records. The last five days as blocks up top,
/// then your records (each with how close you are), a year of reading days, this week against last,
/// and pages this year against last year's pace. One accent colour; text in the page's inks; labels on the
/// marks instead of legends.
struct MotivationView<Export: View>: View {
    @Environment(ActivityStore.self) private var activity
    @Environment(AppModel.self) private var model
    /// Columns for the records grid: more on a wide Mac window, two on a phone.
    var columns = 3
    /// Space between things, from the platform's grid.
    var gutter: CGFloat = 24
    @ViewBuilder var export: () -> Export
    @State private var yearWidth: CGFloat = 0

    static var calendar: Calendar { ActivityView.calendar }
    static var showRecords: Bool { false }

    var body: some View {
        let sittings = SittingSnapshot.build(activity.sessions).sittings
        // Books finished are what's marked finished now, so taking a finish back takes it out of every count.
        let finishedNow = model.finishedBooks.map { (title: $0.title, on: model.store.states[$0.id]?.finish?.finishedOn ?? .now) }
        let r = ReadingRecords.build(summary: activity.summary, log: activity.log, sittings: sittings, calendar: Self.calendar,
                                     finishedElsewhere: model.mind.finished ?? [], finishedNow: finishedNow.map(\.on))
        let year = Self.calendar.component(.year, from: .now)
        let books = YearBooks.counts(summary: activity.summary, mind: model.mind, year: year, calendar: Self.calendar,
                                     finishedNow: finishedNow)
        let stats = SittingStats(SittingSnapshot(updated: .now, sittings: sittings), includeListening: true, calendar: Self.calendar)
        VStack(alignment: .leading, spacing: gutter * 2) {
            RecentDays(sessions: activity.sessions, calendar: Self.calendar, reference: max(r.bestDay, r.today, 30),
                       sideBySide: columns >= 3, gutter: gutter)
            // This year's books, in Calliope and elsewhere (Apple Books, paper).
            // Side by side where they fit; one under the other on a phone.
            ViewThatFits(in: .horizontal) {
                HStack(alignment: .firstTextBaseline, spacing: gutter * 1.5) {
                    YearCount(value: books.started, label: "started in \(String(year))")
                    YearCount(value: books.finished, label: "finished in \(String(year))")
                }
                VStack(alignment: .leading, spacing: 4) {
                    YearCount(value: books.started, label: "started in \(String(year))")
                    YearCount(value: books.finished, label: "finished in \(String(year))")
                }
            }
            // Records and the day grid are hidden for now (kept, with their tests); flip this to bring them back.
            if Self.showRecords {
            VStack(alignment: .leading, spacing: 14) {
                Heading("Your records", detail: r.hasAnyReading ? "Each bar is how close you are today, this week or this year." : nil)
                LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: gutter, alignment: .top), count: columns),
                          alignment: .leading, spacing: gutter) {
                    ForEach(r.records) { RecordCard(record: $0) }
                }
            }
            VStack(alignment: .leading, spacing: 14) {
                // From the week of the first day read to now (the most recent weeks that fit, once there are
                // more): no empty months before you started. Few weeks get bigger squares, up to 26pt.
                let fits = max(1, Int((max(yearWidth, 200) + ActivityHeatmap.gap) / (11 + ActivityHeatmap.gap)))
                let weeks = ReadingSpan.weeks(days: activity.summary.days, calendar: Self.calendar, fitting: fits)
                let cell = yearWidth > 0 ? min(26, max(11, (yearWidth - ActivityHeatmap.gap * CGFloat(weeks - 1)) / CGFloat(weeks))) : 11
                Heading(weeks >= 26 ? "This year" : "Every day so far", detail: daysReadLine)
                ActivityHeatmap(days: activity.summary.days, calendar: Self.calendar, weeks: weeks, cell: cell)
                .frame(maxWidth: .infinity, alignment: .leading)
                .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { yearWidth = $0 }
            }
            }
            WeekChart(r: r).frame(maxWidth: .infinity, alignment: .leading)
            // Pages this year and the CSV button are off the page (the Mac keeps Export Activity in its menu).
            SixHourSessionChart(sittings: sittings, calendar: Self.calendar)
        }
        .tint(Theme.accent)
    }

    private var daysReadLine: String {
        let year = Self.calendar.component(.year, from: .now)
        let read = activity.summary.days.filter { $0.key.hasPrefix("\(year)-") && $0.value.seconds >= 60 }
        let n = read.count
        guard n > 0 else { return "Every day you read lights up a square." }
        let first = read.keys.compactMap { Streaks.date($0, calendar: Self.calendar) }.min()
        let f = DateFormatter(); f.calendar = Self.calendar; f.dateFormat = "d MMM"
        return "\(n) \(n == 1 ? "day" : "days") with reading" + (first.map { " since you started on \(f.string(from: $0))." } ?? " in \(year).")
    }
}

// MARK: pieces

private struct Heading: View {
    let text: String
    var detail: String?
    init(_ text: String, detail: String? = nil) { self.text = text; self.detail = detail }
    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(text).font(.system(.title2, design: .serif).weight(.semibold))
            if let detail { Text(detail).font(.callout).foregroundStyle(.secondary) }
        }
    }
}

/// A thin track that fills toward a record; past it, solid accent with a soft glow.
private struct RecordBar: View {
    let progress: Double
    let broken: Bool
    var height: CGFloat = 6

    var body: some View {
        GeometryReader { g in
            ZStack(alignment: .leading) {
                Capsule().fill(Color.primary.opacity(0.08))
                Capsule().fill(Theme.accent.opacity(broken ? 1 : 0.75))
                    .frame(width: max(progress > 0 ? height : 0, g.size.width * progress))
                    .shadow(color: broken ? Theme.accent.opacity(0.45) : .clear, radius: 6)
            }
        }
        .frame(height: height)
        .animation(.easeOut(duration: 0.6), value: progress)
    }
}

/// One record: the best as a big number, what you're on now, and how far to go.
private struct RecordCard: View {
    let record: ReadingRecords.Record

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
                // One line each: the label and the figure shrink a little rather than wrap in a narrow card.
                Text(record.title.uppercased()).font(.caption.weight(.semibold)).tracking(0.8).foregroundStyle(.secondary)
                    .lineLimit(1).minimumScaleFactor(0.7)
                if record.broken { Image(systemName: "sparkles").font(.caption).foregroundStyle(Theme.accent) }
            }
            Text(record.broken ? value(record.current) : (record.best > 0 ? value(record.best) : "—"))
                .font(.system(size: 34, weight: .semibold, design: .serif)).monospacedDigit()
                .lineLimit(1).minimumScaleFactor(0.6)
                .contentTransition(.numericText())
            RecordBar(progress: record.progress, broken: record.broken)
            Text(caption).font(.callout).foregroundStyle(record.broken ? Theme.accent : .secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(18)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Theme.card, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous)
            .strokeBorder(record.broken ? Theme.accent.opacity(0.5) : Color.primary.opacity(0.06)))
        .accessibilityElement(children: .combine)
    }

    private var now: String {
        switch record.id {
        case "day", "pages": "today"
        case "week": "this week"
        case "books": "this year"
        default: "now"
        }
    }

    private var caption: String {
        if record.broken {
            return record.best > 0 ? "New record \(now), past \(value(record.best))." : "Your first. Every one from here beats it."
        }
        if record.best > 0, record.current >= record.best {
            return "Level with your record \(now). A little more beats it."
        }
        if record.best == 0 { return record.current > 0 ? "\(value(record.current)) \(now), and counting." : "Set it \(now == "now" ? "today" : now)." }
        // Within a rounding of it ("0m to go"): level with it.
        if value(record.toGo, short: true).hasPrefix("0") { return "Level with your record \(now). A little more beats it." }
        let on = record.bestOn.map { " · \($0)" } ?? ""
        return "\(value(record.current)) \(now) · \(value(record.toGo, short: true)) to go\(on)"
    }

    private func value(_ v: Double, short: Bool = false) -> String {
        switch record.unit {
        case .minutes: Minutes.short(v)
        case .days: short ? "\(Int(v.rounded(.up)))d" : "\(Int(v)) \(Int(v) == 1 ? "day" : "days")"
        case .pages: "\(Int(v.rounded(.up))) \(Int(v) == 1 ? "page" : "pages")"
        case .books: "\(Int(v.rounded(.up))) \(Int(v) == 1 ? "book" : "books")"
        }
    }
}

enum Minutes {
    /// 18m, 1h 14m, 6h.
    static func short(_ m: Double) -> String {
        let n = Int(m.rounded())
        if n < 60 { return "\(n)m" }
        return n % 60 == 0 || n >= 600 ? "\(n / 60)h" : "\(n / 60)h \(n % 60)m"
    }
}

/// This week against last, day by day: this week in the accent, last week as a quiet gray beside it, each
/// named by its total rather than by a legend.
private struct WeekChart: View {
    let r: ReadingRecords
    @State private var picked: String?

    struct Bar: Identifiable { var id: String { "\(week)\(day)" }; var day: String; var week: String; var minutes: Double }

    var body: some View {
        // Read here, not in the chart: a Chart's contents don't redraw on their own when the theme changes.
        let accent = Theme.accent
        let bars = r.weekdayLabels.indices.flatMap { i in
            [Bar(day: r.weekdayLabels[i], week: "Last week", minutes: r.lastWeek[i]),
             Bar(day: r.weekdayLabels[i], week: "This week", minutes: r.thisWeek[i])]
        }
        let this = r.thisWeek.reduce(0, +), last = r.lastWeek.reduce(0, +)
        VStack(alignment: .leading, spacing: 14) {
            Heading("This week", detail: this > last && last > 0 ? "Already ahead of last week." :
                        last > 0 ? "\(Minutes.short(last - this)) to catch last week." : nil)
            HStack(spacing: 18) {
                Swatch(color: accent, text: "This week \(Minutes.short(this))")
                Swatch(color: Color.secondary.opacity(0.35), text: "Last week \(Minutes.short(last))")
            }
            Chart(bars) { b in
                BarMark(x: .value("Day", b.day), y: .value("Minutes", b.minutes), width: .ratio(0.8))
                    .position(by: .value("Week", b.week), axis: .horizontal, span: .ratio(0.9))
                    .foregroundStyle(b.week == "This week" ? accent : Color.secondary.opacity(0.35))
                    .clipShape(UnevenRoundedRectangle(topLeadingRadius: 4, topTrailingRadius: 4))
                    .annotation(position: .top, spacing: 2) {
                        if picked == b.day, b.minutes > 0 {
                            Text(Minutes.short(b.minutes)).font(.caption2).monospacedDigit().foregroundStyle(.secondary)
                        }
                    }
            }
            .chartXSelection(value: $picked)
            .chartLegend(.hidden)
            .chartYAxis {
                AxisMarks(position: .leading) { v in
                    AxisGridLine().foregroundStyle(Color.primary.opacity(0.06))
                    AxisValueLabel { if let m = v.as(Double.self) { Text(Minutes.short(m)).font(.caption2) } }
                }
            }
            .chartXAxis { AxisMarks { _ in AxisValueLabel().font(.caption) } }
            .frame(height: 180)
            .accessibilityLabel("Minutes read each day this week and last week")
        }
    }
}

/// Pages this year, cumulative, with last year's total as a dashed pace line to beat.
private struct PagesChart: View {
    let r: ReadingRecords

    var body: some View {
        // Read here, not in the chart: a Chart's contents don't redraw on their own when the theme changes.
        let accent = Theme.accent
        let soFar = r.pagesThisYear.last?.value ?? 0
        let pace = r.lastYearPages > 0 ? r.lastYearPages * Double(r.dayOfYear) / Double(r.daysInYear) : nil
        let projected = r.dayOfYear > 0 ? soFar * Double(r.daysInYear) / Double(r.dayOfYear) : 0
        VStack(alignment: .leading, spacing: 14) {
            Heading("Pages this year", detail: detail(soFar: soFar, pace: pace, projected: projected))
            Chart {
                ForEach(r.pagesThisYear, id: \.day) { p in
                    AreaMark(x: .value("Day", p.day), y: .value("Pages", p.value))
                        .foregroundStyle(LinearGradient(colors: [accent.opacity(0.18), accent.opacity(0.02)],
                                                        startPoint: .top, endPoint: .bottom))
                    LineMark(x: .value("Day", p.day), y: .value("Pages", p.value))
                        .foregroundStyle(accent).lineStyle(StrokeStyle(lineWidth: 2, lineCap: .round))
                }
                if let last = r.pagesThisYear.last, last.value > 0 {
                    PointMark(x: .value("Day", last.day), y: .value("Pages", last.value))
                        .foregroundStyle(accent).symbolSize(50)
                        .annotation(position: .topLeading, spacing: 4) {
                            Text("\(Int(last.value)) so far").font(.caption).monospacedDigit().foregroundStyle(.primary)
                        }
                }
                if r.lastYearPages > 0 {
                    LineMark(x: .value("Day", 1), y: .value("Pace", 0), series: .value("S", "pace"))
                        .foregroundStyle(Color.secondary).lineStyle(StrokeStyle(lineWidth: 1.5, dash: [4, 4]))
                    LineMark(x: .value("Day", r.daysInYear), y: .value("Pace", r.lastYearPages), series: .value("S", "pace"))
                        .foregroundStyle(Color.secondary).lineStyle(StrokeStyle(lineWidth: 1.5, dash: [4, 4]))
                        .annotation(position: .topTrailing, spacing: 2) {
                            Text("Last year \(Int(r.lastYearPages))").font(.caption).foregroundStyle(.secondary)
                        }
                }
            }
            .chartXScale(domain: 1...r.daysInYear)
            .chartXAxis {
                AxisMarks(values: [1, 91, 182, 274]) { v in
                    AxisValueLabel { Text(["Jan", "Apr", "Jul", "Oct"][[1, 91, 182, 274].firstIndex(of: v.as(Int.self) ?? 1) ?? 0]).font(.caption) }
                }
            }
            .chartYAxis {
                AxisMarks(position: .leading) { _ in
                    AxisGridLine().foregroundStyle(Color.primary.opacity(0.06))
                    AxisValueLabel().font(.caption2)
                }
            }
            .frame(height: 180)
            .accessibilityLabel("Pages read so far this year")
        }
    }

    private func detail(soFar: Double, pace: Double?, projected: Double) -> String {
        if soFar == 0 { return "Every page you turn in Calliope counts toward the year." }
        if let pace {
            return soFar >= pace ? "\(Int(soFar - pace)) pages ahead of last year’s pace."
                : "\(Int(pace - soFar)) pages behind last year’s pace. A good week closes it."
        }
        return "On pace for about \(Int(projected.rounded())) pages this year."
    }
}

private struct Swatch: View {
    let color: Color
    let text: String
    var body: some View {
        HStack(spacing: 6) {
            RoundedRectangle(cornerRadius: 2).fill(color).frame(width: 10, height: 10)
            Text(text).font(.caption).monospacedDigit().foregroundStyle(.secondary)
        }
    }
}

/// How long your sessions last, week by week: the average per week as bars, this week in the accent, with a
/// dashed line for your overall average. Named by numbers in the heading, not a legend.
private struct SessionChart: View {
    let stats: SittingStats

    struct Week: Identifiable { var id: Int; var minutes: Double; var current: Bool }

    var body: some View {
        // Read here, not in the chart: a Chart's contents don't redraw on their own when the theme changes.
        let accent = Theme.accent
        let weekly = stats.weekly(12)
        let weeks = weekly.enumerated().map { Week(id: $0.offset, minutes: $0.element ?? 0, current: $0.offset == weekly.count - 1) }
        let overall = SittingStats.mean(stats.all)
        VStack(alignment: .leading, spacing: 14) {
            VStack(alignment: .leading, spacing: 3) {
                Text("Average session").font(.system(.title2, design: .serif).weight(.semibold))
                Text(detail).font(.callout).foregroundStyle(.secondary)
            }
            if stats.isEmpty {
                Text("Each time you sit down to read becomes a session here. Longer sessions, week by week, are the trend to grow.")
                    .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            } else {
                Chart {
                    ForEach(weeks) { w in
                        BarMark(x: .value("Week", w.id), y: .value("Minutes", w.minutes), width: .ratio(0.7))
                            .foregroundStyle(w.current ? accent : accent.opacity(0.35))
                            .clipShape(UnevenRoundedRectangle(topLeadingRadius: 4, topTrailingRadius: 4))
                    }
                    if let overall {
                        RuleMark(y: .value("Average", overall))
                            .foregroundStyle(Color.secondary).lineStyle(StrokeStyle(lineWidth: 1.5, dash: [4, 4]))
                            .annotation(position: .top, alignment: .leading, spacing: 2) {
                                Text("Your average \(HomeFacts.sitting(overall))").font(.caption).foregroundStyle(.secondary)
                            }
                    }
                }
                .chartXAxis {
                    AxisMarks(values: [0, 11]) { v in
                        AxisValueLabel { Text((v.as(Int.self) ?? 0) == 11 ? "This week" : "12 weeks ago").font(.caption) }
                    }
                }
                .chartYAxis {
                    AxisMarks(position: .leading) { v in
                        AxisGridLine().foregroundStyle(Color.primary.opacity(0.06))
                        AxisValueLabel { if let m = v.as(Double.self) { Text(Minutes.short(m)).font(.caption2) } }
                    }
                }
                .frame(height: 160)
                .accessibilityLabel("Average session length for each of the last twelve weeks")
            }
        }
    }

    private var detail: String {
        let now = stats.weekAverage, before = stats.priorWeekAverage
        switch (now, before) {
        case let (n?, b?): return "\(HomeFacts.sitting(n)) this week · \(HomeFacts.sitting(b)) last week"
        case let (n?, nil): return "\(HomeFacts.sitting(n)) this week"
        case let (nil, b?): return "\(HomeFacts.sitting(b)) last week. Sit down today to start this week’s."
        default: return "Sessions of 20 seconds or more count; pauses under two minutes join them."
        }
    }
}

/// "17 books started in 2026": a figure and a word.
private struct YearCount: View {
    let value: Int
    let label: String
    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 6) {
            Text("\(value)").font(.system(size: 34, weight: .semibold, design: .serif)).monospacedDigit()
            Text((value == 1 ? "book " : "books ") + label).font(.system(.title3, design: .serif)).foregroundStyle(.secondary)
                .lineLimit(1).fixedSize()
        }
        .accessibilityElement(children: .combine)
    }
}

/// Average session length in six-hour blocks over the last seven days (midnight–6, 6–noon, noon–6, 6–midnight),
/// from every device's sittings. Blocks with no reading are gaps, not zeros; a dashed line for the average.
private struct SixHourSessionChart: View {
    let sittings: [Sitting]
    let calendar: Calendar

    var body: some View {
        // Read here, not in the chart: a Chart's contents don't redraw on their own when the theme changes.
        let accent = Theme.accent
        let blocks = SixHourBlocks.build(sittings, calendar: calendar)
        let overall = SixHourBlocks.average(sittings, calendar: calendar)
        VStack(alignment: .leading, spacing: 14) {
            VStack(alignment: .leading, spacing: 3) {
                Text("Average session").font(.system(.title2, design: .serif).weight(.semibold))
                Text(overall.map { "\(HomeFacts.sitting($0)) average · last 7 days" } ?? "No sessions in the last 7 days")
                    .font(.callout).foregroundStyle(.secondary)
            }
            if !blocks.isEmpty {
                Chart {
                    ForEach(blocks, id: \.start) { b in
                        BarMark(xStart: .value("From", b.start), xEnd: .value("To", b.start.addingTimeInterval(6 * 3600 - 900)),
                                y: .value("Minutes", b.minutes))
                            .foregroundStyle(accent)
                            .clipShape(UnevenRoundedRectangle(topLeadingRadius: 3, topTrailingRadius: 3))
                    }
                    if let overall {
                        RuleMark(y: .value("Average", overall))
                            .foregroundStyle(Color.secondary).lineStyle(StrokeStyle(lineWidth: 1.5, dash: [4, 4]))
                            .annotation(position: .top, alignment: .leading, spacing: 2) {
                                Text("Your average \(HomeFacts.sitting(overall))").font(.caption).foregroundStyle(.secondary)
                            }
                    }
                }
                .chartXScale(domain: SixHourBlocks.window(calendar: calendar))
                .chartXAxis {
                    AxisMarks(values: .stride(by: .hour, count: 6)) { v in
                        AxisTick(length: 3).foregroundStyle(Color.primary.opacity(0.15))
                        if let d = v.as(Date.self), calendar.component(.hour, from: d) == 0 {
                            AxisValueLabel { Text(d.formatted(.dateTime.weekday(.abbreviated))).font(.caption2) }
                        }
                    }
                }
                .chartYAxis {
                    AxisMarks(position: .leading) { v in
                        AxisGridLine().foregroundStyle(Color.primary.opacity(0.06))
                        AxisValueLabel { if let m = v.as(Double.self) { Text(Minutes.short(m)).font(.caption2) } }
                    }
                }
                .frame(height: 160)
                .accessibilityLabel("Average session length in six-hour blocks over the last seven days")
            }
        }
    }
}
