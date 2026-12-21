import AppKit
import SwiftUI

/// Where Home puts things, worked out from the window size. Home is a layer over the reader: the page text
/// you see on Home IS the reader's text, shifted right to sit beside the cover. Keep reading slides it back
/// to centre, so not a single line moves vertically or rewraps.
struct HomeLayout {
    let size: CGSize
    /// One margin on every side.
    var margin: CGFloat { (max(28, min(72, size.width * 0.045))).rounded() }
    /// The reader's measure and its left edge when centred (see FlowReaderView's inset and ReaderShell's rail inset).
    static let measure: CGFloat = 680
    static let railInset: CGFloat = 18
    var readerTextX: CGFloat { Self.railInset + max(36, (size.width - Self.railInset - Self.measure) / 2) }
    /// On Home the text sits against the right margin.
    var homeTextX: CGFloat { max(readerTextX, size.width - margin - Self.measure) }
    var shift: CGFloat { homeTextX - readerTextX }
    var contentHeight: CGFloat { size.height - 2 * margin }
    /// The player column's left edge, against the right margin.
    var playerX: CGFloat { size.width - margin - PlayerColumn.width }
    /// Listen: cover | text | player, the text just left of the player.
    var listenTextX: CGFloat { playerX - 40 - Self.measure }
    /// Both: the centred text, nudged left only if the window is too narrow to clear the player.
    var bothShift: CGFloat { min(0, playerX - 40 - Self.measure - readerTextX) }
    /// The cover fills the height between the margins, as far as the room left of the text allows.
    func coverSize(textX: CGFloat) -> CGSize {
        let room = textX - margin - 56
        let h = min(contentHeight, room * 3 / 2)
        return h < 160 ? .zero : CGSize(width: h * 2 / 3, height: h)
    }
    /// Listen with the text hidden: the cover as large as Home's, centred left of the player.
    var bareCover: CGSize {
        let h = min(contentHeight, (playerX - margin - 56) * 3 / 2)
        return CGSize(width: h * 2 / 3, height: h)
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
            Button("Other Books") { ui.showingLibrary = true }
                .keyboardShortcut("l").opacity(0).frame(width: 0, height: 0).accessibilityHidden(true)
                .disabled(!ui.showingHome)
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
        let place = HomePlace(book: book, state: model.store.state(for: book.id), session: session, ui: ui)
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

            HStack(spacing: 8) {
                Text(place.facts.joined(separator: "  ·  "))
                if let r = recency(book) { Image(systemName: r.icon).help(r.text) }
            }
            .font(Self.uiFont)
            .foregroundStyle(.secondary)
            .offset(x: layout.homeTextX, y: layout.margin)
            .opacity(home ? 1 : 0)

            Button { ui.open(book.id, model: model) } label: {
                Text("Keep reading").font(Self.uiFont.weight(.semibold)).padding(.horizontal, 18).padding(.vertical, 3)
            }
            .buttonStyle(.borderedProminent).controlSize(.large)
            .keyboardShortcut(.defaultAction)
            .disabled(!home)
            .offset(x: layout.homeTextX, y: layout.size.height - layout.margin - 34)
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
    var facts: [String] = []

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
    }

    static func minutes(_ seconds: Double) -> String {
        let m = Int((max(0, seconds) / 60).rounded())
        if m < 1 { return "Under a minute" }
        if m < 90 { return m == 1 ? "1 minute" : "\(m) minutes" }
        let h = Double(m) / 60
        return String(format: "%.1f hours", h).replacingOccurrences(of: ".0 ", with: " ")
    }
}
