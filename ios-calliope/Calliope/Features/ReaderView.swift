import SwiftUI

struct ReaderView: View {
    @Bindable var session: ReaderSession
    @State private var searching = false
    @State private var showingDetails = false
    @State private var showingContents = false
    @Environment(AppModel.self) private var model
    @AppStorage("showOriginalPages") private var showOriginal = false
    @AppStorage("readerTextScale") private var textScale = 1.0
    @AppStorage("sessionRing") private var sessionRing = true
    @State private var sizingText = false
    @State private var sizingTextFromMenu = false
    /// A phone's toolbar has no room for Aa beside Search and ⋯ without squeezing Read/Listen/Both,
    /// so there it lives in ⋯ and opens from that button.
    @Environment(\.horizontalSizeClass) private var hSize
    /// The top bar stays away while reading; a tap on the text offers a round button that brings it back.
    /// The bar's space stays put (empty, the colour of the page), so the text never moves.
    private var chrome = ReaderChrome.shared

    /// The reflowed text and the Listen passage can change size; the original PDF pages zoom instead.
    private var textSizable: Bool {
        guard !session.isLoading, session.loadError == nil, session.hasText else { return false }
        return session.state.mode == .listen || (session.flow?.isEmpty == false && !showOriginal)
    }

    var body: some View {
        ZStack {
            Theme.paper.ignoresSafeArea()
            if session.isLoading {
                ProgressView("Opening…").font(.system(.body, design: .serif))
            } else if let err = session.loadError {
                ContentUnavailableView("This book can’t open", systemImage: "exclamationmark.triangle", description: Text(err))
            } else if session.book.hasAudio && (session.state.mode != .read || !session.hasText) {
                PhoneListen(session: session)
            } else if !session.hasText {
                ListenView(session: session, textScale: textScale)
            } else if let flow = session.flow, !flow.isEmpty, !showOriginal {
                FlowReaderView(session: session, textScale: textScale).ignoresSafeArea(edges: .bottom)
            } else if session.doc != nil {
                PDFReaderView(session: session).ignoresSafeArea(edges: .bottom)
            }
        }
        .safeAreaInset(edge: .bottom, spacing: 0) {
            VStack(spacing: 10) {
                SyncOfferBanner(bookID: session.book.id)
                if session.state.preview != nil {
                    PreviewCard(session: session)
                        .background(Theme.card, in: UnevenRoundedRectangle(topLeadingRadius: 22, topTrailingRadius: 22))
                        .shadow(color: .black.opacity(0.12), radius: 12, y: -2)
                        .transition(.move(edge: .bottom).combined(with: .opacity))
                }

            }
            .animation(.snappy(duration: 0.25), value: session.state.preview != nil)
        }
        .overlay(alignment: .bottom) { ReturnPill(session: session) }
        // The countdown ring, Read only: in Listen the screen belongs to the player.
        .overlay(alignment: .bottomTrailing) {
            if !session.isLoading, session.state.mode == .read { SessionRingView().padding(.trailing, 18).padding(.bottom, 14) }
        }
        // Reading: nothing on screen. A tap on the page eases in "Menu" at the top right (not a toolbar item,
        // which keeps a glass circle even when empty); another tap, scrolling or a few seconds puts it away.
        // In Listen a tap on the text means something else, so the button stays.
        .overlay(alignment: .topTrailing) {
            if !chrome.revealed {
                ChromePeekButton(visible: chrome.peeking || session.state.mode != .read || !session.hasText)
                    .padding(.top, 6).padding(.trailing, 16)
            }
        }
        .navigationTitle(chrome.revealed ? session.book.title : "")
        .navigationBarTitleDisplayMode(.inline)
        .navigationBarBackButtonHidden(!chrome.revealed)
        .onAppear { chrome.hide() }
        .toolbar {
            if chrome.revealed { ToolbarItem(placement: .principal) { modePicker } }
            if chrome.revealed { ToolbarItemGroup(placement: .primaryAction) {
                if textSizable, hSize == .regular {
                    Button { sizingText = true } label: { Label("Text size", systemImage: "textformat.size") }
                        .popover(isPresented: $sizingText) {
                            TextSizeControl(scale: $textScale).presentationCompactAdaptation(.popover)
                        }
                }
                Button { showingContents = true } label: { Label("Contents", systemImage: "list.bullet") }
                    .disabled(session.isLoading || session.loadError != nil || !session.hasText)
                Button { searching = true } label: { Label("Search", systemImage: "magnifyingglass") }
                    .disabled(session.isLoading || session.loadError != nil)
                Menu {
                    if textSizable, hSize != .regular {
                        Button { sizingTextFromMenu = true } label: { Label("Text Size", systemImage: "textformat.size") }
                    }
                    Label(session.quality.label, systemImage: session.quality.isMapped ? "checkmark.seal" : "waveform.badge.exclamationmark")
                    ForEach(session.alignmentWarnings, id: \.self) { Text($0) }
                    if session.correction.offset != 0 {
                        Button { session.resetCorrection() } label: {
                            Label("Reset sync correction (\(String(format: "%+.1f s", session.correction.offset)))", systemImage: "arrow.uturn.backward")
                        }
                    }
                    if session.flow?.isEmpty == false {
                        Toggle(isOn: $showOriginal) { Label("Show original pages", systemImage: "doc.richtext") }
                    }
                    Toggle(isOn: $sessionRing) { Label("Session Ring", systemImage: "circle.dashed") }
                    Button { showingDetails = true } label: { Label("Details", systemImage: "info.circle") }
                } label: { Label("More", systemImage: "ellipsis.circle") }
                .popover(isPresented: $sizingTextFromMenu) {
                    TextSizeControl(scale: $textScale).presentationCompactAdaptation(.popover)
                }
            } }
        }
        .animation(ReaderChrome.animation, value: chrome.revealed)
        .toolbarBackground(Theme.paper, for: .navigationBar)
        .sheet(isPresented: $searching) { SearchView(session: session) }
        .sheet(isPresented: $showingContents) { ChapterSheet(session: session) }
        // Two modes on the phone too: anything that asks for Both (Play in Read, Listen here, an older save)
        // lands in Listen.
        .onChange(of: session.state.mode) { _, m in if m == .both { session.send(.selectMode(.listen)) } }
        .onChange(of: session.isLoading) { _, l in
            if !l, session.state.mode == .both { session.send(.selectMode(.listen)) }
            if !l { model.chapterTimes.record(session, chapters: Chapters.build(doc: session.doc, text: session.text, flow: session.flow)) }
        }
        .onAppear {
            if !session.isLoading, session.state.mode == .both { session.send(.selectMode(.listen)) }
            PhoneActivityTracker.shared?.readerOpen = true
        }
        .onDisappear { PhoneActivityTracker.shared?.readerOpen = false }
        .sheet(isPresented: $showingDetails) { BookDetailsView(book: session.book) }
        .alert(session.syncMessage ?? "", isPresented: Binding(get: { session.syncMessage != nil }, set: { if !$0 { session.syncMessage = nil } })) {
            Button("OK", role: .cancel) {}
            if session.correction.offset != 0 { Button("Undo") { session.resetCorrection() } }
        }
        .alert("Audio problem", isPresented: Binding(get: { session.player.error != nil }, set: { if !$0 { session.player.error = nil } })) {
            Button("OK", role: .cancel) {}
        } message: { Text(session.player.error ?? "") }
    }

    private var modePicker: some View {
        Picker("Mode", selection: Binding(get: { session.state.mode == .read ? ReaderMode.read : .listen },
                                          set: { session.send(.selectMode($0)) })) {
            Text("Read").tag(ReaderMode.read)
            Text("Listen").tag(ReaderMode.listen)
        }
        .pickerStyle(.segmented)
        .frame(maxWidth: 180)
        .disabled(!session.book.hasAudio || !session.hasText)
        .accessibilityLabel("Read or Listen")
    }

}

/// Its own view because it reads `narratorWord`, which changes with every word the narrator says.
/// Read in ReaderView's body, that redrew the whole screen (toolbar menus included) several times a second.
private struct ReturnPill: View {
    let session: ReaderSession

    var body: some View {
        if session.state.mode == .both, !session.state.follow, session.narratorWord != nil, session.state.preview == nil {
            Button { session.send(.returnToNarration) } label: {
                Label("Back to narrator", systemImage: "arrow.down.to.line").font(.subheadline.weight(.medium))
                    .padding(.horizontal, 14).padding(.vertical, 10)
            }
            .buttonStyle(.borderedProminent)
            .clipShape(Capsule())
            .padding(.bottom, 120)
            .transition(.opacity)
        }
    }
}

/// Smaller and larger, like the Aa in Books. Stays open so you can watch the page change behind it.
/// The scale multiplies the system text size, so Dynamic Type still applies on top.
struct TextSizeControl: View {
    @Binding var scale: Double
    static let steps: [Double] = [0.8, 0.9, 1, 1.1, 1.25, 1.4, 1.6, 1.8, 2]

    private var index: Int {
        Self.steps.indices.min { abs(Self.steps[$0] - scale) < abs(Self.steps[$1] - scale) } ?? 2
    }

    var body: some View {
        HStack(spacing: 0) {
            Button { step(-1) } label: {
                Text("A").font(.system(size: 15, design: .serif)).frame(width: 64, height: 50).contentShape(Rectangle())
            }
            .disabled(index == 0)
            .accessibilityLabel("Smaller text")
            Divider().frame(height: 26)
            Button { scale = 1 } label: {
                Text("\(Int((Self.steps[index] * 100).rounded()))%").font(.footnote.monospacedDigit())
                    .foregroundStyle(.secondary).frame(width: 60, height: 50).contentShape(Rectangle())
            }
            .accessibilityLabel("Text size \(Int((Self.steps[index] * 100).rounded())) percent")
            .accessibilityHint("Resets to 100 percent")
            Divider().frame(height: 26)
            Button { step(1) } label: {
                Text("A").font(.system(size: 25, design: .serif)).frame(width: 64, height: 50).contentShape(Rectangle())
            }
            .disabled(index == Self.steps.count - 1)
            .accessibilityLabel("Larger text")
        }
        .buttonStyle(.plain)
        .padding(.horizontal, 6)
    }

    private func step(_ d: Int) {
        scale = Self.steps[min(max(0, index + d), Self.steps.count - 1)]
    }
}

/// Silent: showing it never seeks, plays or saves. Only its buttons do.
struct PreviewCard: View {
    let session: ReaderSession
    /// Kept while the sheet animates away, so it doesn't flash the first word.
    @State private var shown = 0

    var body: some View {
        let w = session.state.preview.flatMap { session.text?.resolve($0) } ?? shown
        let t = session.time(forWord: w)
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                Text("Page \((session.text?.words[safe: w]?.page ?? 0) + 1)")
                if let t { Text("· \(session.quality.isMapped ? "" : "about ")\(Clock.format(t))") }
                Spacer()
                Button { session.send(.dismissPreview) } label: { Image(systemName: "xmark.circle.fill").font(.title2).foregroundStyle(.secondary) }
                    .accessibilityLabel("Close preview")
            }
            .font(.subheadline).foregroundStyle(.secondary)
            Text(previewText(w))
                .font(.system(.body, design: .serif)).lineLimit(4)
            HStack(spacing: 12) {
                Button { session.send(.readHere) } label: { Label("Read here", systemImage: "book").frame(maxWidth: .infinity) }
                    .buttonStyle(.bordered)
                if session.book.hasAudio {
                    Button { session.listenHere() } label: {
                        Label(session.quality.isMapped ? "Listen here" : "Listen ≈ here", systemImage: "headphones").frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.borderedProminent)
                    .disabled(t == nil)
                }
            }
            .controlSize(.large)
            if session.book.hasAudio, session.map != nil, session.player.isLoaded {
                Button { session.alignPreviewToNarrator() } label: {
                    Label("The narrator is starting this paragraph now (fix sync)", systemImage: "scope").font(.footnote)
                }
                .buttonStyle(.borderless)
            }
        }
        .padding(20)
        .onChange(of: w, initial: true) { _, new in if session.state.preview != nil { shown = new } }
    }
}

extension PreviewCard {
    func previewText(_ w: Int) -> String {
        if let flow = session.flow, let p = flow.paragraph(forWord: w) {
            return (flow.string as NSString).substring(with: flow.paragraphs[p].range)
        }
        return session.text?.passage(around: w, before: 10, after: 26) ?? ""
    }
}

extension Array {
    subscript(safe i: Int) -> Element? { indices.contains(i) ? self[i] : nil }
}

struct ListenView: View {
    let session: ReaderSession
    var textScale: Double = 1
    @ScaledMetric(relativeTo: .body) private var bodySize: CGFloat = 17

    var body: some View {
        ScrollView {
            VStack(spacing: 20) {
                CoverView(book: session.book, image: session.cover)
                    .frame(width: 200, height: 290)
                    .padding(.top, 24)
                VStack(spacing: 4) {
                    Text(session.book.title).font(.system(.title2, design: .serif).weight(.semibold)).multilineTextAlignment(.center)
                    if !session.book.author.isEmpty { Text(session.book.author).foregroundStyle(.secondary) }
                }
                if let w = session.narratorWord, let text = session.text, !text.isEmpty {
                    Text(session.flow.flatMap { f in f.paragraph(forWord: w).map { (f.string as NSString).substring(with: f.paragraphs[$0].range) } } ?? text.passage(around: w, before: 20, after: 30))
                        .font(.system(size: bodySize * textScale, design: .serif))
                        .foregroundStyle(.secondary)
                        .lineSpacing(4 * textScale)
                        .multilineTextAlignment(.leading)
                        .padding(.horizontal, 24)
                        .accessibilityLabel("Current passage")
                }
            }
            .frame(maxWidth: 560)
            .frame(maxWidth: .infinity)
        }
    }
}
