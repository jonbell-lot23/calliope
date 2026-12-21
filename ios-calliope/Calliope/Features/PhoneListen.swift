import SwiftUI

/// Listen on the phone, like Apple Music: the cover with the player under it, and the text as lyrics. Swipe
/// between them; the Cover and Text toggles hide either.
struct PhoneListen: View {
    let session: ReaderSession
    @AppStorage("hideListenCover") private var hideCover = false
    @AppStorage("hideListenText") private var hideText = false
    @State private var page = 0

    var body: some View {
        let hasText = session.flow != nil || session.hasText
        VStack(spacing: 0) {
            if hasText && !hideText && !hideCover {
                TabView(selection: $page) {
                    coverPage.tag(0)
                    PhoneLyrics(session: session).padding(.horizontal, 24).tag(1)
                }
                .tabViewStyle(.page(indexDisplayMode: .never))
            } else if hasText && !hideText {
                PhoneLyrics(session: session).padding(.horizontal, 24)
            } else if !hideCover {
                coverPage
            } else {
                VStack(spacing: 6) {
                    Spacer()
                    Text(session.book.title).font(.system(.title2, design: .serif).weight(.semibold)).multilineTextAlignment(.center)
                    Text(session.book.author).font(.subheadline).foregroundStyle(.secondary)
                    Spacer()
                }
                .padding(.horizontal, 32)
            }
            TransportBar(session: session)
            HStack(spacing: 22) {
                Spacer()
                if hasText {
                    toggle("text.alignleft", on: !hideText) { withAnimation(.spring(response: 0.45, dampingFraction: 0.9)) { hideText.toggle() } }
                        .accessibilityLabel(hideText ? "Show text" : "Hide text")
                }
                toggle("book.closed", on: !hideCover) { withAnimation(.spring(response: 0.45, dampingFraction: 0.9)) { hideCover.toggle() } }
                    .accessibilityLabel(hideCover ? "Show cover" : "Hide cover")
                if hasText && !hideText && !hideCover {
                    toggle("quote.bubble", on: page == 1) { withAnimation { page = page == 0 ? 1 : 0 } }
                        .accessibilityLabel(page == 0 ? "Show the words" : "Show the cover")
                }
            }
            .padding(.horizontal, 24).padding(.bottom, 8)
        }
    }

    private var coverPage: some View {
        GeometryReader { g in
            let w = min(g.size.width - 64, (g.size.height - 24) * 2 / 3)
            CoverView(book: session.book, image: session.cover)
                .frame(width: w, height: w * 1.5)
                .shadow(color: .black.opacity(0.2), radius: 20, y: 10)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    private func toggle(_ icon: String, on: Bool, _ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: icon).font(.body).foregroundStyle(on ? Color.primary : Color.secondary.opacity(0.5))
                .frame(width: 36, height: 32).contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}

/// The text as lyrics: large lines, the spoken one bright and filling in, past ones dimmed, upcoming dimmer.
/// Tap a line to play from there.
struct PhoneLyrics: View {
    let session: ReaderSession
    @State private var starts: [Int] = []
    @State private var startsFor: UUID?

    var body: some View {
        let word = session.narratorWord ?? session.text.map { $0.resolve(session.state.reading) } ?? 0
        let cur = Lyrics.line(of: word, in: starts)
        let lo = max(0, cur - 10), hi = min(starts.count - 1, cur + 20)
        GeometryReader { g in
            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 22) {
                        if hi >= lo {
                            ForEach(lo...hi, id: \.self) { i in
                                line(i, current: cur, word: word).id(i)
                                    .onTapGesture { if let t = session.time(forWord: starts[i]) { session.seek(to: t) } }
                            }
                        }
                    }
                    .padding(.vertical, g.size.height * 0.4)
                }
                .scrollIndicators(.never)
                .mask(LinearGradient(stops: [.init(color: .clear, location: 0), .init(color: .black, location: 0.15),
                                             .init(color: .black, location: 0.82), .init(color: .clear, location: 1)],
                                     startPoint: .top, endPoint: .bottom))
                .task(id: starts.count) {
                    try? await Task.sleep(for: .milliseconds(30))
                    proxy.scrollTo(cur, anchor: UnitPoint(x: 0, y: 0.4))
                }
                .onChange(of: cur) { _, c in
                    withAnimation(.spring(response: 0.6, dampingFraction: 0.9)) { proxy.scrollTo(c, anchor: UnitPoint(x: 0, y: 0.4)) }
                }
            }
        }
        .task(id: session.id) {
            guard startsFor != session.id, let text = session.text else { return }
            let words = (0..<text.words.count).map { text.text(of: $0) }
            starts = await Task.detached { Lyrics.lineStarts(words: words) }.value
            startsFor = session.id
        }
    }

    private func line(_ i: Int, current: Int, word: Int) -> some View {
        let a = starts[i], b = (i + 1 < starts.count ? starts[i + 1] : session.text?.words.count ?? a + 1) - 1
        let text: Text
        if i == current {
            let rest = word < b ? words(word + 1, b) : ""
            text = Text(words(a, min(word, b))).foregroundColor(.primary)
                + Text(rest.isEmpty ? "" : " " + rest).foregroundColor(.primary.opacity(0.45))
        } else {
            text = Text(words(a, b)).foregroundColor(.primary.opacity(i < current ? 0.3 : 0.2))
        }
        return text.font(.system(size: 26, weight: .semibold)).lineSpacing(3)
            .frame(maxWidth: .infinity, alignment: .leading)
            .fixedSize(horizontal: false, vertical: true)
            .contentShape(Rectangle())
    }

    private func words(_ a: Int, _ b: Int) -> String {
        guard b >= a else { return "" }
        if let flow = session.flow, let ra = flow.range(ofWord: a) {
            var end = NSMaxRange(ra), k = b
            while k > a { if let rb = flow.range(ofWord: k) { end = NSMaxRange(rb); break }; k -= 1 }
            return (flow.string as NSString).substring(with: NSRange(location: ra.location, length: max(0, end - ra.location)))
                .replacingOccurrences(of: "\n", with: " ")
        }
        guard let text = session.text else { return "" }
        return (a...b).map { text.text(of: $0) }.joined(separator: " ")
    }
}

/// The contents, with where you are and your furthest place. Tap a chapter to preview it.
struct ChapterSheet: View {
    let session: ReaderSession
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        let chapters = Chapters.build(doc: session.doc, text: session.text, flow: session.flow)
        let count = session.text?.words.count ?? 0
        let here = Chapters.locate(currentWord, in: chapters, wordCount: count)
        let furthest = furthestWord
        let fIndex = furthest.flatMap { Chapters.locate($0, in: chapters, wordCount: count)?.index }
        NavigationStack {
            List {
                if let f = furthest, currentWord + 200 < f {
                    Button { go(to: f) } label: {
                        Label("Back to your furthest place", systemImage: "arrow.uturn.forward").foregroundStyle(Theme.accent)
                    }
                    .listRowBackground(Theme.card)
                }
                ForEach(Array(chapters.enumerated()), id: \.offset) { i, c in
                    Button {
                        session.preview(word: c.firstWord)
                        dismiss()
                    } label: {
                        VStack(alignment: .leading, spacing: 6) {
                            HStack(alignment: .firstTextBaseline, spacing: 12) {
                                Text("\(i + 1)").font(.caption.monospacedDigit()).foregroundStyle(.tertiary).frame(width: 22, alignment: .trailing)
                                Text(ChapterTitle.clean(c.title))
                                    .font(.system(.body, design: .serif).weight(i == here?.index ? .semibold : .regular))
                                    .foregroundStyle(i == here?.index ? Color.primary : Color.primary.opacity(0.65))
                            }
                            if i == here?.index, let p = here?.progress {
                                ProgressView(value: p).tint(.primary.opacity(0.5)).padding(.leading, 34)
                            }
                            if i == fIndex {
                                Label("Furthest", systemImage: "circle.fill").font(.caption).foregroundStyle(.secondary)
                                    .labelStyle(.titleAndIcon).padding(.leading, 34)
                            }
                        }
                    }
                    .buttonStyle(.plain)
                    .listRowBackground(Theme.card)
                }
            }
            .scrollContentBackground(.hidden)
            .background(Theme.paper)
            .navigationTitle("Contents")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
        }
    }

    private var currentWord: Int {
        if session.state.mode != .read, let n = session.narratorWord { return n }
        return session.text?.resolve(session.state.reading) ?? 0
    }

    private var furthestWord: Int? {
        guard let f = model.store.state(for: session.book.id).furthest, let text = session.text else { return nil }
        let w = max(f.reading.word > 0 ? text.resolve(f.reading) : 0, f.narratorTime > 0 ? (session.word(atTime: f.narratorTime) ?? 0) : 0)
        return w > 0 ? w : nil
    }

    private func go(to w: Int) {
        if session.state.mode == .read || !session.book.hasAudio {
            session.preview(word: w)
            session.send(.readHere)
        } else if let t = model.store.state(for: session.book.id).furthest?.narratorTime {
            session.seek(to: t)
            session.send(.returnToNarration)
        }
        dismiss()
    }
}
