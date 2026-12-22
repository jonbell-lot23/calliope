import SwiftUI
import UIKit

/// The app's root on the phone: Home, then the book (a zoom from the cover), with the library a tap away.
struct PhoneRoot: View {
    @Environment(AppModel.self) private var model
    @Environment(ActivityStore.self) private var activity
    @State private var strip = SectionStrip()
    @State private var restored = false
    @Environment(\.scenePhase) private var phase

    /// Where you are, saved on every change and whenever the app goes to the background, so a launch (even
    /// after the system closed Calliope) comes straight back here.
    private var route: AppRoute { strip.section.route(book: model.session?.book.id) }

    var body: some View {
        // The four sections side by side, paged: Read, Library, Activity, Taste. Swipe between them (in the
        // reader, only from the right edge, so its own gestures keep working) or tap the dots.
        ScrollView(.horizontal) {
            HStack(spacing: 0) {
                readPage.containerRelativeFrame(.horizontal).id(AppSection.read)
                LibraryView(onOpen: { id in
                    model.selectedBook = id
                    strip.go(.read)
                }).containerRelativeFrame(.horizontal).id(AppSection.library)
                PhoneMotivation().containerRelativeFrame(.horizontal).id(AppSection.activity)
                PhoneTaste().containerRelativeFrame(.horizontal).id(AppSection.taste)
            }
            .scrollTargetLayout()
        }
        .scrollTargetBehavior(.paging)
        .scrollIndicators(.hidden)
        .scrollPosition(id: Binding(get: { strip.position }, set: { if let s = $0 { strip.position = s; strip.section = s } }))
        .scrollDisabled(strip.section == .read)
        .ignoresSafeArea(.keyboard)
        .overlay(alignment: .bottom) { SectionDots(strip: strip) }
        .environment(strip)
        .background(Theme.paper)
        .onAppear {
            guard !restored else { return }
            restored = true
            let r = AppRoute.launch(books: model.store.books)
            if case .reader(let id) = r, model.selectedBook != id { model.selectedBook = id }
            if model.session == nil { PhoneHome.chooseBook(model: model, activity: activity) }
            strip.jump(r.section)
        }
        .onChange(of: route) { _, r in if restored { r.save() } }
        .onChange(of: phase) { _, _ in if restored { route.save() } }
    }

    @ViewBuilder private var readPage: some View {
        if let s = model.session {
            NavigationStack { ReaderView(session: s).id(s.id) }
                // A swipe in from the right edge goes to the Library; the reader keeps every other gesture.
                .overlay(alignment: .trailing) {
                    Color.clear.frame(width: 18).contentShape(Rectangle())
                        .gesture(DragGesture(minimumDistance: 16).onEnded { v in
                            if v.translation.width < -50 { strip.go(.library) }
                        })
                }
        } else {
            VStack(spacing: 14) {
                Text("Pick a book").font(.system(.title, design: .serif).weight(.semibold))
                Button("Go to Library") { strip.go(.library) }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(Theme.paper)
        }
    }
}

/// Which section of the strip is showing, and moving between them: one slide through any in between.
@MainActor @Observable
final class SectionStrip {
    var section: AppSection = .read
    var position: AppSection? = .read

    func go(_ s: AppSection) {
        guard s != section else { return }
        section = s
        withAnimation(.spring(response: 0.6, dampingFraction: 0.92)) { position = s }
    }

    /// No motion: launch.
    func jump(_ s: AppSection) {
        var t = Transaction(); t.disablesAnimations = true
        withTransaction(t) { section = s; position = s }
    }
}

/// Four small dots at the bottom, one per section; tap to go there.
private struct SectionDots: View {
    let strip: SectionStrip
    var body: some View {
        HStack(spacing: 10) {
            ForEach(AppSection.allCases, id: \.self) { s in
                Button { strip.go(s) } label: {
                    Circle().fill(s == strip.section ? Theme.accent : Color.secondary.opacity(0.35))
                        .frame(width: 7, height: 7)
                        .padding(5)
                }
                .accessibilityLabel(s.title)
            }
        }
        .padding(.horizontal, 6)
        .background(.ultraThinMaterial, in: Capsule())
        .padding(.bottom, 2)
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
    @Environment(\.dynamicTypeSize) private var typeSize
    @State private var showingTaste = false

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
            // Cover and facts side by side; at the largest text sizes the facts go under the cover.
            if typeSize.isAccessibilitySize {
                VStack(alignment: .leading, spacing: 14) { cover(s); facts(of: s) }
            } else {
                HStack(alignment: .top, spacing: 18) { cover(s); facts(of: s) }
            }
            page(s)
            buttons
        }
        .padding(.horizontal, 24)
        .padding(.vertical, 20)
    }

    /// The trimmed cover at its own shape, no matte, a soft shadow.
    private func cover(_ s: ReaderSession) -> some View {
        let aspect = s.cover.map { $0.size.width / max($0.size.height, 1) } ?? 2 / 3
        return CoverView(book: s.book, image: s.cover)
            .aspectRatio(aspect, contentMode: .fit)
            .frame(width: typeSize.isAccessibilitySize ? 110 : 124)
            .shadow(color: .black.opacity(0.16), radius: 12, y: 6)
            .matchedTransitionSource(id: "cover", in: zoom)
    }

    private func facts(of s: ReaderSession) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HomeFactsBlock(facts: homeFacts(s))
            if let o = model.syncOffers[s.book.id] {
                Button {
                    model.adoptPlace(o.state)
                    model.syncOffers[s.book.id] = nil
                } label: { Text("Pick up where you left off on \(o.source)") }
                .padding(.top, 4)
            }
        }
        .font(.footnote)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    /// Keep reading on its own row; Library and Activity beneath, equal. One height, one radius, and no
    /// label ever wraps: where two don't fit side by side they stack.
    private var buttons: some View {
        VStack(spacing: 10) {
            Button { reading = true } label: { HomeButtonLabel(text: "Keep reading", symbol: nil) }
                .buttonStyle(HomeButtonStyle(primary: true))
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 10) { secondaryButtons }
                VStack(spacing: 10) { secondaryButtons }
            }
        }
    }

    @ViewBuilder private var secondaryButtons: some View {
        Button { library = true } label: { HomeButtonLabel(text: "Library", symbol: "books.vertical") }
            .buttonStyle(HomeButtonStyle(primary: false))
        Button { showingActivity = true } label: { HomeButtonLabel(text: "Activity", symbol: "chart.bar.xaxis") }
            .buttonStyle(HomeButtonStyle(primary: false))
            .accessibilityLabel("Activity")
            .fullScreenCover(isPresented: $showingActivity) { PhoneMotivation() }
        Button { showingTaste = true } label: { HomeButtonLabel(text: "Taste", symbol: "text.bubble") }
            .buttonStyle(HomeButtonStyle(primary: false))
            .accessibilityLabel("Your taste")
            .fullScreenCover(isPresented: $showingTaste) { PhoneTaste() }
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

    /// Chapter, time left in it and in the book (at your speed), and your average sitting with this book.
    private func homeFacts(_ s: ReaderSession) -> HomeFacts {
        let b = s.book, st = model.store.state(for: b.id), speed = max(st.speed, 0.5)
        var f = HomeFacts()
        f.averageSitting = activity.averageSitting(book: b.id)
        guard !s.isLoading, let text = s.text, !text.isEmpty else {
            if b.hasAudio { f.bookLeft = (b.totalDuration - st.narratorTime) / speed }
            return f
        }
        let w = word(s)
        let now = b.hasAudio ? (st.mode != .read ? st.narratorTime : (s.time(forWord: w) ?? st.narratorTime)) : 0
        let cs: [Chapter]
        if let c = chapters, c.0 == s.id { cs = c.1 } else {
            cs = Chapters.build(doc: s.doc, text: text, flow: s.flow)
            DispatchQueue.main.async { chapters = (s.id, cs) }
        }
        if let (i, _) = Chapters.locate(w, in: cs, wordCount: text.words.count) {
            let pos = Chapters.position(i, in: cs)
            f.chapter = pos.number; f.chapters = pos.of
            let startWord = cs[i].firstWord
            let endWord = i + 1 < cs.count ? cs[i + 1].firstWord : text.words.count
            f.chapterProgress = Double(w - startWord) / Double(max(1, endWord - startWord))
            let end = b.hasAudio ? (i + 1 < cs.count ? s.time(forWord: endWord) : b.totalDuration) : nil
            f.chapterLeft = end.map { max(0, $0 - now) / speed } ?? Double(endWord - w) / 250 * 60
        }
        f.bookLeft = b.hasAudio ? max(0, b.totalDuration - now) / speed : Double(text.words.count - w) / 250 * 60
        return f
    }

    static func minutes(_ seconds: Double) -> String {
        let m = Int((max(0, seconds) / 60).rounded())
        if m < 1 { return "Under a minute" }
        if m < 90 { return m == 1 ? "1 minute" : "\(m) minutes" }
        return String(format: "%.1f hours", Double(m) / 60)
    }

    private func choose() { Self.chooseBook(model: model, activity: activity) }

    /// The book last read anywhere; failing that the plan's first Now book, the newest place, or any book.
    static func chooseBook(model: AppModel, activity: ActivityStore) {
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
        SessionRing.shared.step(now: now, active: x.mode != nil, seconds: min(elapsed, SessionRecorder.maxCredit), book: x.book, activity: store)
    }

    func closeSession() {
        if let s = recorder.close() { store.record(s) }
        store.save()
    }
}

/// A Home button's label: one line, never wrapped; shrinks a little before it would.
private struct HomeButtonLabel: View {
    let text: String
    let symbol: String?
    var body: some View {
        HStack(spacing: 8) {
            if let symbol { Image(systemName: symbol) }
            Text(text)
        }
        .font(.body.weight(.semibold))
        .lineLimit(1)
        .minimumScaleFactor(0.75)
        .padding(.horizontal, 14)
        .frame(maxWidth: .infinity, minHeight: 52)
        .contentShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
    }
}

private struct HomeButtonStyle: ButtonStyle {
    let primary: Bool
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .foregroundStyle(primary ? Color.white : Theme.accent)
            .background(primary ? Theme.accent : Theme.card, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous)
                .strokeBorder(primary ? Color.clear : Theme.accent.opacity(0.18)))
            .opacity(configuration.isPressed ? 0.75 : 1)
    }
}
