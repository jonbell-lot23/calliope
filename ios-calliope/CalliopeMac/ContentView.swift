import AppKit
import SwiftUI
import UniformTypeIdentifiers

struct ContentView: View {
    @Environment(AppModel.self) private var model
    @Environment(ReaderUI.self) private var ui
    @Environment(ActivityStore.self) private var activity
    @State private var importing = false
    @State private var dropTargeted = false
    @State private var keys = KeyMonitor()
    @State private var swipe = SectionSwipe()
    private var reduceMotion: Bool { NSWorkspace.shared.accessibilityDisplayShouldReduceMotion }

    /// Where the reader's text sits: beside the cover on Home, centred in Read. In Listen it stays where it was
    /// and fades, giving way to the lyrics.
    private func textShift(_ s: ReaderSession, _ layout: HomeLayout) -> CGFloat {
        if reduceMotion && !ui.showingHome { return 0 }
        return ui.showingHome || isListening(s) ? layout.shift : 0
    }

    private func isListening(_ s: ReaderSession) -> Bool { !ui.showingHome && s.state.mode != .read }

    var body: some View {
        GeometryReader { g in
            let layout = HomeLayout(size: g.size)
            let w = g.size.width, h = g.size.height
            // The four sections side by side, a window wide each: Read, Library, Activity, Taste. Changing
            // section slides the whole strip, through any in between. All four stay alive, so nothing is
            // rebuilt and the reader's text never reflows.
            HStack(spacing: 0) {
                readSection(layout, size: g.size).frame(width: w, height: h).clipped()
                LibraryView().frame(width: w, height: h)
                MacMotivation().frame(width: w, height: h)
                MacTaste().frame(width: w, height: h)
            }
            .frame(width: w * CGFloat(AppSection.allCases.count), height: h, alignment: .leading)
            .offset(x: -CGFloat(ui.section.rawValue) * w)
            .frame(width: w, height: h, alignment: .leading)
            .clipped()
            .overlay { GridDebugOverlay(grid: layout.grid) }
        }
        .ignoresSafeArea(.container, edges: .top)
        .onAppear { MacWindow.quietTitleBar() }
        .animation(.spring(response: 0.55, dampingFraction: 0.9), value: model.session?.state.mode)
        .animation(ReaderUI.listenSpring, value: ui.hideListenText)
        .animation(ReaderUI.listenSpring, value: ui.hideListenCover)
        .modifier(ImportHandling(importing: $importing, dropTargeted: $dropTargeted, add: add, chooseFolder: chooseLibraryFolder))
        .onAppear {
            keys.install(model: model, ui: ui); swipe.install(ui: ui)
            CurrentBook.choose(model: model, ui: ui, activity: activity)
        }
        .onChange(of: model.store.books.count) { _, _ in CurrentBook.choose(model: model, ui: ui, activity: activity) }
    }

    /// Section 1: the book you're reading, at your place (or, with none open, a way to the Library).
    @ViewBuilder private func readSection(_ layout: HomeLayout, size: CGSize) -> some View {
        ZStack(alignment: .topLeading) {
                Theme.paper
                // Home's page IS the reader: the book is opened at your place under Home and its text shifted
                // right beside the cover. Keep reading slides it back to centre while the cover leaves.
                if let s = model.session {
                    let listening = isListening(s)
                    ReaderShell(session: s, grid: layout.grid)
                        .frame(width: size.width, height: size.height)
                        .offset(x: textShift(s, layout))
                        .opacity(listening ? 0 : 1)
                        .allowsHitTesting(!ui.showingHome && !listening && !ui.showingPage)
                        // Under Library, Activity or Taste the book can't be scrolled or read out from behind.
                        .accessibilityHidden(ui.showingPage)
                    if !s.isLoading, s.loadError == nil, s.book.hasAudio {
                        ListenLayer(session: s, layout: layout)
                            .opacity(listening ? 1 : 0)
                            .allowsHitTesting(listening)
                    }
                    CoverLayer(session: s, layout: layout)
                }
                if model.session == nil, !model.store.books.isEmpty {
                    VStack(spacing: 12) {
                        Text("Pick a book").font(.system(size: 30, weight: .semibold, design: .serif))
                        Button("Go to Library") { ui.go(.library) }.buttonStyle(.link)
                    }
                    .frame(width: size.width, height: size.height)
                }
                if let s = model.session, !ui.showingPage, !s.isLoading {
                    ChromeCorner()
                        .frame(width: size.width, height: size.height, alignment: .topTrailing)
                }
        }
    }
}

/// Adding books: the file picker and dropping files anywhere on the window.
private struct ImportHandling: ViewModifier {
    @Binding var importing: Bool
    @Binding var dropTargeted: Bool
    let add: ([URL]) -> Void
    let chooseFolder: () -> Void

    func body(content: Content) -> some View {
        content
        .fileImporter(isPresented: $importing, allowedContentTypes: ImportCoordinator.allowedTypes + [.folder], allowsMultipleSelection: true) { r in
            if case .success(let urls) = r { add(urls) }
        }
        .onDrop(of: [.fileURL], isTargeted: $dropTargeted) { providers in
            Task {
                var urls: [URL] = []
                for p in providers {
                    if let u = try? await p.loadItem(forTypeIdentifier: UTType.fileURL.identifier) as? Data,
                       let url = URL(dataRepresentation: u, relativeTo: nil) { urls.append(url) }
                }
                add(urls)
            }
            return true
        }
        .overlay {
            if dropTargeted {
                RoundedRectangle(cornerRadius: 12).strokeBorder(Theme.accent, style: StrokeStyle(lineWidth: 3, dash: [8]))
                    .padding(8).allowsHitTesting(false)
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: .calliopeImport)) { _ in importing = true }
        .onReceive(NotificationCenter.default.publisher(for: .calliopeImportFolders)) { n in
            if let urls = n.object as? [URL] { add(urls) } else { chooseFolder() }
        }
    }
}

extension ContentView {

    /// "Import Books from a Folder…": every book folder inside the chosen folder, copied in one go.
    private func chooseLibraryFolder() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.allowsMultipleSelection = true
        panel.prompt = "Import"
        panel.message = "Choose a book folder, or a folder of book folders. Files are copied; the originals stay put."
        if panel.runModal() == .OK { add(panel.urls) }
    }

    /// Folders are imported whole (copied). Otherwise a PDF, its audio and its .words.json,
    /// chosen or dropped together, become one book.
    private func add(_ urls: [URL]) {
        let folders = urls.filter { (try? $0.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true }
        if !folders.isEmpty {
            Task { @MainActor in
                let report = await model.importFolders(folders)
                let added = report.filter { $0.hasPrefix("Added ") }.count
                let other = report.filter { !$0.hasPrefix("Added ") }
                ui.notice = report.isEmpty ? "No books found in that folder."
                    : ([added > 0 ? "Added \(added) book\(added == 1 ? "" : "s")." : nil].compactMap { $0 } + other).joined(separator: "\n")
            }
            return
        }
        let urls = urls.filter { ImportCoordinator.role(of: $0) != nil }
        guard !urls.isEmpty else { ui.notice = "Drop a book folder, or a PDF with its MP3 or M4A audio and its .words.json."; return }
        Task { @MainActor in
            do {
                var d = try await model.importer.stage(urls) { msg in Task { @MainActor in ui.notice = msg } }
                if let dup = model.store.duplicate(ofHashes: Set(([d.pdf].compactMap { $0 } + d.audio).map(\.sha256))) {
                    model.importer.discard(d)
                    ui.notice = "That book is already in your library."
                    ui.open(dup.id, model: model)
                    return
                }
                if d.title.isEmpty, let first = urls.first { d.title = ImportCoordinator.titleFromFilename(first.deletingPathExtension().lastPathComponent) }
                let book = try model.importer.commit(d)
                model.store.add(book)
                ui.notice = d.errors.first ?? d.warnings.first
                ui.open(book.id, model: model)
            } catch {
                ui.notice = error.localizedDescription
            }
        }
    }
}

/// The reader with its chapter rail laid over the left edge (so opening the rail never reflows the text).
struct ReaderShell: View {
    let session: ReaderSession
    let grid: MacGrid
    @Environment(AppModel.self) private var model
    @Environment(ReaderUI.self) private var ui

    var body: some View {
        ZStack(alignment: .leading) {
            ReaderPane()
            if !session.isLoading, session.state.mode == .read {
                ChapterRail(session: session, grid: grid)
                    .opacity(ui.showingHome ? 0 : 1)
                    .allowsHitTesting(!ui.showingHome)
                    .animation(ui.chromeAnimation, value: ui.showingHome)
            }
        }
        .background(Theme.paper)
        // While reading the bar stays away; the round button at the top right brings it back.
        .toolbar(ui.toolbarShown && !ui.showingPage && ReaderChrome.shared.revealed ? .automatic : .hidden, for: .windowToolbar)
        .animation(ReaderChrome.animation, value: ReaderChrome.shared.revealed)
        .onAppear { ui.applyPendingStart(session); ui.noBoth(session) }
        .onChange(of: session.isLoading) { _, l in
            ui.applyPendingStart(session); ui.noBoth(session)
            if !l { model.chapterTimes.record(session, chapters: ui.chapters(for: session)) }
        }
        // The Mac has two modes: Read and Listen. Anything that asks for Both (Play in Read, Listen here,
        // a place saved on the iPhone) lands in Listen.
        .onChange(of: session.state.mode) { _, _ in ui.noBoth(session) }
        .onChange(of: ui.showingHome) { _, home in if !home { ui.applyPendingStart(session) } }
    }
}

struct BookRow: View {
    @Environment(AppModel.self) private var model
    let book: Book

    var body: some View {
        HStack(spacing: 10) {
            CoverView(book: book, image: CoverStore.cachedCover(for: book.id))
                .frame(width: 34, height: 50)
            VStack(alignment: .leading, spacing: 2) {
                Text(book.title).font(.system(.body, design: .serif)).lineLimit(2)
                if !book.author.isEmpty { Text(book.author).font(.caption).foregroundStyle(.secondary).lineLimit(1) }
                if let p = progress {
                    ProgressView(value: p).progressViewStyle(.linear).controlSize(.mini).tint(Theme.accent)
                }
            }
        }
        .padding(.vertical, 3)
    }

    private var progress: Double? {
        let s = model.store.state(for: book.id)
        if book.hasAudio, book.totalDuration > 0, s.narratorTime > 0 { return min(1, s.narratorTime / book.totalDuration) }
        if let pages = book.pdf?.pageCount, pages > 0, s.reading.page > 0 { return min(1, Double(s.reading.page) / Double(pages)) }
        return nil
    }
}

struct CatalogRow: View {
    @Environment(AppModel.self) private var model
    let book: CatalogBook

    var body: some View {
        let st = model.catalog.status[book.slug]
        HStack {
            VStack(alignment: .leading, spacing: 2) {
                Text(book.title).font(.system(.body, design: .serif)).lineLimit(2)
                Text(book.author).font(.caption).foregroundStyle(.secondary)
                if let st, st.error == nil, st.expected > 0 {
                    ProgressView(value: Double(st.received), total: Double(st.expected)).controlSize(.mini)
                } else if let e = st?.error {
                    Text(e).font(.caption2).foregroundStyle(.red).lineLimit(2)
                }
            }
            Spacer()
            if model.catalog.isDownloading(book.slug) {
                Button { model.catalog.cancel(book) } label: { Image(systemName: "xmark.circle") }
                    .buttonStyle(.borderless).help("Cancel download")
            } else {
                Button(st?.error == nil ? "Get" : "Retry") { model.catalog.download(book) }
                    .buttonStyle(.borderless)
            }
        }
    }
}

extension CoverStore {
    /// The cached cover only, with any dark edge line trimmed; never renders a PDF page on the main thread.
    static func cachedCover(for id: UUID) -> NSImage? {
        let key = id.uuidString as NSString
        if let hit = trimmed.object(forKey: key) { return hit }
        guard let img = NSImage(contentsOfFile: url(for: id).path) else { return nil }
        let out = trimmedCover(img)
        trimmed.setObject(out, forKey: key)
        return out
    }

    private static let trimmed = NSCache<NSString, NSImage>()
}

/// Any cover, with dark edge lines trimmed (see CoverTrim).
func trimmedCover(_ img: NSImage) -> NSImage {
    guard let cg = img.cgImage(forProposedRect: nil, context: nil, hints: nil) else { return img }
    let t = CoverTrim.trim(cg)
    return t === cg ? img : NSImage(cgImage: t, size: NSSize(width: t.width, height: t.height))
}

/// The book's cover, on Home and in Listen, at its place on the grid. It slides to and from the left edge.
struct CoverLayer: View {
    let session: ReaderSession
    let layout: HomeLayout
    @Environment(ReaderUI.self) private var ui

    var body: some View {
        let listen = !ui.showingHome && session.state.mode != .read
        let rect: CGRect = ui.showingHome ? layout.homeCover
            : listen ? layout.listen(cover: !ui.hideListenCover, text: session.flow != nil && !ui.hideListenText).cover : .zero
        let shown = rect != .zero
        let r = shown ? rect : CGRect(x: -(layout.homeCover.width + 120), y: layout.homeCover.minY,
                                      width: max(layout.homeCover.width, 200), height: max(layout.homeCover.height, 300))
        CoverView(book: session.book, image: CoverStore.cachedCover(for: session.book.id) ?? session.cover.map(trimmedCover))
            .frame(width: r.width, height: r.height)
            .shadow(color: .black.opacity(0.18), radius: 24, y: 12)
            .offset(x: r.minX, y: r.minY)
            .opacity(listen && ui.hideListenCover ? 0 : 1)
            .allowsHitTesting(false)
    }
}

/// Listen: the player under the cover and the lyrics beside it, in whichever of the four arrangements the
/// Cover and Text toggles ask for.
struct ListenLayer: View {
    let session: ReaderSession
    let layout: HomeLayout
    @Environment(ReaderUI.self) private var ui

    var body: some View {
        let hasText = session.flow != nil
        let l = layout.listen(cover: !ui.hideListenCover, text: hasText && !ui.hideListenText)
        ZStack(alignment: .topLeading) {
            if hasText {
                // Always mounted, so hiding and showing the text keeps its place; it moves and fades.
                let r = l.lyrics != .zero ? l.lyrics : layout.listen(cover: !ui.hideListenCover, text: true).lyrics
                LyricsView(session: session, height: r.height)
                    .frame(width: r.width, height: r.height)
                    .offset(x: r.minX, y: r.minY)
                    .opacity(l.lyrics != .zero ? 1 : 0)
                    .allowsHitTesting(l.lyrics != .zero)
            }
            PlayerPanel(session: session, showTitle: l.title)
                .frame(width: l.player.width)
                .offset(x: l.player.minX, y: l.player.minY)
        }
        .frame(width: layout.size.width, height: layout.size.height, alignment: .topLeading)
    }
}

/// The top-right corner while reading: the round button when asked for (a click on the text, or the pointer at
/// the very top edge), always there in Listen, where a click on the text means something else.
private struct ChromeCorner: View {
    @Environment(AppModel.self) private var model
    var chrome = ReaderChrome.shared

    var body: some View {
        let listening = model.session?.state.mode != .read
        ZStack(alignment: .topTrailing) {
            // A strip along the top edge: resting the pointer there offers the button, not the whole bar.
            Color.clear.frame(height: 10).frame(maxWidth: .infinity)
                .contentShape(Rectangle())
                .onContinuousHover { if case .active = $0 { chrome.peek() } }
            if !chrome.revealed && (chrome.peeking || listening) {
                ChromePeekButton().padding(.top, 14).padding(.trailing, 16)
            }
        }
    }
}

/// The window's title bar is transparent and untitled, so with the toolbar away only the text is left.
@MainActor enum MacWindow {
    static func quietTitleBar() {
        for w in NSApp.windows where w.identifier?.rawValue == "main" || w.title == "Calliope" {
            w.styleMask.insert(.fullSizeContentView)
            w.titlebarAppearsTransparent = true
            w.titleVisibility = .hidden
            #if DEBUG
            // Screenshots: CALLIOPE_WINDOW=1350x850 sizes the window; CALLIOPE_APPEARANCE=dark|light.
            let env = ProcessInfo.processInfo.environment
            if let s = env["CALLIOPE_WINDOW"]?.split(separator: "x").compactMap({ Double($0) }), s.count == 2 {
                w.setContentSize(NSSize(width: s[0], height: s[1]))
            }
            if let a = env["CALLIOPE_APPEARANCE"] { NSApp.appearance = NSAppearance(named: a == "dark" ? .darkAqua : .aqua) }
            #endif
        }
    }
}

/// Activity, full window on the 16-column grid: the strip's third section.
private struct MacMotivation: View {
    @Environment(ReaderUI.self) private var ui
    @Environment(ActivityStore.self) private var activity

    var body: some View {
        GeometryReader { g in
            let grid = MacGrid(size: g.size)
            ScrollView {
                VStack(alignment: .leading, spacing: 36) {
                    Text("Activity").font(.system(size: 30, weight: .semibold, design: .serif))
                    MotivationView(columns: grid.columns >= 16 ? 3 : 2, gutter: grid.gutter) {
                        Button("Export CSV…") { ActivityExporter.run(activity) }.buttonStyle(.link).font(.callout)
                    }
                }
                .padding(.horizontal, grid.margin)
                .padding(.top, grid.margin + 28)
                .padding(.bottom, grid.margin)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .environment(\.macGrid, grid)
        }
        .background(Theme.paper)
    }
}
