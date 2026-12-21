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
                if !readingNow.isEmpty { RecentGrid(books: readingNow, note: model.readingPlan?.note) }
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

    /// Reading now: books in progress (started, not finished) or read lately, plus the plan's Now books,
    /// most recently read first, each once.
    private var readingNow: [Book] {
        func when(_ b: Book) -> Date {
            [activity.lastRead(b.id), ui.elsewhere[b.id]?.date, b.lastOpenedAt, model.store.states[b.id]?.updatedAt]
                .compactMap { $0 }.max() ?? .distantPast
        }
        let plan = Set((model.readingPlan?.now ?? []).compactMap { ReadingPlan.book(for: $0, in: model.store)?.id })
        let books = model.store.books.filter { b in
            let s = model.store.states[b.id]
            if PlaceSync.hiddenFromNow(s, lastRead: activity.lastRead(b.id)) || Finish.isFinished(s) { return false }
            let f = PlaceSync.furthestFraction(s, book: b)
            return plan.contains(b.id) || (f > 0.005 && f < 0.995)
        }
        return Array(books.sorted { when($0) > when($1) }.prefix(12))
    }

    private var header: some View {
        HStack(alignment: .firstTextBaseline, spacing: 14) {
            Text("Library").font(.system(size: 30, weight: .semibold, design: .serif))
                // Esc and ⌘[ leave the library; there's no Back button.
                .background {
                    Button("") { ui.closeLibrary() }.keyboardShortcut(.cancelAction).opacity(0)
                    Button("") { ui.closeLibrary() }.keyboardShortcut("[", modifiers: .command).opacity(0)
                }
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
        let now = Set(readingNow.map(\.id))
        return model.store.books.filter { !now.contains($0.id) && !model.isFinished($0.id) }.sorted { $0.title < $1.title }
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
                Text(model.coverLabel(book)).font(.caption).monospacedDigit().foregroundStyle(.secondary)
                    .frame(width: grid.width(1, 2), alignment: .trailing)
                Text(book.title).font(.system(.callout, design: .serif).weight(.semibold)).lineLimit(2)
                Text(p.short).font(.caption).foregroundStyle(.secondary)
            }
            .frame(width: grid.width(1, 2), alignment: .leading)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { h in withAnimation(.easeOut(duration: 0.15)) { hover = h } }
        .contextMenu {
            Button("Open") { ui.open(book.id, model: model) }
            FinishButton(book: book)
            Divider()
            Button("Show Files in Finder") { NSWorkspace.shared.activateFileViewerSelecting([model.store.paths.folder(for: book.id)]) }
            Divider()
            Button("Remove from Library", role: .destructive) { model.remove(book.id) }
        }
    }
}

// MARK: shared pieces

/// Mark as Finished / Mark as Not Finished, undoable (⌘Z). Not finished keeps the place and returns the
/// book to Reading now; finished moves it to the top of the Read shelf. Both sync.
struct FinishButton: View {
    let book: Book
    @Environment(AppModel.self) private var model
    @Environment(\.undoManager) private var undo

    var body: some View {
        let finished = model.isFinished(book.id)
        Button(finished ? "Mark as Not Finished" : "Mark as Finished") {
            FinishButton.toggle(book, model: model, undo: undo)
        }
    }

    static func toggle(_ book: Book, model: AppModel, undo: UndoManager?) {
        let finished = model.isFinished(book.id)
        let before = withAnimation { model.setFinished(book.id, !finished) }
        undo?.registerUndo(withTarget: model) { m in
            withAnimation { m.restoreFinish(book.id, before) }
        }
        undo?.setActionName(finished ? "Mark as Not Finished" : "Mark as Finished")
    }
}

/// A book finished in Calliope, on the Read shelf: its cover and the day it was finished.
struct FinishedCover: View {
    let book: Book
    @Environment(\.macGrid) private var grid
    @Environment(AppModel.self) private var model
    @Environment(ReaderUI.self) private var ui
    @State private var hover = false

    var body: some View {
        Button { ui.open(book.id, model: model) } label: {
            VStack(alignment: .trailing, spacing: 6) {
                CoverView(book: book, image: CoverStore.cachedCover(for: book.id))
                    .frame(width: grid.column, height: grid.column * 1.5)
                    .shadow(color: .black.opacity(hover ? 0.25 : 0.1), radius: hover ? 6 : 2, y: hover ? 3 : 1)
                Text(model.coverLabel(book).replacingOccurrences(of: "Finished ", with: ""))
                    .font(.caption2).monospacedDigit().foregroundStyle(.secondary)
            }
            .frame(width: grid.column)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { h in withAnimation(.easeOut(duration: 0.12)) { hover = h } }
        .help("\(book.title) — \(model.coverLabel(book))")
        .contextMenu {
            Button("Open") { ui.open(book.id, model: model) }
            FinishButton(book: book)
        }
    }
}


/// How far through a book, in words a person would say.
struct Progress {
    var fraction = 0.0
    var timeLeft: Double?

    init(fraction: Double, timeLeft: Double?) { self.fraction = fraction; self.timeLeft = timeLeft }

    init(book: Book, state: ReadingState?) {
        guard let s = state else { return }
        fraction = PlaceSync.furthestFraction(s, book: book)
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
    var note: String?
    @Environment(\.macGrid) private var grid

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            VStack(alignment: .leading, spacing: 6) {
                SectionTitle("Reading now")
                if let note {
                    Text(note).font(.callout).foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true).frame(maxWidth: grid.width(1, 10), alignment: .leading)
                }
            }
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
                Text(model.coverLabel(book)).font(.caption).monospacedDigit().foregroundStyle(.secondary)
                    .frame(width: grid.width(1, 2), alignment: .trailing)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { h in withAnimation(.easeOut(duration: 0.15)) { hover = h } }
        .help(book.title)
        .contextMenu {
            Button("Open") { ui.open(book.id, model: model) }
            Button("Remove from Reading now") { withAnimation { model.hideFromReadingNow(book.id) } }
            FinishButton(book: book)
        }
    }

}
