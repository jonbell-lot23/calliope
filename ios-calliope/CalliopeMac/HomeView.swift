import AppKit
import SwiftUI

/// What opening Calliope shows: the book you're reading, big, beside the page you were on, so your eye can
/// pick the thread back up. One line of facts (chapter, minutes left) and one button. Nothing else.
/// Other books are ⌘L.
struct HomeView: View {
    @Environment(AppModel.self) private var model
    @Environment(ReaderUI.self) private var ui
    @Environment(ActivityStore.self) private var activity
    /// Chosen once per visit, so pre-opening the book can't reshuffle the page.
    @State private var heroID: UUID?

    /// The page text and the small UI line: the only two type styles on this screen.
    static let pageFont = Font.system(size: 19, design: .serif)
    static let uiFont = Font.system(size: 13)

    var body: some View {
        ZStack {
            Theme.paper.ignoresSafeArea()
            if let book = hero {
                HomeSpread(book: book)
            } else {
                empty
            }
            // ⌘L, with no visible link.
            Button("Other Books") { ui.showingLibrary = true }
                .keyboardShortcut("l").opacity(0).frame(width: 0, height: 0).accessibilityHidden(true)
        }
        .navigationTitle("")
        .onAppear(perform: choose)
        .onChange(of: model.store.books.count) { _, _ in if heroID == nil { choose() } }
    }

    private var hero: Book? { heroID.flatMap { model.store.book($0) } }

    private var empty: some View {
        VStack(spacing: 14) {
            Button("Add a Book…") { NotificationCenter.default.post(name: .calliopeImport, object: nil) }
                .buttonStyle(.borderedProminent).controlSize(.large)
            Button("Import a Folder of Books…") { NotificationCenter.default.post(name: .calliopeImportFolders, object: nil) }
                .buttonStyle(.link)
        }
        .font(Self.uiFont)
    }

    /// The book last read anywhere (this Mac's reading time or another device's saved place); failing that,
    /// the plan's first "Now" book; failing that, the newest saved place, or any book.
    private func choose() {
        let store = model.store
        var book: Book?
        var newest = Date.distantPast
        for b in store.books {
            let d = [activity.lastRead(b.id), ui.elsewhere[b.id]?.date].compactMap { $0 }.max()
            if let d, d > newest { newest = d; book = b }
        }
        if book == nil, let plan = model.readingPlan {
            book = plan.now.lazy.compactMap { ReadingPlan.book(for: $0, in: store) }.first
        }
        if book == nil {
            for b in store.books { if let s = store.states[b.id], s.updatedAt > newest { newest = s.updatedAt; book = b } }
        }
        if book == nil { book = store.books.first }
        heroID = book?.id
        // Open it quietly now, so its page and chapter can show and Keep reading is instant.
        if let id = book?.id, model.session?.book.id != id { model.selectedBook = id }
    }
}

/// Home's layout grid: 16 columns (8 in a narrow window) with one margin on every side.
struct HomeGrid {
    let size: CGSize
    var columns: Int { size.width < 820 ? 8 : 16 }
    var margin: CGFloat { (max(28, min(72, size.width * 0.045))).rounded() }
    var gutter: CGFloat { size.width < 820 ? 14 : 20 }
    var column: CGFloat { (size.width - 2 * margin - CGFloat(columns - 1) * gutter) / CGFloat(columns) }
    var contentHeight: CGFloat { size.height - 2 * margin }
    /// Left edge of column n (1-based).
    func x(_ n: Int) -> CGFloat { margin + CGFloat(n - 1) * (column + gutter) }
    /// Width of columns a...b inclusive.
    func width(_ a: Int, _ b: Int) -> CGFloat { CGFloat(b - a + 1) * column + CGFloat(b - a) * gutter }
    /// How many columns the cover takes so a 2:3 book fits the height between the margins.
    var coverColumns: Int {
        let want = contentHeight * 2 / 3
        let n = Int(((want + gutter) / (column + gutter)).rounded())
        return min(max(n, columns == 16 ? 4 : 3), columns == 16 ? 7 : 4)
    }
    var textFirst: Int { coverColumns + 2 }
    var textLast: Int { columns == 16 ? 15 : columns }
}

/// Columns drawn over Home to check alignment: hold ⌥, or `defaults write com.lot23.calliope.mac showGrid -bool YES`.
private struct GridOverlay: View {
    let grid: HomeGrid
    var body: some View {
        ZStack(alignment: .topLeading) {
            ForEach(1...grid.columns, id: \.self) { n in
                Rectangle().fill(Color.red.opacity(0.07))
                    .overlay(Rectangle().stroke(Color.red.opacity(0.25), lineWidth: 0.5))
                    .frame(width: grid.column, height: grid.contentHeight)
                    .offset(x: grid.x(n), y: grid.margin)
            }
        }
        .frame(width: grid.size.width, height: grid.size.height, alignment: .topLeading)
        .allowsHitTesting(false)
    }
}

/// Big cover on the left; the page you were on, the facts and Keep reading on the right, all on the grid.
private struct HomeSpread: View {
    let book: Book
    @Environment(AppModel.self) private var model
    @Environment(ReaderUI.self) private var ui
    @Environment(ActivityStore.self) private var activity
    @State private var optionHeld = false
    @State private var flagsMonitor: Any?

    var body: some View {
        let session = model.session?.book.id == book.id ? model.session : nil
        let place = HomePlace(book: book, state: model.store.state(for: book.id), session: session, ui: ui)
        GeometryReader { g in
            let grid = HomeGrid(size: g.size)
            ZStack(alignment: .topLeading) {
                CoverView(book: book, image: session?.cover ?? CoverStore.cachedCover(for: book.id))
                    .frame(width: grid.width(1, grid.coverColumns), height: grid.contentHeight)
                    .clipped()
                    .shadow(color: .black.opacity(0.18), radius: 24, y: 12)
                    .offset(x: grid.x(1), y: grid.margin)
                VStack(alignment: .leading, spacing: grid.gutter) {
                    facts(place)
                    PageView(paragraphs: place.page, current: place.current)
                        .frame(maxHeight: .infinity)
                    Button { ui.open(book.id, model: model) } label: {
                        Text("Keep reading").font(HomeView.uiFont.weight(.semibold)).padding(.horizontal, 18).padding(.vertical, 3)
                    }
                    .buttonStyle(.borderedProminent).controlSize(.large)
                    .keyboardShortcut(.defaultAction)
                }
                .frame(width: grid.width(grid.textFirst, grid.textLast), height: grid.contentHeight, alignment: .topLeading)
                .offset(x: grid.x(grid.textFirst), y: grid.margin)
                if optionHeld || UserDefaults.standard.bool(forKey: "showGrid") { GridOverlay(grid: grid) }
            }
            .frame(width: g.size.width, height: g.size.height, alignment: .topLeading)
        }
        // The grid runs to the window's top edge, so the empty title bar counts as margin like the other sides.
        .ignoresSafeArea(.container, edges: .top)
        .onAppear {
            flagsMonitor = NSEvent.addLocalMonitorForEvents(matching: .flagsChanged) { e in
                optionHeld = e.modifierFlags.contains(.option)
                return e
            }
        }
        .onDisappear { if let m = flagsMonitor { NSEvent.removeMonitor(m) }; flagsMonitor = nil }
    }

    /// "Chapter 8 of 12 · 9 minutes left in this chapter · 20 minutes left in the book", plus a small
    /// glyph saying where it was last read.
    private func facts(_ p: HomePlace) -> some View {
        HStack(spacing: 8) {
            Text(p.facts.joined(separator: "  ·  "))
            if let r = recency {
                Image(systemName: r.icon).help(r.text)
            }
        }
        .font(HomeView.uiFont)
        .foregroundStyle(.secondary)
    }

    private var recency: (icon: String, text: String)? {
        let f = RelativeDateTimeFormatter()
        f.unitsStyle = .full
        let here = activity.lastRead(book.id)
        if let e = ui.elsewhere[book.id], e.date > (here ?? .distantPast) {
            return ("iphone", "Last read on your iPhone \(f.localizedString(for: e.date, relativeTo: .now))")
        }
        if let here { return ("laptopcomputer", "Last read on this Mac \(f.localizedString(for: here, relativeTo: .now))") }
        return nil
    }
}

/// The paragraphs of the page you stopped on: yours in full ink, the rest softer, scrolled so it's in view.
private struct PageView: View {
    let paragraphs: [String]
    let current: Int?

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    ForEach(Array(paragraphs.enumerated()), id: \.offset) { i, p in
                        Text(p)
                            .font(HomeView.pageFont)
                            .lineSpacing(6)
                            .foregroundStyle(i == current ? Color.primary : Color.primary.opacity(0.55))
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .id(i)
                    }
                }
                .padding(.vertical, 36)
            }
            .scrollIndicators(.never)
            .mask(LinearGradient(stops: [.init(color: .clear, location: 0), .init(color: .black, location: 0.06),
                                         .init(color: .black, location: 0.9), .init(color: .clear, location: 1)],
                                 startPoint: .top, endPoint: .bottom))
            // After layout, so the marked paragraph really lands near the top, where the reader will show it.
            .task(id: paragraphs) {
                guard let c = current else { return }
                try? await Task.sleep(for: .milliseconds(30))
                proxy.scrollTo(c, anchor: UnitPoint(x: 0, y: 0.18))
            }
        }
    }
}

/// Where you are, worked out from the saved place and, once its text has loaded, the open session.
@MainActor
struct HomePlace {
    var facts: [String] = []
    var page: [String] = []
    var current: Int?

    init(book: Book, state: ReadingState, session: ReaderSession?, ui: ReaderUI) {
        let audioPlace = book.hasAudio && state.mode != .read
        let speed = max(state.speed, 0.5)
        guard let s = session, !s.isLoading, let text = s.text, !text.isEmpty else {
            if book.hasAudio, book.totalDuration > 0 {
                facts = [Self.minutes((book.totalDuration - state.narratorTime) / speed) + " left in the book"]
            }
            return
        }
        // The further of the reading place and the narrator, so Home never shows you somewhere behind.
        let reading = text.resolve(state.reading)
        let word = max(reading, s.narratorWord ?? 0)
        let atNarrator = audioPlace || (s.narratorWord ?? 0) > reading

        // Seconds into the audio at a word: the narrator's own time when listening, else via the alignment.
        func time(_ w: Int) -> Double? { book.hasAudio ? s.time(forWord: w) : nil }
        let now = atNarrator ? state.narratorTime : (time(word) ?? 0)
        func left(from a: Double?, to b: Double?, words: Int) -> Double {
            if let a, let b { return max(0, b - a) / speed }
            return Double(max(0, words)) / 250 * 60
        }

        let chapters = ui.chapters(for: s)
        if let (i, _) = Chapters.locate(word, in: chapters, wordCount: text.words.count) {
            let pos = Chapters.position(i, in: chapters)
            facts.append("Chapter \(pos.number) of \(pos.of)")
            let end = i + 1 < chapters.count ? chapters[i + 1].firstWord : text.words.count
            let chapterEnd = i + 1 < chapters.count ? time(end) : book.totalDuration
            facts.append(Self.minutes(left(from: book.hasAudio ? now : nil, to: chapterEnd, words: end - word)) + " left in this chapter")
        }
        facts.append(Self.minutes(left(from: book.hasAudio ? now : nil, to: book.hasAudio ? book.totalDuration : nil,
                                        words: text.words.count - word)) + " left in the book")

        // The page you stopped on, as the reader lays it out.
        if let flow = s.flow, let pi = flow.paragraph(forWord: word) {
            let pg = flow.paragraphs[pi].page
            var lo = pi, hi = pi
            while lo > 0, flow.paragraphs[lo - 1].page == pg, pi - lo < 12 { lo -= 1 }
            while hi + 1 < flow.paragraphs.count, flow.paragraphs[hi + 1].page == pg, hi - pi < 12 { hi += 1 }
            // A short page reads better with a little of what came before.
            if hi - lo < 2 { lo = max(0, lo - 2) }
            page = (lo...hi).map { (flow.string as NSString).substring(with: flow.paragraphs[$0].range) }
            current = pi - lo
        } else {
            page = [text.passage(around: word, before: 60, after: 120)]
            current = 0
        }
    }

    static func minutes(_ seconds: Double) -> String {
        let m = Int((max(0, seconds) / 60).rounded())
        if m < 1 { return "Under a minute" }
        if m < 90 { return m == 1 ? "1 minute" : "\(m) minutes" }
        let h = Double(m) / 60
        return String(format: "%.1f hours", h).replacingOccurrences(of: ".0 ", with: " ")
    }
}
