import SwiftUI

struct ReaderView: View {
    @Bindable var session: ReaderSession
    @State private var searching = false
    @State private var showingDetails = false
    @AppStorage("showOriginalPages") private var showOriginal = false

    var body: some View {
        ZStack {
            Theme.paper.ignoresSafeArea()
            if session.isLoading {
                ProgressView("Opening…").font(.system(.body, design: .serif))
            } else if let err = session.loadError {
                ContentUnavailableView("This book can’t open", systemImage: "exclamationmark.triangle", description: Text(err))
            } else if session.state.mode == .listen || !session.hasText {
                ListenView(session: session)
            } else if let flow = session.flow, !flow.isEmpty, !showOriginal {
                FlowReaderView(session: session).ignoresSafeArea(edges: .bottom)
            } else if session.doc != nil {
                PDFReaderView(session: session).ignoresSafeArea(edges: .bottom)
            }
        }
        .safeAreaInset(edge: .bottom, spacing: 0) {
            VStack(spacing: 0) {
                if session.state.preview != nil {
                    PreviewCard(session: session)
                        .background(Theme.card, in: UnevenRoundedRectangle(topLeadingRadius: 22, topTrailingRadius: 22))
                        .shadow(color: .black.opacity(0.12), radius: 12, y: -2)
                        .transition(.move(edge: .bottom).combined(with: .opacity))
                }
                if !session.isLoading, session.loadError == nil, session.book.hasAudio {
                    TransportBar(session: session)
                }
            }
            .animation(.snappy(duration: 0.25), value: session.state.preview != nil)
        }
        .overlay(alignment: .bottom) { returnPill }
        .navigationTitle(session.book.title)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .principal) { modePicker }
            ToolbarItemGroup(placement: .primaryAction) {
                Button { searching = true } label: { Label("Search", systemImage: "magnifyingglass") }
                    .disabled(session.isLoading || session.loadError != nil)
                Menu {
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
                    Button { showingDetails = true } label: { Label("Details", systemImage: "info.circle") }
                } label: { Label("More", systemImage: "ellipsis.circle") }
            }
        }
        .toolbarBackground(Theme.paper, for: .navigationBar)
        .sheet(isPresented: $searching) { SearchView(session: session) }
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
        Picker("Mode", selection: Binding(get: { session.state.mode }, set: { session.send(.selectMode($0)) })) {
            ForEach(ReaderMode.allCases, id: \.self) { m in Text(m.title).tag(m) }
        }
        .pickerStyle(.segmented)
        .frame(maxWidth: 240)
        .disabled(!session.book.hasAudio || !session.hasText)
        .accessibilityLabel("Read, Listen or Both")
    }

    @ViewBuilder private var returnPill: some View {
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
                        .font(.system(.body, design: .serif))
                        .foregroundStyle(.secondary)
                        .lineSpacing(4)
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
