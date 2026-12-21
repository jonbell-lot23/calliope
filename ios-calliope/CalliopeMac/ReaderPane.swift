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
                // Under Home the book opens out of sight; no spinner.
                if !ui.showingHome { ProgressView("Opening \(session.book.title)…") }
            } else if let e = session.loadError {
                ContentUnavailableView("Can’t open this book", systemImage: "exclamationmark.triangle", description: Text(e))
            } else {
                page
                VStack(spacing: 10) {
                    SyncOfferBanner(bookID: session.book.id)
                    if session.state.preview != nil { PreviewBar(session: session) }
                }
                .padding(.horizontal, 20)
                .padding(.bottom, 14)
                .opacity(ui.showingHome ? 0 : 1)
                .allowsHitTesting(!ui.showingHome)
                .animation(ui.chromeAnimation, value: ui.showingHome)
                .animation(.easeInOut(duration: 0.25), value: session.state.preview != nil)
            }
        }
        // The countdown ring, Read only: in Listen the corner belongs to the player.
        .overlay(alignment: .bottomTrailing) {
            if !session.isLoading, session.state.mode == .read, !ui.showingHome {
                SessionRingView().padding(.trailing, 22).padding(.bottom, 20)
            }
        }
        .navigationTitle(ui.showingHome ? "" : session.book.title)
        .navigationSubtitle(ui.showingHome ? "" : session.book.author)
        .toolbar {
            ToolbarItem(placement: .principal) {
                if session.book.hasAudio && session.hasText {
                    Picker("Mode", selection: Binding(get: { session.state.mode == .read ? ReaderMode.read : .listen },
                                                      set: { session.send(.selectMode($0)) })) {
                        Text("Read").tag(ReaderMode.read)
                        Text("Listen").tag(ReaderMode.listen)
                    }
                    .pickerStyle(.segmented)
                    .frame(width: 150)
                }
            }
            ToolbarItemGroup(placement: .primaryAction) {
                Button { ui.searching = true } label: { Label("Search", systemImage: "magnifyingglass") }
                    .disabled(!session.hasText)
            }
        }
        .sheet(isPresented: Binding(get: { ui.searching }, set: { ui.searching = $0 })) {
            SearchView(session: session)
        }
    }

    @ViewBuilder private var page: some View {
        // Home and Listen show the flowing text too, so moving between them is a slide, not a swap.
        let mode = session.flow != nil && (ui.showingHome || session.state.mode == .listen) ? .read : session.state.mode
        switch mode {
        case .listen:
            ListenView(session: session)
        case .read, .both:
            if session.flow != nil {
                FlowReaderView(session: session, ui: ui)
                    .opacity(session.state.mode == .listen && ui.hideListenText && !ui.showingHome ? 0 : 1)
                    .animation(.easeInOut(duration: 0.35), value: ui.hideListenText)
            } else if let doc = session.doc {
                PDFPageView(doc: doc)
            } else {
                ListenView(session: session)
            }
        }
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
