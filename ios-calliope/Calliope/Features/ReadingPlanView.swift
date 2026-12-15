import SwiftUI

/// The top of the library: the books being read now, with where each one is, and a way into the rest of the plan.
struct ReadingPlanSection: View {
    let plan: ReadingPlan
    let showAll: () -> Void

    var body: some View {
        Section {
            ForEach(plan.now) { PlanNowRow(item: $0) }
            Button(action: showAll) {
                HStack {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Up next").font(.subheadline.weight(.semibold))
                        Text(upNextLine).font(.caption).foregroundStyle(.secondary).lineLimit(2)
                    }
                    Spacer()
                    Image(systemName: "chevron.right").font(.footnote.weight(.semibold)).foregroundStyle(.tertiary)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .listRowBackground(Theme.card)
            if let k = plan.kobo {
                Button(action: showAll) {
                    HStack {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("On the Kobo").font(.subheadline.weight(.semibold))
                            Text(koboLine(k)).font(.caption).foregroundStyle(.secondary).lineLimit(2)
                        }
                        Spacer()
                        Image(systemName: "chevron.right").font(.footnote.weight(.semibold)).foregroundStyle(.tertiary)
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .listRowBackground(Theme.card)
            }
        } header: {
            Text("Reading plan")
        } footer: {
            if let n = plan.note { Text(n) }
        }
    }

    private var upNextLine: String {
        let titles = plan.next.prefix(3).map(\.title).joined(separator: " · ")
        return plan.next.count > 3 ? "\(titles) · and \(plan.next.count - 3) more" : titles
    }
}

func koboLine(_ k: ReadingPlan.Kobo) -> String {
    k.picks.isEmpty ? k.status : "\(k.status): \(k.picks.joined(separator: " · "))"
}

/// A book being read now: where it is on this phone, how long is left, and the line it is stopped at.
struct PlanNowRow: View {
    let item: ReadingPlan.Item
    @Environment(AppModel.self) private var model

    var body: some View {
        let book = ReadingPlan.book(for: item, in: model.store)
        let state = book.flatMap { model.store.states[$0.id] }
        VStack(alignment: .leading, spacing: 8) {
            Button {
                if let book { model.selectedBook = book.id }
            } label: {
                VStack(alignment: .leading, spacing: 4) {
                    if let role = item.role {
                        Text(role.uppercased()).font(.caption2.weight(.semibold)).tracking(1.2).foregroundStyle(Theme.accent)
                    }
                    Text(item.title).font(.system(.title3, design: .serif).weight(.semibold))
                    Text(item.author).font(.subheadline).foregroundStyle(.secondary)
                    progress(book, state)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .disabled(book == nil)
            .accessibilityHint(book == nil ? "" : "Opens the book, paused")

            if let seed = item.seed, let book, (state?.narratorTime ?? 0) + 60 < seed.seconds, model.session?.book.id != book.id {
                VStack(alignment: .leading, spacing: 4) {
                    Button { start(seed, book) } label: { Label(seed.label, systemImage: "arrow.right.circle") }
                        .buttonStyle(.bordered).controlSize(.small)
                    if let src = seed.source { Text(src).font(.caption2).foregroundStyle(.tertiary) }
                }
            }
        }
        .padding(.vertical, 4)
        .listRowBackground(Theme.card)
    }

    @ViewBuilder private func progress(_ book: Book?, _ s: ReadingState?) -> some View {
        if let book, book.hasAudio, let s, s.narratorTime > 1 {
            let total = max(book.totalDuration, 1)
            let pct = Int((min(s.narratorTime, total) / total * 100).rounded())
            ProgressView(value: min(1, s.narratorTime / total)).tint(Theme.accent).padding(.top, 2)
            Text("\(Clock.format(s.narratorTime)) of \(Clock.format(total)) · \(pct)%")
                .font(.subheadline).monospacedDigit()
            Text("About \(PlanTime.left((total - s.narratorTime) / max(s.speed, 0.5))) left at \(PlanTime.speed(s.speed))×")
                .font(.caption).foregroundStyle(.secondary)
            // The text place only means something in read mode: when listening, the audio place is the real one.
            if s.mode == .read, !s.reading.quote.isEmpty {
                Text("Stopped at “…\(s.reading.quote)…”").font(.caption).italic().foregroundStyle(.secondary)
            }
        } else if book != nil {
            Text("Not started on this phone").font(.caption).foregroundStyle(.secondary)
        } else {
            Text("Not on this phone yet").font(.caption).foregroundStyle(.secondary)
        }
        if let note = item.note { Text(note).font(.caption).foregroundStyle(.secondary) }
    }

    /// Jump to a place the reader reached somewhere else (the web reader, or a copy of the book that left the phone).
    /// Only offered when that place is further on than this phone's.
    private func start(_ seed: ReadingPlan.Seed, _ book: Book) {
        var s = model.store.state(for: book.id)
        s.narratorTime = seed.seconds
        if let sp = seed.speed { s.speed = sp }
        model.store.setState(s, immediately: true)
    }
}

enum PlanTime {
    static func left(_ seconds: Double) -> String {
        let m = Int((max(0, seconds) / 60).rounded())
        return m >= 60 ? "\(m / 60)h \(m % 60)m" : "\(m)m"
    }
    static func speed(_ v: Double) -> String { String(format: "%g", v) }
}

/// The whole plan: Now, Up next in order, the Kobo, and the books already loved.
struct ReadingPlanSheet: View {
    let plan: ReadingPlan
    @Environment(\.dismiss) private var dismiss
    @Environment(AppModel.self) private var model

    var body: some View {
        NavigationStack {
            List {
                Section("Now") { ForEach(plan.now) { PlanNowRow(item: $0) } }
                Section("Up next") {
                    ForEach(Array(plan.next.enumerated()), id: \.element.id) { i, it in PlanNextRow(n: i + 1, item: it) }
                }
                if let k = plan.kobo {
                    Section("On the Kobo") {
                        VStack(alignment: .leading, spacing: 4) {
                            Text(koboLine(k)).font(.subheadline)
                            if let n = k.note { Text(n).font(.caption).foregroundStyle(.secondary) }
                        }
                        .listRowBackground(Theme.card)
                    }
                }
                Section("Already read and loved") {
                    ForEach(plan.loved) { it in
                        VStack(alignment: .leading, spacing: 2) {
                            Text(it.title).font(.system(.body, design: .serif).weight(.semibold))
                            Text(it.author).font(.caption).foregroundStyle(.secondary)
                            if let w = it.why { Text("★ \(w)").font(.caption).foregroundStyle(Theme.accent) }
                        }
                        .listRowBackground(Theme.card)
                    }
                }
                Section { } footer: { Text("As of \(plan.asOf). Copied to this phone from the Mac; progress is read live from Calliope.") }
            }
            .scrollContentBackground(.hidden)
            .background(Theme.paper)
            .navigationTitle("Reading plan")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
            .onChange(of: model.selectedBook) { _, id in if id != nil { dismiss() } }
        }
    }
}

struct PlanNextRow: View {
    let n: Int
    let item: ReadingPlan.Item
    @Environment(AppModel.self) private var model

    var body: some View {
        let book = ReadingPlan.book(for: item, in: model.store)
        HStack(alignment: .top, spacing: 12) {
            Text("\(n)").font(.caption.weight(.semibold)).foregroundStyle(.white)
                .frame(width: 22, height: 22).background(Circle().fill(Theme.accent))
            VStack(alignment: .leading, spacing: 3) {
                Text(item.title).font(.system(.body, design: .serif).weight(.semibold))
                Text(item.author).font(.caption).foregroundStyle(.secondary)
                if item.suggested == true { Text("SUGGESTED").font(.caption2.weight(.semibold)).tracking(1).foregroundStyle(Theme.accent) }
                if let w = item.why { Text(w).font(.subheadline) }
                if let h = item.heads { Text(h).font(.caption).foregroundStyle(.orange) }
                if let book {
                    let t = model.store.states[book.id]?.narratorTime ?? 0
                    let total = max(book.totalDuration, 1)
                    Text(t > 1 ? "On this phone: \(Int((t / total * 100).rounded()))% in" : "On this phone, not started")
                        .font(.caption).foregroundStyle(.secondary)
                }
            }
        }
        .padding(.vertical, 4)
        .listRowBackground(Theme.card)
    }
}
