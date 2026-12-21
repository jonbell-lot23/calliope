import SwiftUI

/// The reading plan at the top of the sidebar: what is being read now, with where each book is on this Mac,
/// then Up next. The plan is a private reading-plan.json in Calliope's Application Support folder, never in
/// the app or the repository; with no file there is no section. Clicking a book that is here opens it.
struct MacReadingPlanSection: View {
    let plan: ReadingPlan
    @AppStorage("planNextExpanded") private var nextExpanded = true

    var body: some View {
        Section {
            ForEach(plan.now) { MacPlanNowRow(item: $0) }
            if let n = plan.note {
                Text(n).font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
        } header: {
            Text("Reading plan")
        }
        Section("Up next", isExpanded: $nextExpanded) {
            ForEach(Array(plan.next.enumerated()), id: \.element.id) { i, it in MacPlanNextRow(n: i + 1, item: it) }
            if let k = plan.kobo {
                VStack(alignment: .leading, spacing: 2) {
                    Text("On the Kobo").font(.caption.weight(.semibold))
                    Text(k.picks.isEmpty ? k.status : "\(k.status): \(k.picks.joined(separator: " · "))")
                        .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                }
                .padding(.vertical, 2)
            }
        }
    }
}

private struct MacPlanNowRow: View {
    let item: ReadingPlan.Item
    @Environment(AppModel.self) private var model
    @Environment(ReaderUI.self) private var ui

    var body: some View {
        let book = ReadingPlan.book(for: item, in: model.store)
        let state = book.flatMap { model.store.states[$0.id] }
        HStack(alignment: .top, spacing: 10) {
        PlanCover(title: item.title, author: item.author, book: book)
        VStack(alignment: .leading, spacing: 3) {
            if let role = item.role {
                Text(role.uppercased()).font(.caption2.weight(.semibold)).tracking(1).foregroundStyle(Theme.accent)
            }
            Text(item.title).font(.system(.body, design: .serif).weight(.semibold)).lineLimit(2)
            Text(item.author).font(.caption).foregroundStyle(.secondary)
            progress(book, state)
            if let w = item.why {
                Text(w).font(.caption).foregroundStyle(.secondary).lineLimit(2).help(w)
            }
            if let h = item.heads { Text(h).font(.caption).foregroundStyle(.orange).lineLimit(3).help(h) }
            if let n = item.note { Text(n).font(.caption).foregroundStyle(.secondary) }
            if let seed = item.seed, let book, (state?.narratorTime ?? 0) + 60 < seed.seconds, model.session?.book.id != book.id {
                Button { start(seed, book) } label: { Label(seed.label, systemImage: "arrow.right.circle") }
                    .buttonStyle(.bordered).controlSize(.small)
                    .help(seed.source ?? "")
            }
        }
        }
        .padding(.vertical, 4)
        .contentShape(Rectangle())
        .onTapGesture { if let book { ui.open(book.id, model: model) } }
        .opacity(book == nil ? 0.7 : 1)
        .help(book == nil ? "Not on this Mac yet" : "Open \(item.title)")
    }

    @ViewBuilder private func progress(_ book: Book?, _ s: ReadingState?) -> some View {
        if let book, book.hasAudio, let s, s.narratorTime > 1 {
            let total = max(book.totalDuration, 1)
            let pct = Int((min(s.narratorTime, total) / total * 100).rounded())
            ProgressView(value: min(1, s.narratorTime / total)).progressViewStyle(.linear).controlSize(.mini).tint(Theme.accent)
            Text("\(pct)% · about \(Self.left((total - s.narratorTime) / max(s.speed, 0.5))) left at \(String(format: "%g", s.speed))×")
                .font(.caption).monospacedDigit().foregroundStyle(.secondary)
        } else if book != nil {
            Text("Not started on this Mac").font(.caption).foregroundStyle(.secondary)
        } else {
            Text("Not on this Mac").font(.caption).foregroundStyle(.tertiary)
        }
    }

    /// A place reached elsewhere, offered only when it is further on than this Mac's.
    private func start(_ seed: ReadingPlan.Seed, _ book: Book) {
        var s = model.store.state(for: book.id)
        s.narratorTime = seed.seconds
        if let sp = seed.speed { s.speed = sp }
        model.store.setState(s, immediately: true)
        ui.open(book.id, model: model)
    }

    static func left(_ seconds: Double) -> String {
        let m = Int((max(0, seconds) / 60).rounded())
        return m >= 60 ? "\(m / 60)h \(m % 60)m" : "\(m)m"
    }
}

private struct MacPlanNextRow: View {
    let n: Int
    let item: ReadingPlan.Item
    @Environment(AppModel.self) private var model
    @Environment(ReaderUI.self) private var ui

    var body: some View {
        let book = ReadingPlan.book(for: item, in: model.store)
        HStack(alignment: .top, spacing: 8) {
            Text("\(n)").font(.caption2.weight(.semibold)).foregroundStyle(.white)
                .frame(width: 18, height: 18).background(Circle().fill(book == nil ? Color.secondary : Theme.accent))
            PlanCover(title: item.title, author: item.author, book: book)
            VStack(alignment: .leading, spacing: 2) {
                Text(item.title).font(.system(.callout, design: .serif).weight(.semibold)).lineLimit(2)
                Text(item.author).font(.caption).foregroundStyle(.secondary)
                if item.suggested == true {
                    Text("SUGGESTED").font(.caption2.weight(.semibold)).tracking(1).foregroundStyle(Theme.accent)
                }
                if let w = item.why { Text(w).font(.caption).foregroundStyle(.secondary).lineLimit(3).help(w) }
                if let h = item.heads { Text(h).font(.caption).foregroundStyle(.orange).lineLimit(3).help(h) }
                if let book {
                    let t = model.store.states[book.id]?.narratorTime ?? 0
                    let total = max(book.totalDuration, 1)
                    Text(t > 1 ? "On this Mac: \(Int((t / total * 100).rounded()))% in" : "On this Mac, not started")
                        .font(.caption).foregroundStyle(.secondary)
                } else {
                    Text("Not on this Mac").font(.caption).foregroundStyle(.tertiary)
                }
            }
        }
        .padding(.vertical, 3)
        .contentShape(Rectangle())
        .onTapGesture { if let book { ui.open(book.id, model: model) } }
    }
}
