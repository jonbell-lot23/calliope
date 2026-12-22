import AppKit
import SwiftUI

/// Where everything sits, on the shared 16-column grid. Home is a layer over the reader: the page text you
/// see on Home IS the reader's text, shifted right by whole columns to sit beside the cover, so Keep reading
/// slides it back without a single line moving vertically or rewrapping.
struct HomeLayout {
    let size: CGSize
    var grid: MacGrid { MacGrid(size: size) }
    var margin: CGFloat { grid.margin }
    var contentHeight: CGFloat { grid.contentHeight }

    // MARK: Read and Home

    var readerTextX: CGFloat { grid.textX }
    /// On Home the same measure sits three columns right (one in a narrow window): columns 7–16.
    var homeFirst: Int { grid.textFirst + (grid.columns == 16 ? 3 : 1) }
    var homeTextX: CGFloat { grid.x(homeFirst) }
    var shift: CGFloat { homeTextX - readerTextX }
    /// Home's cover fills columns 1 up to the gap before the text, as tall as a 2:3 cover allows.
    /// Top-aligned, leaving the bottom row for the Library button (level with Keep reading).
    var homeCover: CGRect {
        // Shrinks with the window but never disappears.
        var r = cover(in: 1, homeFirst - 2, maxHeight: contentHeight - Self.buttonRow, minHeight: 48)
        if r != .zero { r.origin.y = margin }
        return r
    }
    static let buttonRow: CGFloat = 34 + 20

    // MARK: Listen

    struct Listen { var cover: CGRect; var player: CGRect; var lyrics: CGRect; var title: Bool }
    static let playerHeight: CGFloat = 156

    /// Listen's four arrangements: cover and player | lyrics (50/50); cover and player centred (no text);
    /// lyrics over a centred player (no cover); just the player, centred (neither).
    func listen(cover showCover: Bool, text showText: Bool) -> Listen {
        let g = grid, wide = g.columns == 16
        let half = g.columns / 2
        let gap: CGFloat = 28, ph = Self.playerHeight
        func stack(_ a: Int, _ b: Int) -> (CGRect, CGRect) {
            // The largest centred, even span of columns whose 2:3 cover plus the player fits the height.
            var n = b - a + 1
            if (n % 2) != ((b - a + 1) % 2) { n -= 1 }
            var c = CGRect.zero
            while n >= 2 {
                let span = g.centred(n, in: a, b)
                let w = g.width(span.0, span.1)
                if w * 1.5 + gap + ph <= contentHeight { c = CGRect(x: g.x(span.0), y: 0, width: w, height: w * 1.5); break }
                n -= 2
            }
            if c == .zero {
                let h = contentHeight - gap - ph, w = h * 2 / 3
                let span = g.centred(2, in: a, b)
                c = CGRect(x: g.x(span.0) + (g.width(span.0, span.1) - w) / 2, y: 0, width: w, height: h)
            }
            let top = margin + (contentHeight - c.height - gap - ph) / 2
            c.origin.y = top
            let pw = max(c.width, g.width(1, wide ? 4 : 3))
            let player = CGRect(x: c.midX - pw / 2, y: c.maxY + gap, width: pw, height: ph)
            return (c, player)
        }
        switch (showCover, showText) {
        case (true, true):
            let (c, p) = stack(1, half)
            let lyrics = CGRect(x: g.x(half + (wide ? 2 : 1)), y: margin, width: g.width(half + (wide ? 2 : 1), wide ? 15 : g.columns), height: contentHeight)
            return Listen(cover: c, player: p, lyrics: lyrics, title: false)
        case (true, false):
            let (c, p) = stack(1, g.columns)
            return Listen(cover: c, player: p, lyrics: .zero, title: false)
        case (false, true):
            let span = g.centred(wide ? 6 : 6, in: 1, g.columns)
            let p = CGRect(x: g.x(span.0), y: size.height - margin - ph, width: g.width(span.0, span.1), height: ph)
            let lyrics = CGRect(x: g.x(wide ? 3 : 1), y: margin, width: g.width(wide ? 3 : 1, wide ? 14 : g.columns), height: contentHeight - ph - gap)
            return Listen(cover: .zero, player: p, lyrics: lyrics, title: false)
        case (false, false):
            let span = g.centred(wide ? 6 : 6, in: 1, g.columns)
            let p = CGRect(x: g.x(span.0), y: margin + (contentHeight - ph) / 2 + 30, width: g.width(span.0, span.1), height: ph)
            return Listen(cover: .zero, player: p, lyrics: .zero, title: true)
        }
    }

    /// A 2:3 cover filling columns a…b, or as tall as allowed, top-left on the column edge, centred vertically.
    func cover(in a: Int, _ b: Int, maxHeight: CGFloat, minHeight: CGFloat = 160) -> CGRect {
        guard b >= a else { return .zero }
        var w = grid.width(a, b), h = w * 1.5
        if h > maxHeight { h = maxHeight; w = h * 2 / 3 }
        guard h >= minHeight else { return .zero }
        return CGRect(x: grid.x(a), y: margin + (contentHeight - h) / 2, width: w, height: h)
    }
}

/// Home: the cover, the facts line and Keep reading, laid over the reader's own text.
struct HomeView: View {
    let layout: HomeLayout
    @Environment(AppModel.self) private var model
    @Environment(ReaderUI.self) private var ui
    @Environment(ActivityStore.self) private var activity

    var body: some View {
        let session = model.session
        ZStack(alignment: .topLeading) {
            if let s = session {
                HomeChrome(session: s, layout: layout)
            } else if model.store.books.isEmpty {
                empty.frame(width: layout.size.width, height: layout.size.height)
            }
            // ⌘L, with no visible link.
        }
        .frame(width: layout.size.width, height: layout.size.height, alignment: .topLeading)
        .onAppear(perform: choose)
        .onChange(of: model.store.books.count) { _, _ in if model.session == nil { choose() } }
    }

    private var empty: some View {
        VStack(spacing: 14) {
            Button("Add a Book…") { NotificationCenter.default.post(name: .calliopeImport, object: nil) }
                .buttonStyle(.borderedProminent).controlSize(.large)
            Button("Import a Folder of Books…") { NotificationCenter.default.post(name: .calliopeImportFolders, object: nil) }
                .buttonStyle(.link)
        }
        .font(HomeChrome.uiFont)
    }

    /// The book last read anywhere (this Mac's reading time or another device's saved place); failing that,
    /// the plan's first "Now" book; failing that, the newest saved place, or any book. It is opened quietly,
    /// so its text is already laid out at your place under Home.
    private func choose() {
        guard model.session == nil else { return }
        let store = model.store
        // The book you were in when Calliope last closed comes first.
        if let id = AppRoute.load()?.bookID, store.book(id) != nil { model.selectedBook = id; return }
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
        if let id = book?.id { model.selectedBook = id }
    }
}

/// The parts of Home that aren't the page: the cover, which slides off the left edge on Keep reading, and the
/// facts line and button, which fade where they are.
private struct HomeChrome: View {
    static let uiFont = Font.system(size: 13)
    let session: ReaderSession
    let layout: HomeLayout
    @Environment(AppModel.self) private var model
    @Environment(ReaderUI.self) private var ui
    @Environment(ActivityStore.self) private var activity

    var body: some View {
        let book = session.book
        let home = ui.showingHome
        let place = HomePlace(book: book, state: model.store.state(for: book.id), session: session, ui: ui,
                              averageSitting: activity.averageSitting(book: book.id))
        ZStack(alignment: .topLeading) {
            // Quiet bands so the facts line and the button sit on paper, not over text.
            VStack(spacing: 0) {
                Theme.paper.frame(height: layout.margin + 24)
                LinearGradient(colors: [Theme.paper, Theme.paper.opacity(0)], startPoint: .top, endPoint: .bottom)
                    .frame(height: 24)
                Spacer(minLength: 0)
                LinearGradient(colors: [Theme.paper.opacity(0), Theme.paper], startPoint: .top, endPoint: .bottom)
                    .frame(height: 40)
                Theme.paper.frame(height: layout.margin + 52)
            }
            .frame(width: layout.size.width, height: layout.size.height)
            .opacity(home ? 1 : 0)
            .allowsHitTesting(false)

            HStack(spacing: 10) {
                HomeFactsBlock(facts: place.facts, inline: true)
                if let r = recency(book) { Image(systemName: r.icon).foregroundStyle(.secondary).help(r.text) }
            }
            .font(Self.uiFont)
            .foregroundStyle(.secondary)
            .offset(x: layout.homeTextX, y: layout.margin)
            .opacity(home ? 1 : 0)

            // Another device has a place worth taking (further on, or more recent but earlier).
            if let o = model.syncOffers[book.id] {
                Button {
                    model.adoptPlace(o.state)
                    model.syncOffers[book.id] = nil
                } label: {
                    Label("Pick up where you left off on \(o.source)", systemImage: "arrow.down.forward.circle")
                }
                .buttonStyle(.link)
                .font(Self.uiFont)
                .offset(x: layout.homeTextX, y: layout.margin + 22)
                .opacity(home ? 1 : 0)
            }

            Button { ui.open(book.id, model: model) } label: {
                Text("Keep reading").font(Self.uiFont.weight(.semibold)).padding(.horizontal, 18).padding(.vertical, 3)
            }
            .buttonStyle(.borderedProminent).controlSize(.large)
            .keyboardShortcut(.defaultAction)
            .disabled(!home || ui.showingLibrary)
            .offset(x: layout.homeTextX, y: layout.size.height - layout.margin - 34)
            .opacity(home ? 1 : 0)

            // Under the cover, level with Keep reading: the same size, secondary.
            HStack(spacing: 10) {
                Button { ui.openLibrary() } label: {
                    Text("Library").font(Self.uiFont.weight(.semibold)).padding(.horizontal, 18).padding(.vertical, 3)
                }
                .keyboardShortcut("l")
                Button { ui.openActivity() } label: {
                    Label("Activity", systemImage: "chart.bar.xaxis").labelStyle(.iconOnly)
                        .font(Self.uiFont.weight(.semibold)).padding(.horizontal, 6).padding(.vertical, 3)
                }
                .help("Activity & Motivation (⇧⌘Y)")
                Button { ui.openTaste() } label: {
                    Label("Your taste", systemImage: "text.bubble").labelStyle(.iconOnly)
                        .font(Self.uiFont.weight(.semibold)).padding(.horizontal, 6).padding(.vertical, 3)
                }
                .help("Talk about your taste (⇧⌘T)")
            }
            .buttonStyle(.bordered).controlSize(.large)
            .disabled(!home || ui.showingPage)
            .offset(x: layout.homeCover == .zero ? layout.margin : layout.homeCover.minX, y: layout.size.height - layout.margin - 34)
            .opacity(home ? 1 : 0)
        }
        .frame(width: layout.size.width, height: layout.size.height, alignment: .topLeading)
        .allowsHitTesting(home)
    }

    private func recency(_ book: Book) -> (icon: String, text: String)? {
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

/// The facts line: chapter, and minutes left in it and in the book, at your speed.
@MainActor
struct HomePlace {
    var facts = HomeFacts()

    init(book: Book, state: ReadingState, session: ReaderSession?, ui: ReaderUI, averageSitting: Double? = nil) {
        facts.averageSitting = averageSitting
        let audioPlace = book.hasAudio && state.mode != .read
        let speed = max(state.speed, 0.5)
        guard let s = session, !s.isLoading, let text = s.text, !text.isEmpty else {
            if book.hasAudio, book.totalDuration > 0 {
                facts.bookLeft = (book.totalDuration - state.narratorTime) / speed
            }
            return
        }
        // The further of the reading place and the narrator, so Home never shows you somewhere behind.
        let reading = text.resolve(state.reading)
        let word = max(reading, s.narratorWord ?? 0)
        let atNarrator = audioPlace || (s.narratorWord ?? 0) > reading

        func time(_ w: Int) -> Double? { book.hasAudio ? s.time(forWord: w) : nil }
        let now = atNarrator ? state.narratorTime : (time(word) ?? 0)
        func left(from a: Double?, to b: Double?, words: Int) -> Double {
            if let a, let b { return max(0, b - a) / speed }
            return Double(max(0, words)) / 250 * 60
        }

        let chapters = ui.chapters(for: s)
        if let (i, _) = Chapters.locate(word, in: chapters, wordCount: text.words.count) {
            let pos = Chapters.position(i, in: chapters)
            facts.chapter = pos.number; facts.chapters = pos.of
            let start = chapters[i].firstWord
            let end = i + 1 < chapters.count ? chapters[i + 1].firstWord : text.words.count
            facts.chapterProgress = Double(word - start) / Double(max(1, end - start))
            let chapterEnd = i + 1 < chapters.count ? time(end) : book.totalDuration
            facts.chapterLeft = left(from: book.hasAudio ? now : nil, to: chapterEnd, words: end - word)
        }
        facts.bookLeft = left(from: book.hasAudio ? now : nil, to: book.hasAudio ? book.totalDuration : nil,
                              words: text.words.count - word)
    }

    static func minutes(_ seconds: Double) -> String {
        let m = Int((max(0, seconds) / 60).rounded())
        if m < 1 { return "Under a minute" }
        if m < 90 { return m == 1 ? "1 minute" : "\(m) minutes" }
        let h = Double(m) / 60
        return String(format: "%.1f hours", h).replacingOccurrences(of: ".0 ", with: " ")
    }
}
