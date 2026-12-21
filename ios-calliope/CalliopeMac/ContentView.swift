import AppKit
import SwiftUI
import UniformTypeIdentifiers

struct ContentView: View {
    @Environment(AppModel.self) private var model
    @Environment(ReaderUI.self) private var ui
    @State private var columns: NavigationSplitViewVisibility = .automatic
    @State private var importing = false
    @State private var importStatus: String?
    @State private var dropTargeted = false
    @State private var keys = KeyMonitor()

    var body: some View {
        @Bindable var model = model
        NavigationSplitView(columnVisibility: $columns) {
            LibrarySidebar(importStatus: importStatus, importing: $importing)
                .navigationSplitViewColumnWidth(min: 220, ideal: 260, max: 340)
        } detail: {
            ReaderPane()
        }
        .toolbar(ui.focusMode ? .hidden : .automatic, for: .windowToolbar)
        .onChange(of: ui.focusMode) { _, on in
            withAnimation(.easeInOut(duration: 0.3)) { columns = on ? .detailOnly : .automatic }
        }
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
            if let urls = n.object as? [URL] { add(urls) } else { chooseLibraryFolder() }
        }
        .onAppear { keys.install(model: model, ui: ui) }
        .sheet(item: Binding(get: { ui.summary }, set: { ui.summary = $0 })) { s in
            SessionSummaryView(summary: s)
        }
    }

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
                importStatus = report.isEmpty ? "No books found in that folder."
                    : ([added > 0 ? "Added \(added) book\(added == 1 ? "" : "s")." : nil].compactMap { $0 } + other).joined(separator: "\n")
            }
            return
        }
        let urls = urls.filter { ImportCoordinator.role(of: $0) != nil }
        guard !urls.isEmpty else { importStatus = "Drop a PDF, its MP3 or M4A audio, and its .words.json together."; return }
        Task { @MainActor in
            do {
                var d = try await model.importer.stage(urls) { msg in Task { @MainActor in importStatus = msg } }
                if let dup = d.duplicateOf, model.store.book(dup) != nil {
                    model.importer.discard(d)
                    importStatus = "That book is already in your library."
                    model.selectedBook = dup
                    return
                }
                if d.title.isEmpty, let first = urls.first { d.title = ImportCoordinator.titleFromFilename(first.deletingPathExtension().lastPathComponent) }
                let book = try model.importer.commit(d)
                model.store.add(book)
                importStatus = d.errors.first ?? d.warnings.first
                model.selectedBook = book.id
            } catch {
                importStatus = error.localizedDescription
            }
        }
    }
}

// MARK: library

struct LibrarySidebar: View {
    @Environment(AppModel.self) private var model
    var importStatus: String?
    @Binding var importing: Bool

    var body: some View {
        @Bindable var model = model
        List(selection: $model.selectedBook) {
            if let plan = model.readingPlan { MacReadingPlanSection(plan: plan) }
            Section("Library") {
                ForEach(model.store.books.sorted { ($0.lastOpenedAt ?? $0.createdAt) > ($1.lastOpenedAt ?? $1.createdAt) }) { b in
                    BookRow(book: b).tag(b.id)
                        .contextMenu {
                            Button("Show Files in Finder") {
                                NSWorkspace.shared.activateFileViewerSelecting([model.store.paths.folder(for: b.id)])
                            }
                            Divider()
                            Button("Remove from Library", role: .destructive) { model.remove(b.id) }
                        }
                }
            }
            if !model.downloadableBooks.isEmpty {
                Section("Your hosted books") {
                    ForEach(model.downloadableBooks) { CatalogRow(book: $0) }
                }
            }
        }
        .listStyle(.sidebar)
        .safeAreaInset(edge: .bottom) {
            VStack(alignment: .leading, spacing: 6) {
                if let s = model.inboxStatus ?? importStatus {
                    Text(s).font(.caption).foregroundStyle(.secondary).lineLimit(4)
                }
                Button { importing = true } label: { Label("Add Book…", systemImage: "plus") }
                    .buttonStyle(.borderless)
                Text("Or drop a book folder, or a PDF with its audio and transcript, here.").font(.caption2).foregroundStyle(.tertiary)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(12)
            .background(.bar)
        }
        .overlay {
            if model.store.books.isEmpty && model.downloadableBooks.isEmpty {
                ContentUnavailableView("No books yet", systemImage: "books.vertical",
                                       description: Text("Add a PDF and its audiobook to read and listen together."))
            }
        }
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
    /// The cached cover only; never renders a PDF page on the main thread for a list row.
    static func cachedCover(for id: UUID) -> NSImage? { NSImage(contentsOfFile: url(for: id).path) }
}
