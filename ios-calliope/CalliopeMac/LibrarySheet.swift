import AppKit
import SwiftUI

/// Your books, full window: recent books first, then what you're reading now, what's next, everything else
/// in Calliope, and what you've already read. Slides in from Home (the Library button, ⌘L); Back or Esc returns.
struct LibraryView: View {
    @Environment(AppModel.self) private var model
    @Environment(ReaderUI.self) private var ui
    @Environment(ActivityStore.self) private var activity

    var body: some View {
        // One screen, nothing to scroll: the book you're reading on the left; on the right, big covers of
        // what's current and what's next, and a box to ask. Past reading (Read, finished, everything else in
        // Calliope) isn't shown here; its views stay in this file for later.
        GeometryReader { g in
            let grid = MacGrid(size: g.size)
            VStack(alignment: .leading, spacing: 28) {
                header
                LibraryHero(current: current, upcoming: upcoming, height: g.size.height - grid.margin * 2 - 28 - 64)
            }
            .padding(.horizontal, grid.margin)
            .padding(.top, grid.margin + 28)
            .padding(.bottom, grid.margin)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .environment(\.macGrid, grid)
        }
        .background(Theme.paper)
    }

    /// What's current and what's next, in order: other books in progress, then books pinned On my mind,
    /// then the reading plan's Up next, each once.
    private var upcoming: [ShelfItem] {
        var out: [ShelfItem] = [], seen = Set<String>()
        func key(_ t: String) -> String { MindList.key(title: t, author: "") }
        if let c = current { seen.insert(key(c.title)) }
        for b in readingNow where seen.insert(key(b.title)).inserted { out.append(ShelfItem(title: b.title, author: b.author, book: b, upNext: false)) }
        for p in model.mind.pins where seen.insert(key(p.title)).inserted {
            let b = model.store.books.first { key($0.title) == key(p.title) }
            guard model.showsUpcoming(title: p.title, book: b?.id) else { continue }
            out.append(ShelfItem(title: p.title, author: p.author, book: b, upNext: true))
        }
        for it in model.readingPlan?.next ?? [] where seen.insert(key(it.title)).inserted {
            let b = ReadingPlan.book(for: it, in: model.store)
            guard model.showsUpcoming(title: it.title, book: b?.id) else { continue }
            out.append(ShelfItem(title: it.title, author: it.author, book: b, upNext: true))
        }
        return out
    }

    /// The book you're reading: the one most recently read on any device (this Mac's reading, or a place
    /// saved on the other device), not just whichever happens to be open here.
    private var current: Book? { readingNow.first }

    /// Reading now: books in progress (started, not finished) or read lately, plus the plan's Now books,
    /// most recently read first, each once.
    private var readingNow: [Book] {
        func when(_ b: Book) -> Date {
            [activity.lastRead(b.id), ui.elsewhere[b.id]?.date, model.syncSeen[b.id]?.date, model.store.states[b.id]?.updatedAt]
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
            // No focus ring: it sat as a bright outline around Add whenever the Library showed.
            .focusEffectDisabled()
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
        .contextMenu {
            if let book { Button("Open") { ui.open(book.id, model: model) } }
            MindButton(title: item.title, author: item.author)
        }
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
            MindButton(title: book.title, author: book.author)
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
            MindButton(title: book.title, author: book.author)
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
    @Environment(\.macGrid) private var grid

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            SectionTitle("Also reading")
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
            Button("Mark as not interested") { withAnimation { _ = model.removeFromLibrary(title: book.title, author: book.author, book: book.id, reading: true) } }
            FinishButton(book: book)
            MindButton(title: book.title, author: book.author)
        }
    }

}


// MARK: Hero

/// A book on the right of the Library: one in progress, or one coming up.
struct ShelfItem: Identifiable {
    var title: String
    var author: String
    var book: Book?
    var upNext: Bool
    var id: String { MindList.key(title: title, author: "") }
}

/// The Library: the book you're reading on the left, large, as on Home; on the right, big covers of what's
/// current and coming up, as many as fit without scrolling, and a box to ask what to read next.
private struct LibraryHero: View {
    let current: Book?
    let upcoming: [ShelfItem]
    let height: CGFloat
    @Environment(\.macGrid) private var grid
    @Environment(AppModel.self) private var model
    @Environment(ReaderUI.self) private var ui
    @Environment(ActivityStore.self) private var activity
    @State private var question = ""
    @State private var hover = false
    /// A cover being dragged toward Remove or Finish, and where the pointer is (in "library" space).
    @State private var drag: Dragging?
    /// The last Remove or Finish, offered for Undo for a few seconds.
    @State private var undo: LibraryUndo?
    @State private var undoShown = 0

    struct Dragging { var item: ShelfItem; var reading: Bool; var at: CGPoint }
    enum Target { case remove, finish }

    /// Where everything sits on the grid.
    struct Layout {
        var heroW: CGFloat, heroH: CGFloat, gap: CGFloat, rightW: CGFloat
        var coverW: CGFloat, across: Int, rows: Int
        static let ask: CGFloat = 40
        static let facts: CGFloat = 150
    }

    private var layout: Layout {
        // On the grid: the book you are reading spans columns 1–4 (1–3 of 8); the covers fill columns 5–16
        // (4–8), one gutter after it and a gutter apart. The hero's cover top lines up with the first row;
        // its Keep reading row with the ask box at the bottom.
        // Four columns: the cover keeps its full width with where-you-are under it, still on the grid.
        let heroCols = grid.columns >= 16 ? 4 : 3
        // The covers start one gutter after the hero (no empty column), so the alley matches the gaps
        // between covers; five across (two in a narrow window) share the rest of the columns exactly.
        let firstCover = heroCols + 1
        let across = grid.columns >= 16 ? 5 : 2
        let badge: CGFloat = 20
        let span = grid.width(firstCover, grid.columns)
        let coverW = min((span - grid.gutter * CGFloat(across - 1)) / CGFloat(across), (height - Layout.ask - grid.gutter - badge) / 1.5)
        let rowH = coverW * 1.5 + badge + grid.gutter
        let rows = max(1, Int((height - Layout.ask) / rowH))
        let heroW = grid.width(1, heroCols)
        // The hero's cover ends where the last row of covers does, its progress line level with their badges.
        let rowsBottom = CGFloat(rows) * (coverW * 1.5 + badge) + CGFloat(rows - 1) * grid.gutter
        // Room under the cover for where you are in the book (chapter, time left), as Home used to show.
        let heroH = min(heroW * 1.5, rowsBottom - Layout.facts)
        return Layout(heroW: heroW, heroH: heroH, gap: grid.gutter,
                      rightW: grid.width(firstCover, grid.columns), coverW: coverW, across: across, rows: rows)
    }

    var body: some View {
        let l = layout
        let total = l.heroW + l.gap + l.rightW
        HStack(alignment: .top, spacing: 0) {
            heroColumn(l)
            Color.clear.frame(width: l.gap, height: 1)     // the alley: one gutter, like the gaps between covers
            coversColumn(l)
        }
        .coordinateSpace(name: "library")
        // While a cover is dragged, Remove and Finish slide in from the right edge, over the covers (which
        // stay where they are). The cover follows the pointer.
        .overlay(alignment: .topTrailing) {
            if drag != nil { targets(l, total: total).transition(.move(edge: .trailing).combined(with: .opacity)) }
        }
        .overlay(alignment: .topLeading) {
            if let d = drag {
                ghost(d.item).position(d.at).allowsHitTesting(false)
            }
        }
        .overlay(alignment: .bottom) {
            if let u = undo { undoToast(u).transition(.move(edge: .bottom).combined(with: .opacity)).padding(.bottom, Layout.ask + grid.gutter) }
        }
        .task(id: undoShown) {
            guard undo != nil else { return }
            try? await Task.sleep(for: .seconds(5))
            if !Task.isCancelled { withAnimation(.easeOut(duration: 0.25)) { undo = nil } }
        }
    }

    // MARK: Drag to Remove or Finish

    private func targetWidth(_ l: Layout) -> CGFloat { min(240, max(160, l.coverW * 1.25)) }

    /// Which target the pointer is over: the right-hand strip, top half Remove, bottom half Finish (only for
    /// a book in Calliope).
    private func target(at p: CGPoint, _ l: Layout, total: CGFloat, item: ShelfItem) -> Target? {
        guard p.x >= total - targetWidth(l) else { return nil }
        return p.y < height / 2 ? .remove : .finish
    }

    private func dragGesture(_ item: ShelfItem, reading: Bool, _ l: Layout) -> some Gesture {
        DragGesture(minimumDistance: 6, coordinateSpace: .named("library"))
            .onChanged { v in
                if drag == nil {
                    withAnimation(.spring(duration: 0.3, bounce: 0.15)) { drag = Dragging(item: item, reading: reading, at: v.location) }
                } else {
                    drag?.at = v.location
                }
            }
            .onEnded { v in
                let t = target(at: v.location, l, total: l.heroW + l.gap + l.rightW, item: item)
                withAnimation(.spring(duration: 0.35, bounce: 0.1)) { drag = nil }
                if let t { act(t, item, reading: reading) }
            }
    }

    /// Mark as complete (.finish) or Mark as not interested (.remove), from the menu or a drag; Undo for 5 s.
    private func act(_ t: Target, _ item: ShelfItem, reading: Bool) {
        withAnimation(.spring(duration: 0.35, bounce: 0.1)) {
            switch t {
            case .remove: show(model.removeFromLibrary(title: item.title, author: item.author, book: item.book?.id, reading: reading))
            case .finish: show(model.finishFromLibrary(title: item.title, author: item.author, book: item.book?.id))
            }
        }
    }

    private func show(_ u: LibraryUndo) {
        undo = u
        undoShown += 1
    }

    private func targets(_ l: Layout, total: CGFloat) -> some View {
        let over = drag.flatMap { target(at: $0.at, l, total: total, item: $0.item) }
        return VStack(spacing: grid.gutter) {
            targetPill("Not interested", symbol: "minus.circle", tint: Color(red: 0.62, green: 0.36, blue: 0.33), on: over == .remove)
            targetPill("Complete", symbol: "checkmark.circle.fill", tint: Theme.accent, on: over == .finish)
        }
        .frame(width: targetWidth(l), height: height)
    }

    private func targetPill(_ label: String, symbol: String, tint: Color, on: Bool) -> some View {
        VStack(spacing: 10) {
            Image(systemName: symbol).font(.system(size: 30, weight: .regular))
            Text(label).font(.system(size: 17, weight: .semibold))
        }
        .foregroundStyle(on ? Color.white : tint)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(RoundedRectangle(cornerRadius: 18, style: .continuous).fill(on ? tint : Theme.card))
        .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous).strokeBorder(tint.opacity(on ? 0 : 0.35), lineWidth: 1.5))
        .shadow(color: .black.opacity(on ? 0.18 : 0.08), radius: on ? 14 : 8, y: 4)
        .scaleEffect(on ? 1.03 : 1)
        .animation(.spring(duration: 0.2), value: on)
    }

    private func ghost(_ item: ShelfItem) -> some View {
        Group {
            if let b = item.book { CoverView(book: b) } else {
                PlanCover(title: item.title, author: item.author, book: nil, size: CGSize(width: 96, height: 144))
            }
        }
        .frame(width: 96, height: 144)
        .shadow(color: .black.opacity(0.3), radius: 14, y: 8)
        .rotationEffect(.degrees(-3))
        .opacity(0.95)
    }

    private func undoToast(_ u: LibraryUndo) -> some View {
        HStack(spacing: 14) {
            Text(u.message).lineLimit(1)
            Button("Undo") {
                model.undo(u)
                if u.kind == .finished || u.kind == .finishedElsewhere, !CollectionWriter.undo(title: u.title) {
                    // The collection write may still be on its way; try once more shortly.
                    Task { try? await Task.sleep(for: .seconds(1.5)); _ = CollectionWriter.undo(title: u.title) }
                }
                withAnimation(.easeOut(duration: 0.2)) { undo = nil }
            }
            .buttonStyle(.plain).fontWeight(.semibold).foregroundStyle(Theme.accent)
        }
        .font(.callout)
        .padding(.horizontal, 18).padding(.vertical, 11)
        .background(.regularMaterial, in: Capsule())
        .shadow(color: .black.opacity(0.14), radius: 10, y: 4)
    }

    @ViewBuilder private func heroColumn(_ l: Layout) -> some View {
        VStack(alignment: .leading, spacing: grid.gutter) {
            if let b = current {
                // Left on the column edge, with the facts under it (narrower than the column when capped by height).
                CoverView(book: b)
                    .frame(width: min(l.heroW, l.heroH / 1.5), height: l.heroH)
                    .shadow(color: .black.opacity(hover ? 0.24 : 0.16), radius: hover ? 16 : 12, y: 8)
                    .opacity(drag?.item.id == ShelfItem(title: b.title, author: b.author, book: b, upNext: false).id ? 0.35 : 1)
                    .contentShape(Rectangle())
                    .onTapGesture { ui.open(b.id, model: model) }
                    .gesture(dragGesture(ShelfItem(title: b.title, author: b.author, book: b, upNext: false), reading: true, l))
                .onHover { h in withAnimation(.easeOut(duration: 0.15)) { hover = h } }
                .help("Open \(b.title)")
                .contextMenu {
                    let item = ShelfItem(title: b.title, author: b.author, book: b, upNext: false)
                    Button("Mark as complete") { act(.finish, item, reading: true) }
                    Button("Mark as not interested") { act(.remove, item, reading: true) }
                    Divider()
                    Button("Open") { ui.open(b.id, model: model) }
                    MindButton(title: b.title, author: b.author)
                }
                Group {
                    if let s = model.session, s.book.id == b.id {
                        HomeFactsBlock(facts: HomePlace(book: b, state: model.store.state(for: b.id), session: s, ui: ui,
                                                        averageSitting: activity.averageSitting(book: b.id)).facts)
                    } else {
                        Text(model.coverLabel(b)).font(.callout).monospacedDigit().foregroundStyle(.secondary)
                    }
                }
                .frame(width: l.heroW, alignment: .leading)
                .contentShape(Rectangle())
                .onTapGesture { ui.open(b.id, model: model) }
                Spacer(minLength: 0)
            } else {
                Text("Nothing on the go. Pick a book on the right to start.").foregroundStyle(.secondary)
                Spacer(minLength: 0)
            }
        }
        .frame(width: l.heroW, height: height, alignment: .topLeading)
    }

    @ViewBuilder private func coversColumn(_ l: Layout) -> some View {
        let shown = Array(upcoming.prefix(l.across * l.rows))
        VStack(alignment: .leading, spacing: 0) {
            if upcoming.isEmpty {
                Text("Right-click a book to keep it on your mind; your next books appear here.").foregroundStyle(.secondary)
            }
            LazyVGrid(columns: Array(repeating: GridItem(.fixed(l.coverW), spacing: grid.gutter, alignment: .top), count: l.across),
                      alignment: .leading, spacing: grid.gutter) {
                ForEach(shown) { item in
                    ShelfCover(item: item, width: l.coverW,
                               complete: { act(.finish, item, reading: !item.upNext) },
                               notInterested: { act(.remove, item, reading: !item.upNext) })
                        .opacity(drag?.item.id == item.id ? 0.35 : 1)
                        .gesture(dragGesture(item, reading: !item.upNext, l))
                }
            }
            Spacer(minLength: 0)
            AskBox(question: $question) { ask() }.frame(height: Layout.ask)
        }
        .frame(width: l.rightW, height: height, alignment: .topLeading)
    }

    private func ask() {
        let q = question.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !q.isEmpty else { return }
        model.tasteQuestion = q
        question = ""
        ui.openTaste()
    }

    /// The biggest covers that fit the space with everything showing; if they can't all fit at a sensible
    /// size, as many as fit.
    static func fit(count: Int, width: CGFloat, height: CGFloat, gap: CGFloat) -> (columns: Int, width: CGFloat, capacity: Int) {
        let label: CGFloat = 22
        // Every arrangement that shows them all: take the one with the biggest covers.
        var all: (columns: Int, width: CGFloat, capacity: Int)?
        for cols in 1...7 {
            let rows = Int((Double(max(count, 1)) / Double(cols)).rounded(.up))
            let w = min((width - gap * CGFloat(cols - 1)) / CGFloat(cols),
                        ((height - gap * CGFloat(rows - 1)) / CGFloat(rows) - label) / 1.5)
            if w >= 110, w > (all?.width ?? 0) { all = (cols, w, cols * rows) }
        }
        if let all { return all }
        // Too many to show at a good size: covers of about 130pt, as many as fit.
        let cols = max(1, Int((width + gap) / (130 + gap)))
        let w = (width - gap * CGFloat(cols - 1)) / CGFloat(cols)
        let rows = max(1, Int((height + gap) / (w * 1.5 + label + gap)))
        return (cols, min(w, ((height - gap * CGFloat(rows - 1)) / CGFloat(rows) - label) / 1.5), cols * rows)
    }
}

/// A big cover on the right: just the cover, with a small percentage or "Up next".
private struct ShelfCover: View {
    let item: ShelfItem
    let width: CGFloat
    /// Mark as complete / Mark as not interested, done by the Library (which offers Undo).
    var complete: () -> Void = {}
    var notInterested: () -> Void = {}
    @Environment(AppModel.self) private var model
    @Environment(ReaderUI.self) private var ui
    @State private var hover = false

    var body: some View {
        let book = item.book
        VStack(alignment: .trailing, spacing: 6) {
            Group {
                if let book { CoverView(book: book) } else {
                    PlanCover(title: item.title, author: item.author, book: nil, size: CGSize(width: width, height: width * 1.5))
                }
            }
            .frame(width: width, height: width * 1.5)
            .clipShape(RoundedRectangle(cornerRadius: 3, style: .continuous))
            .shadow(color: .black.opacity(hover ? 0.22 : 0.12), radius: hover ? 10 : 5, y: 3)
            .scaleEffect(hover ? 1.015 : 1)
            Text(badge.isEmpty ? " " : badge).font(.caption).monospacedDigit().foregroundStyle(.secondary)
                .frame(width: width, height: 14, alignment: .trailing)
        }
        .frame(width: width)
        .contentShape(Rectangle())
        .onHover { h in withAnimation(.easeOut(duration: 0.15)) { hover = h } }
        .onTapGesture { if let book { ui.open(book.id, model: model) } }
        .help(item.title)
        .contextMenu {
            Button("Mark as complete", action: complete)
            Button("Mark as not interested", action: notInterested)
            Divider()
            if let book { Button("Open") { ui.open(book.id, model: model) } }
            MindButton(title: item.title, author: item.author)
            if let i = model.mind.pins.firstIndex(where: { $0.id == MindList.key(title: item.title, author: item.author) || MindList.key(title: $0.title, author: "") == item.id }), i > 0 {
                Button("Move to Front") { withAnimation { model.moveMind(from: [i], to: 0) } }
            }
        }
    }

    private var badge: String {
        if let book = item.book, PlaceSync.hasRealProgress(model.store.states[book.id]) {
            return PlaceSync.percentLabel(PlaceSync.furthestFraction(model.store.states[book.id], book: book))
        }
        return item.upNext ? "Up next" : ""
    }
}

/// A one-line box: ask the taste chat what to read next.
struct AskBox: View {
    @Binding var question: String
    let submit: () -> Void
    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: "text.bubble").foregroundStyle(.secondary)
            TextField("Ask about what to read next…", text: $question)
                .textFieldStyle(.plain)
                .onSubmit(submit)
        }
        .padding(.horizontal, 14).padding(.vertical, 10)
        .background(Theme.card, in: Capsule())
        .overlay(Capsule().strokeBorder(Color.primary.opacity(0.08)))
    }
}

/// Add to / Remove from On my mind, for any cover's menu.
struct MindButton: View {
    let title: String
    let author: String
    @Environment(AppModel.self) private var model
    var body: some View {
        Button(model.onMind(title, author) ? "Remove from On my mind" : "Add to On my mind") {
            withAnimation { model.toggleMind(title, author) }
        }
    }
}
