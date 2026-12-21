import AppKit
import SwiftUI

/// Your books, full window: recent books first, then what you're reading now, what's next, everything else
/// in Calliope, and what you've already read. Slides in from Home (the Library button, ⌘L); Back or Esc returns.
struct LibraryView: View {
    @Environment(AppModel.self) private var model
    @Environment(ReaderUI.self) private var ui
    @Environment(ActivityStore.self) private var activity

    var body: some View {
        GeometryReader { g in
        let grid = MacGrid(size: g.size)
        ScrollView {
            VStack(alignment: .leading, spacing: 44) {
                header
                if !recent.isEmpty { RecentGrid(books: recent) }
                if let plan = model.readingPlan, !plan.now.isEmpty { ReadingNow(plan: plan) }
                if let plan = model.readingPlan, !plan.next.isEmpty { UpNext(items: plan.next) }
                if !otherBooks.isEmpty { InCalliope(books: otherBooks) }
                ReadShelf()
                if !model.downloadableBooks.isEmpty { hosted }
            }
            .padding(.horizontal, grid.margin)
            .padding(.top, grid.margin + 28)
            .padding(.bottom, grid.margin)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .environment(\.macGrid, grid)
        }
        .background(Theme.paper)
    }

    /// Recently read or opened, newest first: this Mac's reading, the iPhone's places, and opens.
    private var recent: [Book] {
        func when(_ b: Book) -> Date {
            [activity.lastRead(b.id), ui.elsewhere[b.id]?.date, b.lastOpenedAt].compactMap { $0 }.max() ?? .distantPast
        }
        return Array(model.store.books.filter { when($0) > .distantPast }.sorted { when($0) > when($1) }.prefix(12))
    }

    private var header: some View {
        HStack(alignment: .firstTextBaseline, spacing: 14) {
            Button { ui.closeLibrary() } label: { Label("Back", systemImage: "chevron.left") }
                .buttonStyle(.borderless).keyboardShortcut(.cancelAction)
                .help("Back (Esc)")
            Text("Your books").font(.system(size: 30, weight: .semibold, design: .serif))
            Spacer()
            Menu {
                Button("Add Book…") { NotificationCenter.default.post(name: .calliopeImport, object: nil) }
                Button("Import a Folder of Books…") { NotificationCenter.default.post(name: .calliopeImportFolders, object: nil) }
                Divider()
                Button("Get Places from iPhone") { getPlaces() }
            } label: {
                Label("Add", systemImage: "plus")
            }
            .menuStyle(.button)
            .fixedSize()
        }
        .overlay(alignment: .bottomLeading) {
            if let n = ui.notice {
                Text(n).font(.callout).foregroundStyle(.secondary).offset(y: 26)
            }
        }
    }

    /// Books in Calliope that aren't already shown under Reading now.
    private var otherBooks: [Book] {
        let now = Set((model.readingPlan?.now ?? []).compactMap { ReadingPlan.book(for: $0, in: model.store)?.id })
        return model.store.books.filter { !now.contains($0.id) }.sorted { $0.title < $1.title }
    }

    private var hosted: some View {
        VStack(alignment: .leading, spacing: 10) {
            SectionTitle("Ready to download")
            ForEach(model.downloadableBooks) { CatalogRow(book: $0).frame(maxWidth: 420) }
        }
    }

    private func getPlaces() {
        ui.notice = "Reading places from your iPhone…"
        let dir = PlaceSyncer.folder(model.store.paths)
        Task { @MainActor in
            let msg = await Task.detached { await PlaceSyncer.fetchFromPhones(into: dir) }.value
            let changes = PlaceSyncer.apply(model: model, ui: ui)
            ui.notice = changes.isEmpty ? msg : msg + " " + changes.joined(separator: ". ") + "."
        }
    }
}

private struct SectionTitle: View {
    let text: String
    var detail: String?
    init(_ text: String, detail: String? = nil) { self.text = text; self.detail = detail }
    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            Text(text).font(.system(.title2, design: .serif).weight(.semibold))
            if let detail { Text(detail).foregroundStyle(.secondary) }
        }
    }
}

// MARK: Reading now

/// The plan's "now" books as three large covers, each with one plain sentence about where you are.
private struct ReadingNow: View {
    let plan: ReadingPlan
    @Environment(\.macGrid) private var grid

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            VStack(alignment: .leading, spacing: 6) {
                SectionTitle("Reading now")
                if let n = plan.note {
                    Text(n).font(.system(.body, design: .serif)).italic().foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true).frame(maxWidth: 620, alignment: .leading)
                }
            }
            HStack(alignment: .top, spacing: grid.column + 2 * grid.gutter) {
                ForEach(plan.now) { NowCard(item: $0) }
            }
        }
    }
}

private struct NowCard: View {
    let item: ReadingPlan.Item
    @Environment(\.macGrid) private var grid
    @Environment(AppModel.self) private var model
    @Environment(ReaderUI.self) private var ui
    @State private var hover = false

    var body: some View {
        let book = ReadingPlan.book(for: item, in: model.store)
        let state = book.flatMap { model.store.states[$0.id] }
        VStack(alignment: .leading, spacing: 10) {
            Button { if let book { ui.open(book.id, model: model) } } label: {
                PlanCover(title: item.title, author: item.author, book: book, size: CGSize(width: grid.width(1, 3), height: grid.width(1, 3) * 1.5))
                    .shadow(color: .black.opacity(hover ? 0.22 : 0.12), radius: hover ? 12 : 5, y: hover ? 6 : 3)
                    .scaleEffect(hover ? 1.02 : 1)
            }
            .buttonStyle(.plain)
            .disabled(book == nil)
            .onHover { h in withAnimation(.easeOut(duration: 0.15)) { hover = h } }
            if let role = item.role {
                Text(role.uppercased()).font(.caption2.weight(.semibold)).tracking(1.2).foregroundStyle(Theme.accent)
            }
            VStack(alignment: .leading, spacing: 2) {
                Text(item.title).font(.system(.title3, design: .serif).weight(.semibold)).lineLimit(2)
                Text(item.author).font(.callout).foregroundStyle(.secondary)
            }
            if let book {
                let p = Progress(book: book, state: state)
                if p.fraction > 0.005 { ThinBar(value: p.fraction).frame(width: grid.width(1, 3)) }
                Text(p.sentence).font(.callout)
            } else {
                Text("Not on this Mac yet").font(.callout).foregroundStyle(.secondary)
            }
            if let seed = item.seed, let book, (state?.narratorTime ?? 0) + 60 < seed.seconds {
                Button("Jump to \(formatTime(seed.seconds)), your furthest place") {
                    var s = model.store.state(for: book.id)
                    s.narratorTime = seed.seconds
                    if let sp = seed.speed { s.speed = sp }
                    model.store.setState(s, immediately: true)
                    ui.open(book.id, model: model)
                }
                .buttonStyle(.link).font(.callout).multilineTextAlignment(.leading)
                .help(seed.source ?? "")
            }
        }
        .frame(width: grid.width(1, 3), alignment: .leading)
        .help(item.why ?? "")
    }
}

// MARK: Up next

/// The rest of the plan, in order, as a row of covers. Why each one is there is a click away.
private struct UpNext: View {
    let items: [ReadingPlan.Item]
    @Environment(\.macGrid) private var grid

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            SectionTitle("Up next")
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(alignment: .top, spacing: grid.gutter) {
                    ForEach(Array(items.enumerated()), id: \.element.id) { i, it in NextCover(n: i + 1, item: it) }
                }
                .padding(.vertical, 8).padding(.leading, 8)
            }
            .padding(.leading, -8)
        }
    }
}

private struct NextCover: View {
    let n: Int
    let item: ReadingPlan.Item
    @Environment(\.macGrid) private var grid
    @Environment(AppModel.self) private var model
    @Environment(ReaderUI.self) private var ui
    @State private var showingWhy = false
    @State private var hover = false

    var body: some View {
        let book = ReadingPlan.book(for: item, in: model.store)
        VStack(alignment: .leading, spacing: 8) {
            ZStack(alignment: .topLeading) {
                PlanCover(title: item.title, author: item.author, book: book, size: CGSize(width: grid.width(1, 2), height: grid.width(1, 2) * 1.5))
                    .shadow(color: .black.opacity(hover ? 0.2 : 0.1), radius: hover ? 8 : 3, y: 2)
                    .opacity(book == nil ? 0.85 : 1)
                Text("\(n)").font(.caption2.weight(.bold)).foregroundStyle(.white)
                    .frame(width: 20, height: 20).background(Circle().fill(Theme.accent)).offset(x: -6, y: -6)
            }
            Text(item.title).font(.system(.callout, design: .serif).weight(.semibold)).lineLimit(3)
                .fixedSize(horizontal: false, vertical: true)
            Text(item.author).font(.caption).foregroundStyle(.secondary).lineLimit(1)
            Text(book == nil ? (item.suggested == true ? "Suggested" : "Not on this Mac") : "In Calliope")
                .font(.caption).foregroundStyle(book == nil ? .tertiary : .secondary)
        }
        .frame(width: grid.width(1, 2), alignment: .leading)
        .contentShape(Rectangle())
        .onHover { h in withAnimation(.easeOut(duration: 0.15)) { hover = h } }
        .onTapGesture {
            if let book { ui.open(book.id, model: model) } else { showingWhy = true }
        }
        .popover(isPresented: $showingWhy, arrowEdge: .bottom) {
            VStack(alignment: .leading, spacing: 10) {
                Text(item.title).font(.system(.title3, design: .serif).weight(.semibold))
                Text(item.author).foregroundStyle(.secondary)
                if let w = item.why { Text(w).fixedSize(horizontal: false, vertical: true) }
                if let h = item.heads { Text(h).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true) }
            }
            .padding(18)
            .frame(width: 320, alignment: .leading)
        }
        .help(book == nil ? "Why this one?" : "Open \(item.title)")
    }
}

// MARK: In Calliope

private struct InCalliope: View {
    let books: [Book]
    @Environment(\.macGrid) private var grid

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            SectionTitle("Also in Calliope")
            LazyVGrid(columns: Array(repeating: GridItem(.fixed(grid.width(1, 2)), spacing: grid.gutter, alignment: .top), count: grid.columns / 2), alignment: .leading, spacing: grid.gutter * 1.5) {
                ForEach(books) { LibraryCover(book: $0) }
            }
        }
    }
}

private struct LibraryCover: View {
    let book: Book
    @Environment(\.macGrid) private var grid
    @Environment(AppModel.self) private var model
    @Environment(ReaderUI.self) private var ui
    @State private var hover = false

    var body: some View {
        let p = Progress(book: book, state: model.store.states[book.id])
        Button { ui.open(book.id, model: model) } label: {
            VStack(alignment: .leading, spacing: 8) {
                CoverView(book: book, image: CoverStore.cachedCover(for: book.id))
                    .frame(width: grid.width(1, 2), height: grid.width(1, 2) * 1.5)
                    .shadow(color: .black.opacity(hover ? 0.22 : 0.1), radius: hover ? 8 : 3, y: 2)
                    .scaleEffect(hover ? 1.03 : 1)
                if p.fraction > 0.005 { ThinBar(value: p.fraction).frame(width: grid.width(1, 2)) }
                Text(book.title).font(.system(.callout, design: .serif).weight(.semibold)).lineLimit(2)
                Text(p.short).font(.caption).foregroundStyle(.secondary)
            }
            .frame(width: grid.width(1, 2), alignment: .leading)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { h in withAnimation(.easeOut(duration: 0.15)) { hover = h } }
        .contextMenu {
            Button("Show Files in Finder") { NSWorkspace.shared.activateFileViewerSelecting([model.store.paths.folder(for: book.id)]) }
            Divider()
            Button("Remove from Library", role: .destructive) { model.remove(book.id) }
        }
    }
}

// MARK: shared pieces

private struct ThinBar: View {
    let value: Double
    var body: some View {
        GeometryReader { g in
            ZStack(alignment: .leading) {
                Capsule().fill(Color.primary.opacity(0.1))
                Capsule().fill(Theme.accent).frame(width: g.size.width * min(1, max(0, value)))
            }
        }
        .frame(height: 3)
    }
}

/// How far through a book, in words a person would say.
struct Progress {
    var fraction = 0.0
    var timeLeft: Double?

    init(fraction: Double, timeLeft: Double?) { self.fraction = fraction; self.timeLeft = timeLeft }

    init(book: Book, state: ReadingState?) {
        guard let s = state else { return }
        fraction = PlaceSync.fraction(s, book: book)
        if book.hasAudio, book.totalDuration > 0 { timeLeft = (1 - fraction) * book.totalDuration / max(s.speed, 0.5) }
    }

    /// "Nearly done, about 20 minutes to go."
    var sentence: String {
        if fraction < 0.005 { return "Not started yet" }
        if fraction > 0.995 { return "Finished" }
        let start = fraction >= 0.85 ? "Nearly done" : fraction < 0.1 ? "Just started" : Self.fractionWords(fraction)
        guard let t = timeLeft else { return start }
        return "\(start), \(HumanTime.toGo(t))"
    }

    /// "A third of the way" / "Not started" — for small labels.
    var short: String {
        if fraction < 0.005 { return "Not started" }
        if fraction > 0.995 { return "Finished" }
        return fraction >= 0.85 ? "Nearly done" : fraction < 0.1 ? "Just started" : Self.fractionWords(fraction)
    }

    static func fractionWords(_ f: Double) -> String {
        switch f {
        case ..<0.2: return "A little way in"
        case ..<0.3: return "A quarter of the way"
        case ..<0.4: return "A third of the way"
        case ..<0.6: return "About halfway"
        case ..<0.7: return "Two thirds of the way"
        default: return "Three quarters of the way"
        }
    }
}

enum HumanTime {
    /// "about 20 minutes to go", "about three and a half hours to go".
    static func toGo(_ seconds: Double) -> String {
        let m = max(0, seconds) / 60
        if m < 2 { return "a minute or two to go" }
        if m < 55 { return "about \(Int((m / 5).rounded()) * 5 == 0 ? Int(m.rounded()) : Int((m / 5).rounded()) * 5) minutes to go" }
        if m < 80 { return "about an hour to go" }
        let halves = (m / 30).rounded()
        let whole = Int(halves) / 2, half = Int(halves) % 2 == 1
        let words = NumberFormatter.localizedString(from: NSNumber(value: whole), number: .spellOut)
        return "about \(words)\(half ? " and a half" : "") hours to go"
    }
}

/// Recent books as large covers across the grid (two columns each), each with a hairline and time left.
private struct RecentGrid: View {
    let books: [Book]
    @Environment(\.macGrid) private var grid

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            SectionTitle("Recent")
            LazyVGrid(columns: Array(repeating: GridItem(.fixed(grid.width(1, 2)), spacing: grid.gutter, alignment: .top),
                                     count: grid.columns / 2),
                      alignment: .leading, spacing: grid.gutter * 1.5) {
                ForEach(books) { RecentCover(book: $0) }
            }
        }
    }
}

private struct RecentCover: View {
    let book: Book
    @Environment(AppModel.self) private var model
    @Environment(ReaderUI.self) private var ui
    @Environment(\.macGrid) private var grid
    @State private var hover = false

    var body: some View {
        let state = model.store.states[book.id]
        let p = Progress(book: book, state: state)
        let w = grid.width(1, 2)
        Button { ui.open(book.id, model: model) } label: {
            VStack(alignment: .leading, spacing: 8) {
                CoverView(book: book, image: CoverStore.cachedCover(for: book.id))
                    .frame(width: w, height: w * 1.5)
                    .shadow(color: .black.opacity(hover ? 0.22 : 0.1), radius: hover ? 10 : 4, y: hover ? 6 : 2)
                    .scaleEffect(hover ? 1.02 : 1)
                ThinBar(value: p.fraction).frame(width: w)
                Text(timeLeft(p)).font(.caption).monospacedDigit().foregroundStyle(.secondary)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { h in withAnimation(.easeOut(duration: 0.15)) { hover = h } }
        .help(book.title)
    }

    private func timeLeft(_ p: Progress) -> String {
        if p.fraction > 0.995 { return "Finished" }
        guard let t = p.timeLeft else { return p.fraction < 0.005 ? "Not started" : "\(Int((p.fraction * 100).rounded()))%" }
        let m = Int((t / 60).rounded())
        return m >= 90 ? String(format: "%.1f h left", Double(m) / 60) : "\(max(1, m)) min left"
    }
}
