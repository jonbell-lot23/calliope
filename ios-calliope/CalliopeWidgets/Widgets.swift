import SwiftUI
import WidgetKit

@main
struct CalliopeWidgets: WidgetBundle {
    var body: some Widget {
        AverageSittingWidget()
        RecentSittingsWidget()
        NextSittingWidget()
        SittingTrendWidget()
        SittingShapeWidget()
        FragmentsWidget()
    }
}

private func config<V: View>(_ kind: String, _ content: @escaping (SittingEntry) -> V) -> some WidgetConfiguration {
    AppIntentConfiguration(kind: kind, intent: SittingOptions.self, provider: SittingProvider()) { e in
        content(e).sittingBackground()
    }
}

// MARK: - Average sitting

struct AverageSittingWidget: Widget {
    var body: some WidgetConfiguration {
        config("calliope.sitting.average") { AverageSittingView(entry: $0) }
            .configurationDisplayName("Average sitting")
            .description("Minutes per sitting this week, against last week and your goal.")
            .supportedFamilies(Self.families)
    }

    static var families: [WidgetFamily] {
        #if os(iOS)
        [.systemSmall, .accessoryCircular, .accessoryRectangular, .accessoryInline]
        #else
        [.systemSmall]
        #endif
    }
}

struct AverageSittingView: View {
    let entry: SittingEntry
    @Environment(\.widgetFamily) private var family

    private var avg: Double? { entry.stats.weekAverage }

    var body: some View {
        switch family {
        #if os(iOS)
        case .accessoryCircular: circular
        case .accessoryRectangular: rectangular
        case .accessoryInline: Text(avg.map { "Avg sitting \(SittingFormat.short($0))" } ?? "No sittings this week")
        #endif
        default: small
        }
    }

    private var small: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text("Avg sitting").font(.label).foregroundStyle(.secondary)
            Spacer(minLength: 4)
            if let avg {
                BigMinutes(minutes: avg, size: 44)
                Text("\(entry.stats.weekCount) sittings · 7 days").font(.caption2).foregroundStyle(.secondary)
                if let d = deltaText(avg, entry.stats.priorWeekAverage) {
                    Text(d).font(.caption2.weight(.medium)).foregroundStyle(Palette.accent)
                }
                Spacer(minLength: 6)
                GoalBar(value: avg, goal: entry.goal)
            } else {
                EmptyNote(text: "No sittings this week yet.")
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }

    #if os(iOS)
    private var circular: some View {
        Gauge(value: min(avg ?? 0, entry.goal), in: 0...entry.goal) {
            Text("min")
        } currentValueLabel: {
            Text(avg.map(SittingFormat.number) ?? "–").font(.serif(16, .semibold))
        }
        .gaugeStyle(.accessoryCircularCapacity)
        .widgetAccentable()
    }

    private var rectangular: some View {
        VStack(alignment: .leading, spacing: 1) {
            Text("Avg sitting").font(.caption2.weight(.semibold)).widgetAccentable()
            Text(avg.map(SittingFormat.short) ?? "–").font(.serif(22, .semibold))
            Text(avg == nil ? "nothing this week" : "goal \(SittingFormat.short(entry.goal)) · \(entry.stats.weekCount) this week")
                .font(.caption2).foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
    #endif
}

// MARK: - Last 16 sittings

struct RecentSittingsWidget: Widget {
    var body: some WidgetConfiguration {
        config("calliope.sitting.recent") { RecentSittingsView(entry: $0) }
            .configurationDisplayName("Last 16 sittings")
            .description("Each recent sitting as a column, with your goal drawn across.")
            .supportedFamilies([.systemMedium, .systemLarge])
    }
}

struct RecentSittingsView: View {
    let entry: SittingEntry
    @Environment(\.widgetFamily) private var family

    var body: some View {
        let recent = entry.stats.recent(16)
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .firstTextBaseline) {
                Text("Last \(recent.count == 16 ? "16 " : "")sittings").font(.label).foregroundStyle(.secondary)
                Spacer()
                if let a = SittingStats.mean(recent), let m = SittingStats.median(recent) {
                    Text("avg \(SittingFormat.short(a)) · median \(SittingFormat.short(m))")
                        .font(.caption2.monospacedDigit()).foregroundStyle(.secondary)
                }
            }
            if recent.isEmpty {
                EmptyNote(text: "Read for a while and each sitting shows up here as a column.")
            } else {
                Columns(values: recent.map(\.minutes), goal: entry.goal, slots: 16)
            }
            if family == .systemLarge, !recent.isEmpty {
                Divider().overlay(Palette.rule)
                HStack(alignment: .top, spacing: 0) {
                    Figure(label: "This week", value: entry.stats.weekAverage.map(SittingFormat.short) ?? "–", note: "avg")
                    Figure(label: "Longest", value: entry.stats.weekLongest.map { SittingFormat.short($0.minutes) } ?? "–",
                           note: entry.stats.weekLongest?.book ?? " ")
                    Figure(label: "At goal", value: "\(entry.stats.weekReached(goal: entry.goal))/\(entry.stats.weekCount)",
                           note: "≥ \(SittingFormat.short(entry.goal))")
                }
            }
        }
    }
}

// MARK: - Last and next sitting

struct NextSittingWidget: Widget {
    var body: some WidgetConfiguration {
        config("calliope.sitting.next") { NextSittingView(entry: $0) }
            .configurationDisplayName("Next sitting")
            .description("Your last sitting, and a slightly longer one to aim for next.")
            .supportedFamilies([.systemSmall])
    }
}

struct NextSittingView: View {
    let entry: SittingEntry

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            if let last = entry.stats.last {
                Text("Last sitting").font(.label).foregroundStyle(.secondary)
                Text(SittingFormat.short(last.minutes)).font(.serif(24, .semibold)).monospacedDigit()
                Text(last.book ?? " ").font(.serif(11)).italic().foregroundStyle(.secondary).lineLimit(1)
                Spacer(minLength: 6)
                Rectangle().fill(Palette.rule).frame(height: 1)
                Spacer(minLength: 6)
                let typical = SittingStats.median(entry.stats.recent(10)) ?? 0
                Text(typical >= entry.goal ? "Keep above" : "Next, aim for").font(.label).foregroundStyle(Palette.accent)
                BigMinutes(minutes: entry.stats.nextTarget(goal: entry.goal), size: 34, tint: Palette.accent)
            } else {
                Text("Next sitting").font(.label).foregroundStyle(.secondary)
                Spacer()
                EmptyNote(text: "Start with five minutes.")
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }
}

// MARK: - Trend

struct SittingTrendWidget: Widget {
    var body: some WidgetConfiguration {
        config("calliope.sitting.trend") { SittingTrendView(entry: $0) }
            .configurationDisplayName("Sitting trend")
            .description("Average sitting length for each of the last 16 weeks.")
            .supportedFamilies([.systemMedium])
    }
}

struct SittingTrendView: View {
    let entry: SittingEntry

    var body: some View {
        let weeks = entry.stats.weekly(16)
        let known = weeks.compactMap { $0 }
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .firstTextBaseline) {
                Text("Avg sitting · 16 weeks").font(.label).foregroundStyle(.secondary)
                Spacer()
                if let first = known.first, let last = weeks.last ?? nil {
                    Text("\(SittingFormat.short(first)) → \(SittingFormat.short(last))")
                        .font(.caption2.monospacedDigit().weight(.medium)).foregroundStyle(Palette.accent)
                }
            }
            if known.isEmpty {
                EmptyNote(text: "Weeks fill in as you read.")
            } else {
                Columns(values: weeks.map { $0 ?? 0 }, goal: entry.goal, slots: 16, highlightLast: true)
            }
        }
    }
}

// MARK: - Shape

struct SittingShapeWidget: Widget {
    var body: some WidgetConfiguration {
        config("calliope.sitting.shape") { SittingShapeView(entry: $0) }
            .configurationDisplayName("Sitting lengths")
            .description("How the last 30 days' sittings spread from glances to long reads.")
            .supportedFamilies([.systemMedium])
    }
}

struct SittingShapeView: View {
    let entry: SittingEntry

    var body: some View {
        let counts = entry.stats.shape()
        let total = counts.reduce(0, +)
        let atGoal = entry.stats.window(days: 30).filter { $0.minutes >= entry.goal }.count
        let top = max(counts.max() ?? 1, 1)
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .firstTextBaseline) {
                Text("Sitting lengths · 30 days").font(.label).foregroundStyle(.secondary)
                Spacer()
                if total > 0 {
                    Text("\(Int((Double(atGoal) / Double(total) * 100).rounded()))% reach \(SittingFormat.short(entry.goal))")
                        .font(.caption2.weight(.medium)).foregroundStyle(Palette.accent)
                }
            }
            if total == 0 {
                EmptyNote(text: "Nothing in the last 30 days.")
            } else {
                HStack(alignment: .bottom, spacing: 6) {
                    ForEach(Array(SittingStats.buckets.enumerated()), id: \.offset) { i, b in
                        VStack(spacing: 3) {
                            Text("\(counts[i])").font(.caption2.monospacedDigit()).foregroundStyle(.secondary)
                            GeometryReader { g in
                                VStack {
                                    Spacer(minLength: 0)
                                    RoundedRectangle(cornerRadius: 2)
                                        .fill(b.from >= entry.goal ? Palette.accent
                                              : b.to <= entry.goal ? Palette.faint : Palette.accent.opacity(0.55))
                                        .frame(height: max(2, g.size.height * CGFloat(counts[i]) / CGFloat(top)))
                                }
                            }
                            Text(b.label).font(.system(size: 9).monospacedDigit()).foregroundStyle(.secondary)
                        }
                        .frame(maxWidth: .infinity)
                    }
                }
            }
        }
    }
}

// MARK: - Pieces

/// A big serif number with its unit: "4.2 min".
struct BigMinutes: View {
    let minutes: Double
    var size: CGFloat
    var tint: Color = .primary

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 3) {
            Text(SittingFormat.number(minutes)).font(.serif(size, .semibold)).monospacedDigit()
                .minimumScaleFactor(0.6).lineLimit(1)
            Text(SittingFormat.unit(minutes)).font(.serif(size * 0.32)).foregroundStyle(.secondary)
        }
        .foregroundStyle(tint)
    }
}

/// A hairline track filled toward the goal.
struct GoalBar: View {
    let value: Double
    let goal: Double

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            GeometryReader { g in
                ZStack(alignment: .leading) {
                    Capsule().fill(Palette.rule)
                    Capsule().fill(Palette.accent).frame(width: g.size.width * min(1, value / max(goal, 0.1)))
                }
            }
            .frame(height: 4)
            Text("goal \(SittingFormat.short(goal))").font(.system(size: 9)).foregroundStyle(.secondary)
        }
    }
}

/// Fixed slots of columns, newest at the right, with the goal as a dashed line. Columns at or past the goal
/// take the accent.
struct Columns: View {
    let values: [Double]
    let goal: Double
    let slots: Int
    var highlightLast = false

    var body: some View {
        GeometryReader { g in
            let top = max(values.max() ?? 0, goal) * 1.08
            let pad = slots - values.count
            let goalY = g.size.height * (1 - goal / top)
            ZStack(alignment: .topLeading) {
                HStack(alignment: .bottom, spacing: 3) {
                    ForEach(0..<slots, id: \.self) { i in
                        let v = i >= pad ? values[i - pad] : nil
                        RoundedRectangle(cornerRadius: 1.5)
                            .fill(color(v, last: i == slots - 1))
                            .frame(height: v.map { max(2, g.size.height * $0 / top) } ?? 2)
                            .frame(maxWidth: .infinity)
                            .opacity(v == nil ? 0.5 : 1)
                    }
                }
                .frame(maxHeight: .infinity, alignment: .bottom)
                Path { p in p.move(to: CGPoint(x: 0, y: goalY)); p.addLine(to: CGPoint(x: g.size.width, y: goalY)) }
                    .stroke(Palette.accent.opacity(0.7), style: StrokeStyle(lineWidth: 1, dash: [2, 3]))
            }
        }
    }

    private func color(_ v: Double?, last: Bool) -> Color {
        guard let v, v > 0 else { return Palette.rule }
        if v >= goal { return Palette.accent }
        if highlightLast && last { return Palette.accent.opacity(0.6) }
        return Color.primary.opacity(0.28)
    }
}

/// One labelled figure in a row of three.
struct Figure: View {
    let label: String
    let value: String
    let note: String

    var body: some View {
        VStack(alignment: .leading, spacing: 1) {
            Text(label).font(.label).foregroundStyle(.secondary)
            Text(value).font(.serif(20, .semibold)).monospacedDigit()
            Text(note).font(.caption2).foregroundStyle(.secondary).lineLimit(1)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

struct EmptyNote: View {
    let text: String
    var body: some View {
        Text(text).font(.serif(13)).italic().foregroundStyle(.secondary)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
    }
}
