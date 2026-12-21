import AppKit
import SwiftUI
import UniformTypeIdentifiers

/// Reading › Activity…: a quiet page of how much you've read, in sentences, with a calendar of minutes per day.
struct ActivityView: View {
    @Environment(ActivityStore.self) private var activity
    static let title = Font.system(size: 15, weight: .semibold, design: .serif)
    static let body = Font.system(size: 13).monospacedDigit()
    static let small = Font.system(size: 11).monospacedDigit()

    var body: some View {
        let sum = activity.summary
        let cal = Self.calendar
        let today = Streaks.key(.now, calendar: cal)
        ScrollView {
            VStack(alignment: .leading, spacing: 28) {
                section("Lately") {
                    sentence(ActivityWords.today(sum.days[today]))
                    sentence(ActivityWords.period("This week", sum, from: Self.startKey(.weekOfYear), through: today))
                    sentence(ActivityWords.period("This month", sum, from: Self.startKey(.month), through: today))
                }
                section("Every day") {
                    ActivityHeatmap(days: sum.days, calendar: cal)
                }
                section("Habits") {
                    let log = activity.log
                    let streak = Streaks.current(log, calendar: cal), longest = Streaks.longest(log, calendar: cal)
                    sentence(ActivityWords.streak(current: streak, longest: longest))
                    sentence(Streaks.todayLine(streak: streak, todayCounts: Streaks.todayCounts(log, calendar: cal)))
                    if let s = ActivityWords.speed(sum.overall) { sentence(s) }
                    sentence(ActivityWords.allTime(sum))
                }
                let books = sum.books.values.filter { $0.totals.seconds >= 30 }
                    .sorted { ($0.lastRead ?? .distantPast) > ($1.lastRead ?? .distantPast) }
                if !books.isEmpty {
                    section("Books") {
                        ForEach(books, id: \.id) { b in
                            VStack(alignment: .leading, spacing: 2) {
                                Text(b.title).font(Self.title).lineLimit(2)
                                Text(ActivityWords.book(b)).font(Self.small).foregroundStyle(.secondary)
                            }
                            .padding(.bottom, 6)
                        }
                    }
                }
                if sum.overall.estimatedSeconds >= 60 {
                    Text(ActivityWords.estimatedNote(sum.overall)).font(Self.small).foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .padding(32)
            .frame(maxWidth: 680, alignment: .leading)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .background(Theme.paper)
        .tint(Theme.accent)
        .frame(minWidth: 520, minHeight: 480)
    }

    private func section<C: View>(_ title: String, @ViewBuilder _ content: () -> C) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title).font(Self.title)
            content()
        }
    }

    private func sentence(_ s: String) -> some View {
        Text(s).font(Self.body).fixedSize(horizontal: false, vertical: true).textSelection(.enabled)
    }

    static var calendar: Calendar {
        var c = ActivityCalendar.gregorian(.current)
        c.firstWeekday = Calendar.current.firstWeekday
        return c
    }

    static func startKey(_ unit: Calendar.Component) -> String {
        let c = calendar
        let start = c.dateInterval(of: unit, for: .now)?.start ?? .now
        return Streaks.key(start, calendar: c)
    }
}

/// Minutes per day for the last 26 weeks: one column per week, darker for more.
struct ActivityHeatmap: View {
    let days: [String: ActivityTotals]
    let calendar: Calendar
    static let weeks = 26
    static let cell: CGFloat = 11
    static let gap: CGFloat = 3

    var body: some View {
        let start = Self.firstDay(calendar)
        let todayStart = calendar.startOfDay(for: .now)
        VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .top, spacing: Self.gap) {
                ForEach(0..<Self.weeks, id: \.self) { w in
                    VStack(spacing: Self.gap) {
                        ForEach(0..<7, id: \.self) { d in
                            let date = calendar.date(byAdding: .day, value: w * 7 + d, to: start) ?? start
                            let t = days[Streaks.key(date, calendar: calendar)]
                            RoundedRectangle(cornerRadius: 2, style: .continuous)
                                .fill(date > todayStart ? Color.clear : Self.color(minutes: (t?.seconds ?? 0) / 60))
                                .frame(width: Self.cell, height: Self.cell)
                                .help(date > todayStart ? "" : ActivityWords.dayTip(date, t))
                        }
                    }
                }
            }
            HStack(spacing: 4) {
                Text("Less").font(ActivityView.small).foregroundStyle(.secondary)
                ForEach([0.0, 3, 10, 20, 45, 90], id: \.self) { m in
                    RoundedRectangle(cornerRadius: 2, style: .continuous).fill(Self.color(minutes: m))
                        .frame(width: Self.cell, height: Self.cell)
                }
                Text("More").font(ActivityView.small).foregroundStyle(.secondary)
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Minutes read each day over the last six months")
    }

    static func firstDay(_ c: Calendar) -> Date {
        let thisWeek = c.dateInterval(of: .weekOfYear, for: .now)?.start ?? c.startOfDay(for: .now)
        return c.date(byAdding: .weekOfYear, value: -(weeks - 1), to: thisWeek) ?? thisWeek
    }

    static func color(minutes m: Double) -> Color {
        switch m {
        case ..<0.5: Color.primary.opacity(0.07)
        case ..<5: Theme.accent.opacity(0.25)
        case ..<15: Theme.accent.opacity(0.45)
        case ..<30: Theme.accent.opacity(0.65)
        case ..<60: Theme.accent.opacity(0.85)
        default: Theme.accent
        }
    }
}

/// The sentences, kept apart from the view so they read the same everywhere.
enum ActivityWords {
    static func duration(_ s: Double) -> String {
        let m = Int((s / 60).rounded())
        if m < 1 { return "under a minute" }
        if m < 60 { return m == 1 ? "1 minute" : "\(m) minutes" }
        let h = m / 60, r = m % 60
        let hs = h == 1 ? "1 hour" : "\(h) hours"
        return r == 0 ? hs : "\(hs) \(r) min"
    }

    static func count(_ n: Int, _ one: String, _ many: String) -> String { n == 1 ? "1 \(one)" : "\(n.formatted()) \(many)" }

    static func details(_ t: ActivityTotals) -> [String] {
        var bits: [String] = []
        if t.pages > 0 { bits.append(count(t.pages, "page", "pages")) }
        if t.readSeconds >= 30, t.listenSeconds >= 30 {
            bits.append("\(duration(t.readSeconds)) reading and \(duration(t.listenSeconds)) listening")
        } else if t.listenSeconds >= 30 {
            bits.append("all of it listening")
        }
        if t.booksFinished > 0 { bits.append(count(t.booksFinished, "book finished", "books finished")) }
        return bits
    }

    static func today(_ t: ActivityTotals?) -> String {
        guard let t, t.seconds >= 30 else { return "Nothing yet today." }
        let d = details(t)
        return "Today, \(duration(t.seconds))" + (d.isEmpty ? "." : ": " + d.joined(separator: ", ") + ".")
    }

    static func period(_ label: String, _ sum: ActivitySummary, from: String, through: String) -> String {
        let t = sum.total(from: from, through: through)
        guard t.seconds >= 30 else { return "\(label), nothing yet." }
        let n = sum.days.filter { $0.key >= from && $0.key <= through && $0.value.seconds >= 30 }.count
        let d = details(t)
        return "\(label), \(duration(t.seconds)) on \(count(n, "day", "days"))" + (d.isEmpty ? "." : ": " + d.joined(separator: ", ") + ".")
    }

    static func streak(current: Int, longest: Int) -> String {
        if current == 0 { return longest > 0 ? "No streak right now. Your longest was \(count(longest, "day", "days"))." : "No streak yet." }
        if current >= longest { return "Your streak is \(count(current, "day", "days")), your longest yet." }
        return "Your streak is \(count(current, "day", "days")). Your longest was \(count(longest, "day", "days"))."
    }

    static func speed(_ t: ActivityTotals) -> String? {
        var bits: [String] = []
        if let w = t.wordsPerMinute { bits.append("read about \(Int(w.rounded())) words a minute") }
        if let s = t.averageSpeed { bits.append("listen at \(s.formatted(.number.precision(.fractionLength(0...2))))× on average") }
        guard !bits.isEmpty else { return nil }
        return "You " + bits.joined(separator: " and ") + "."
    }

    static func allTime(_ sum: ActivitySummary) -> String {
        let t = sum.overall
        guard t.seconds >= 30, let first = sum.days.keys.min(), let d = Streaks.date(first, calendar: ActivityView.calendar) else {
            return "Your reading will be counted here from now on."
        }
        var s = "Since \(d.formatted(.dateTime.day().month(.wide).year())), \(duration(t.seconds)) in \(count(t.sessions, "session", "sessions"))"
        if t.pages > 0 { s += ", \(count(t.pages, "page", "pages"))" }
        if t.booksFinished > 0 { s += ", \(count(t.booksFinished, "book finished", "books finished"))" }
        return s + "."
    }

    static func book(_ b: BookActivity) -> String {
        var bits = [duration(b.totals.seconds).capitalizedFirst]
        if b.totals.pages > 0 { bits.append(count(b.totals.pages, "page", "pages")) }
        if b.totals.listenSeconds >= 60 { bits.append("\(duration(b.totals.listenSeconds)) listening") }
        bits.append(count(b.days, "day", "days"))
        if let f = b.finishedOn, let d = Streaks.date(f, calendar: ActivityView.calendar) {
            bits.append("finished \(d.formatted(.dateTime.day().month(.abbreviated)))")
        } else if let l = b.lastRead {
            bits.append("last \(l.formatted(.dateTime.day().month(.abbreviated)))")
        }
        return bits.joined(separator: "  ·  ")
    }

    static func dayTip(_ date: Date, _ t: ActivityTotals?) -> String {
        let day = date.formatted(.dateTime.weekday(.abbreviated).day().month(.abbreviated))
        guard let t, t.seconds >= 30 else { return "\(day): nothing" }
        var s = "\(day): \(duration(t.seconds))"
        if t.pages > 0 { s += ", \(count(t.pages, "page", "pages"))" }
        if t.estimatedSeconds >= t.seconds / 2 { s += " (estimated)" }
        return s
    }

    static func estimatedNote(_ t: ActivityTotals) -> String {
        "\(duration(t.estimatedSeconds).capitalizedFirst) of this is estimated: from the daily totals kept before sessions were "
            + "recorded, and from the places your iPhone saved. Everything since is measured."
    }
}

private extension String {
    var capitalizedFirst: String { prefix(1).uppercased() + dropFirst() }
}

/// Reading › Export Activity (CSV)…
@MainActor
enum ActivityExporter {
    static func run(_ store: ActivityStore) {
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.commaSeparatedText]
        panel.nameFieldStringValue = "Calliope Activity \(Streaks.key(.now, calendar: ActivityView.calendar)).csv"
        panel.canCreateDirectories = true
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            try Data(store.csv().utf8).write(to: url, options: .atomic)
        } catch {
            NSAlert(error: error).runModal()
        }
    }
}
