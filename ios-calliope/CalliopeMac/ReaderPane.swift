import AppKit
import PDFKit
import SwiftUI

struct ReaderPane: View {
    @Environment(AppModel.self) private var model
    @Environment(ReaderUI.self) private var ui

    var body: some View {
        Group {
            if let s = model.session {
                ReaderContent(session: s).id(s.id)
            } else {
                ContentUnavailableView("Choose a book", systemImage: "book",
                                       description: Text("Pick one from the library, or press ⌘O to add one."))
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .background(Theme.paper)
            }
        }
    }
}

struct ReaderContent: View {
    let session: ReaderSession
    @Environment(ReaderUI.self) private var ui

    var body: some View {
        ZStack(alignment: .bottom) {
            Theme.paper.ignoresSafeArea()
            if session.isLoading {
                ProgressView("Opening \(session.book.title)…")
            } else if let e = session.loadError {
                ContentUnavailableView("Can’t open this book", systemImage: "exclamationmark.triangle", description: Text(e))
            } else {
                page
                VStack(spacing: 10) {
                    floating
                    if !ui.focusMode || ui.chromeVisible || session.state.preview != nil {
                        if session.book.hasAudio { TransportBar(session: session).transition(.opacity) }
                        else if ui.focusMode { FocusStrip(session: session).transition(.opacity) }
                    }
                }
                .padding(.horizontal, 20)
                .padding(.bottom, 14)
                .animation(.easeInOut(duration: 0.25), value: session.state.preview != nil)
            }
            if ui.focusMode { FocusHUD(session: session) }
        }
        .onContinuousHover { _ in ui.poke() }
        .navigationTitle(session.book.title)
        .navigationSubtitle(session.book.author)
        .toolbar {
            ToolbarItem(placement: .principal) {
                if session.book.hasAudio && session.hasText {
                    Picker("Mode", selection: Binding(get: { session.state.mode }, set: { session.send(.selectMode($0)) })) {
                        ForEach(ReaderMode.allCases, id: \.self) { Text($0.title).tag($0) }
                    }
                    .pickerStyle(.segmented)
                    .frame(width: 210)
                }
            }
            ToolbarItemGroup(placement: .primaryAction) {
                Button { ui.searching = true } label: { Label("Search", systemImage: "magnifyingglass") }
                    .disabled(!session.hasText)
                Menu {
                    ForEach(ReaderUI.sessionLengths, id: \.self) { m in
                        Button("\(m)-minute focus session") { ui.startSession(minutes: m, reader: session) }
                    }
                    Divider()
                    Button("Focus mode without a timer") { ui.setFocus(true) }
                } label: {
                    Label("Focus", systemImage: "scope")
                } primaryAction: {
                    ui.setFocus(true)
                }
                .help("Focus mode (⇧⌘F)")
            }
        }
        .sheet(isPresented: Binding(get: { ui.searching }, set: { ui.searching = $0 })) {
            SearchView(session: session)
        }
    }

    @ViewBuilder private var page: some View {
        switch session.state.mode {
        case .listen:
            ListenView(session: session)
        case .read, .both:
            if session.flow != nil {
                FlowReaderView(session: session, ui: ui)
            } else if let doc = session.doc {
                PDFPageView(doc: doc)
            } else {
                ListenView(session: session)
            }
        }
    }

    /// Preview actions and "Back to narrator", just above the controls.
    @ViewBuilder private var floating: some View {
        if session.state.preview != nil {
            PreviewBar(session: session)
        } else if session.state.mode == .both, !session.state.follow, ui.movedAway, session.narratorWord != nil {
            HStack(spacing: 8) {
                Button { session.send(.returnToNarration) } label: { Label("Back to narrator", systemImage: "arrow.uturn.backward") }
                Button { listenFromReadingPlace() } label: { Label("Listen from here", systemImage: "play.fill") }
            }
            .buttonStyle(.bordered)
            .controlSize(.large)
            .padding(6)
            .background(.regularMaterial, in: Capsule())
        }
    }

    private func listenFromReadingPlace() {
        guard let text = session.text else { return }
        session.preview(word: text.resolve(session.state.reading))
        session.listenHere()
    }
}

struct PreviewBar: View {
    let session: ReaderSession

    var body: some View {
        let w = session.state.preview.flatMap { session.text?.resolve($0) } ?? 0
        VStack(alignment: .leading, spacing: 10) {
            Text(session.text?.passage(around: w, before: 0, after: 40) ?? "")
                .font(.system(.callout, design: .serif)).foregroundStyle(.secondary).lineLimit(2)
            HStack {
                Button("Read here") { session.send(.readHere) }
                if session.book.hasAudio {
                    Button("Listen here") { session.listenHere() }.keyboardShortcut(.return, modifiers: [])
                        .buttonStyle(.borderedProminent)
                }
                Spacer()
                if session.book.hasAudio, session.state.wantsPlay {
                    Button("The narrator is here now") { session.alignPreviewToNarrator() }
                        .help("Fix sync: nudge the timing so this paragraph matches what you hear")
                }
                Button("Cancel") { session.send(.dismissPreview) }.keyboardShortcut(.cancelAction)
            }
        }
        .padding(14)
        .frame(maxWidth: 680)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 12))
        .shadow(color: .black.opacity(0.1), radius: 8, y: 2)
    }
}

/// The book's original pages, for PDFs with no extractable text to reflow.
struct PDFPageView: NSViewRepresentable {
    let doc: PDFDocument
    func makeNSView(context: Context) -> PDFView {
        let v = PDFView()
        v.autoScales = true
        v.displayMode = .singlePageContinuous
        v.backgroundColor = Theme.paperNS
        v.document = doc
        return v
    }
    func updateNSView(_ v: PDFView, context: Context) { if v.document !== doc { v.document = doc } }
}

/// Listen mode: the cover and the passage being spoken, large and quiet.
struct ListenView: View {
    let session: ReaderSession

    var body: some View {
        VStack(spacing: 28) {
            Spacer(minLength: 20)
            CoverView(book: session.book, image: session.cover)
                .frame(width: 180, height: 270)
            VStack(spacing: 4) {
                Text(session.book.title).font(.system(.title2, design: .serif).weight(.semibold))
                if !session.book.author.isEmpty { Text(session.book.author).foregroundStyle(.secondary) }
            }
            if let n = session.narratorWord, let text = session.text {
                Text(text.passage(around: n, before: 12, after: 40))
                    .font(.system(size: 22, design: .serif))
                    .lineSpacing(6)
                    .multilineTextAlignment(.center)
                    .frame(maxWidth: 620)
                    .animation(.easeInOut(duration: 0.4), value: n)
            }
            Spacer(minLength: 120)
        }
        .padding(.horizontal, 40)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}
