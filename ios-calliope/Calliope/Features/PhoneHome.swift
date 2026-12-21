import SwiftUI
import UIKit

/// The app's root on the phone: Home, then the book (a zoom from the cover), with the library a tap away.
struct PhoneRoot: View {
    @Environment(AppModel.self) private var model
    @State private var reading = false
    @State private var library = false
    @State private var activity = false
    @State private var restored = false
    @Namespace private var zoom
    @Environment(\.scenePhase) private var phase

    /// Where you are, saved on every change and whenever the app goes to the background, so a launch (even
    /// after the system closed Calliope) comes straight back here.
    private var route: AppRoute {
        if activity { return .activity }
        if library { return .library }
        if reading, let id = model.session?.book.id { return .reader(book: id) }
        return .home
    }

    var body: some View {
        NavigationStack {
            PhoneHome(reading: $reading, library: $library, showingActivity: $activity, zoom: zoom)
                .navigationDestination(isPresented: $reading) {
                    if let s = model.session {
                        ReaderView(session: s)
                            .id(s.id)
                            .navigationTransition(.zoom(sourceID: "cover", in: zoom))
                    }
                }
        }
        .onAppear {
            guard !restored else { return }
            restored = true
            #if DEBUG
            if ProcessInfo.processInfo.arguments.contains("-showLibrary") { library = true; return }
            #endif
            // No Home first and no zoom: straight into the book (paused, at your place), the library or Activity.
            var t = Transaction()
            t.disablesAnimations = true
            withTransaction(t) {
                switch AppRoute.launch(books: model.store.books) {
                case .home: break
                case .library: library = true
                case .activity: activity = true
                case .reader(let id):
                    if model.selectedBook != id { model.selectedBook = id }
                    reading = true
                }
            }
        }
        .onChange(of: route) { _, r in if restored { r.save() } }
        .onChange(of: phase) { _, _ in if restored { route.save() } }
        .fullScreenCover(isPresented: $library) {
            LibraryView(onOpen: { id in
                library = false
                model.selectedBook = id
                reading = true
            }, onClose: { library = false })
        }
    }
}

/// Welcome back: the big cover, the page you stopped on, one quiet line of where you are, Keep reading.
struct PhoneHome: View {
    @Binding var reading: Bool
    @Binding var library: Bool
    @Binding var showingActivity: Bool
    let zoom: Namespace.ID
    @Environment(AppModel.self) private var model
    @Environment(ActivityStore.self) private var activity
    @State private var chapters: (UUID, [Chapter])?

    var body: some View {
        ZStack {
            Theme.paper.ignoresSafeArea()
            if let s = model.session {
                content(s)
            } else if model.store.books.isEmpty {
                Button("Open the Library") { library = true }.buttonStyle(.borderedProminent)
            }
        }
        .toolbar(.hidden, for: .navigationBar)
        .onAppear(perform: choose)
        .onChange(of: model.store.books.count) { _, _ in if model.session == nil { choose() } }
    }

    private func content(_ s: ReaderSession) -> some View {
        VStack(alignment: .leading, spacing: 18) {
            HStack(alignment: .top, spacing: 18) {
                CoverView(book: s.book, image: s.cover)
                    .frame(width: 132, height: 198)
                    .shadow(color: .black.opacity(0.18), radius: 14, y: 8)
                    .matchedTransitionSource(id: "cover", in: zoom)
                VStack(alignment: .leading, spacing: 6) {
                    ForEach(facts(s), id: \.self) { Text($0) }
                    if let o = model.syncOffers[s.book.id] {
                        Button {
                            model.adoptPlace(o.state)
                            model.syncOffers[s.book.id] = nil
                        } label: { Text("Pick up where you left off on \(o.source)") }
                        .padding(.top, 4)
                    }
                }
                .font(.footnote).foregroundStyle(.secondary)
            }
            page(s)
            HStack(spacing: 12) {
                Button { reading = true } label: {
                    Text("Keep reading").font(.body.weight(.semibold)).frame(maxWidth: .infinity).padding(.vertical, 6)
                }
                .buttonStyle(.borderedProminent)
                Button { library = true } label: {
                    Text("Library").font(.body.weight(.semibold)).frame(maxWidth: .infinity).padding(.vertical, 6)
                }
                .buttonStyle(.bordered)
                Button { showingActivity = true } label: {
                    Image(systemName: "chart.bar.xaxis").font(.body.weight(.semibold)).padding(.vertical, 6)
                }
                .buttonStyle(.bordered)
                .accessibilityLabel("Activity & Motivation")
            }
            .controlSize(.large)
            .fullScreenCover(isPresented: $showingActivity) { PhoneMotivation() }
        }
        .padding(.horizontal, 24)
        .padding(.vertical, 20)
    }

    /// The page you stopped on, in the reader's serif, your paragraph in full ink.
    private func page(_ s: ReaderSession) -> some View {
        let (paras, current) = pageText(s)
        return ScrollViewReader { proxy in
            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    ForEach(Array(paras.enumerated()), id: \.offset) { i, p in
                        Text(p).font(.system(size: 18, design: .serif)).lineSpacing(5)
                            .foregroundStyle(i == current ? Color.primary : Color.primary.opacity(0.5))
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .id(i)
                    }
                }
                .padding(.vertical, 24)
            }
            .scrollIndicators(.never)
            .mask(LinearGradient(stops: [.init(color: .clear, location: 0), .init(color: .black, location: 0.08),
                                         .init(color: .black, location: 0.88), .init(color: .clear, location: 1)],
                                 startPoint: .top, endPoint: .bottom))
            .task(id: paras.count) {
                try? await Task.sleep(for: .milliseconds(30))
                if let c = current { proxy.scrollTo(c, anchor: UnitPoint(x: 0, y: 0.2)) }
            }
        }
        .frame(maxHeight: .infinity)
    }

    private func word(_ s: ReaderSession) -> Int {
        guard let text = s.text else { return 0 }
        return max(text.resolve(s.state.reading), s.narratorWord ?? 0)
    }

    private func pageText(_ s: ReaderSession) -> ([String], Int?) {
        guard !s.isLoading, let flow = s.flow, let pi = flow.paragraph(forWord: word(s)) else { return ([], nil) }
        let lo = max(0, pi - 3), hi = min(flow.paragraphs.count - 1, pi + 4)
        return ((lo...hi).map { (flow.string as NSString).substring(with: flow.paragraphs[$0].range) }, pi - lo)
    }

    /// "Chapter 8 of 8", "11 minutes left in this chapter", "21 minutes left in the book".
    private func facts(_ s: ReaderSession) -> [String] {
        let b = s.book, st = model.store.state(for: b.id), speed = max(st.speed, 0.5)
        guard !s.isLoading, let text = s.text, !text.isEmpty else {
            return b.hasAudio ? [Self.minutes((b.totalDuration - st.narratorTime) / speed) + " left in the book"] : []
        }
        let w = word(s)
        let now = b.hasAudio ? (st.mode != .read ? st.narratorTime : (s.time(forWord: w) ?? st.narratorTime)) : 0
        let cs: [Chapter]
        if let c = chapters, c.0 == s.id { cs = c.1 } else {
            cs = Chapters.build(doc: s.doc, text: text, flow: s.flow)
            DispatchQueue.main.async { chapters = (s.id, cs) }
        }
        var out: [String] = []
        if let (i, _) = Chapters.locate(w, in: cs, wordCount: text.words.count) {
            let pos = Chapters.position(i, in: cs)
            out.append("Chapter \(pos.number) of \(pos.of)")
            let endWord = i + 1 < cs.count ? cs[i + 1].firstWord : text.words.count
            let end = b.hasAudio ? (i + 1 < cs.count ? s.time(forWord: endWord) : b.totalDuration) : nil
            let left = end.map { max(0, $0 - now) / speed } ?? Double(endWord - w) / 250 * 60
            out.append(Self.minutes(left) + " left in this chapter")
        }
        let bookLeft = b.hasAudio ? max(0, b.totalDuration - now) / speed : Double(text.words.count - w) / 250 * 60
        out.append(Self.minutes(bookLeft) + " left in the book")
        return out
    }

    static func minutes(_ seconds: Double) -> String {
        let m = Int((max(0, seconds) / 60).rounded())
        if m < 1 { return "Under a minute" }
        if m < 90 { return m == 1 ? "1 minute" : "\(m) minutes" }
        return String(format: "%.1f hours", Double(m) / 60)
    }

    /// The book last read anywhere; failing that the plan's first Now book, the newest place, or any book.
    private func choose() {
        guard model.session == nil else { return }
        let store = model.store
        // The book you were in when Calliope last closed comes first.
        if let id = AppRoute.load()?.bookID, store.book(id) != nil { model.selectedBook = id; return }
        var book: Book?, newest = Date.distantPast
        for b in store.books {
            let d = [activity.lastRead(b.id), model.syncSeen[b.id]?.date, store.states[b.id]?.updatedAt].compactMap { $0 }.max()
            if let d, d > newest { newest = d; book = b }
        }
        if book == nil, let plan = model.readingPlan { book = plan.now.lazy.compactMap { ReadingPlan.book(for: $0, in: store) }.first }
        if book == nil { book = store.books.first }
        if let id = book?.id { model.selectedBook = id }
    }
}

/// Counts reading time on the phone for the activity log: listening while the narrator plays (also in the
/// background), reading while the book is open on screen and the place has moved in the last few minutes.
@MainActor
final class PhoneActivityTracker {
    private let store: ActivityStore
    private weak var model: AppModel?
    private var recorder = SessionRecorder(device: .iphone)
    private var timer: Timer?
    private var lastTick = Date()
    private var lastWord: (UUID, Int, Date)?
    var readerOpen = false
    static let idleAfter: TimeInterval = 180
    static weak var shared: PhoneActivityTracker?

    init(store: ActivityStore) { self.store = store; Self.shared = self }

    func start(model: AppModel) {
        guard timer == nil else { return }
        self.model = model
        lastTick = .now
        timer = Timer.scheduledTimer(withTimeInterval: 5, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.step() }
        }
    }

    private func step() {
        let now = Date(), elapsed = now.timeIntervalSince(lastTick)
        lastTick = now
        var x = ActivitySample(date: now, timeZone: .current, elapsed: elapsed)
        if let model, let s = model.session, !s.isLoading {
            let book = s.book
            x.book = book.id
            x.title = book.title
            let playing = s.state.wantsPlay && s.player.isLoaded
            let w = s.state.mode != .read && s.narratorWord != nil ? s.narratorWord! : (s.text?.resolve(s.state.reading) ?? 0)
            if lastWord?.0 != book.id || lastWord?.1 != w { lastWord = (book.id, w, now) }
            let active = UIApplication.shared.applicationState == .active && readerOpen
                && now.timeIntervalSince(lastWord?.2 ?? .distantPast) < Self.idleAfter
            x.mode = playing ? .listen : (s.state.mode == .read && active ? .read : nil)
            if let text = s.text, !text.isEmpty {
                x.word = w
                x.geometry = BookGeometry(wordCount: text.words.count, pageStarts: text.pageStarts, totalDuration: book.totalDuration)
            } else if book.hasAudio {
                x.geometry = BookGeometry(wordCount: 0, pageStarts: [], totalDuration: book.totalDuration)
            }
            if book.hasAudio, s.player.isLoaded { x.narratorTime = s.player.time }
            x.speed = s.speed
            let f = model.store.state(for: book.id).furthest
            x.furthestWord = f?.reading.word
            x.furthestNarrator = f?.narratorTime
        }
        for s in recorder.observe(x) { store.record(s) }
    }

    func closeSession() {
        if let s = recorder.close() { store.record(s) }
        store.save()
    }
}
