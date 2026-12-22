import SwiftUI
import UniformTypeIdentifiers

struct LibraryView: View {
    /// On the phone the library is presented from Home: opening a book hands it back rather than pushing here.
    var onOpen: ((UUID) -> Void)? = nil
    var onClose: (() -> Void)? = nil
    @Environment(AppModel.self) private var model
    @Environment(SectionStrip.self) private var strip: SectionStrip?
    @State private var showingActivity = false
    @State private var showingTaste = false
    @State private var showingSettings = false
    @State private var question = ""
    @State private var importing = false
    @State private var flow = ImportFlow()
    @State private var removing: Book?
    /// The last Remove or Finish from the Library, offered for Undo for a few seconds.
    @State private var libraryUndo: LibraryUndo?
    @State private var undoShown = 0
    @State private var details: Book?
    @State private var showPlan = false
    @State private var visibility = NavigationSplitViewVisibility.automatic
    @Environment(\.horizontalSizeClass) private var sizeClass
    @Environment(\.undoManager) private var undoManager

    var body: some View {
        @Bindable var model = model
        @Bindable var store = model.store
        Group {
            if sizeClass == .compact {
                // iPhone: a plain stack. Popping back clears the selection; the book and its audio stay open.
                NavigationStack {
                    if onOpen == nil {
                        sidebar.navigationDestination(item: $model.selectedBook) { _ in detail }
                    } else {
                        sidebar
                    }
                }
            } else {
                NavigationSplitView(columnVisibility: $visibility) { sidebar } detail: { detail }
            }
        }
        .fileImporter(isPresented: $importing, allowedContentTypes: ImportCoordinator.allowedTypes, allowsMultipleSelection: true) { r in
            if case .success(let urls) = r, !urls.isEmpty { flow.start(urls, model: model) }
        }
        .sheet(item: $flow.draft) { d in
            ImportReviewView(draft: d) { edited in flow.commit(edited, model: model) } cancel: { flow.cancel(model: model) }
                .interactiveDismissDisabled()
        }
        .sheet(item: $details) { b in BookDetailsView(book: b) }
        .sheet(isPresented: $showingSettings) { PhoneSettings() }
        .fullScreenCover(isPresented: $showingActivity) { PhoneMotivation() }
        .fullScreenCover(isPresented: $showingTaste) { PhoneTaste() }
        .overlay(alignment: .bottom) {
            if let u = libraryUndo {
                HStack(spacing: 14) {
                    Text(u.message).lineLimit(1)
                    Button("Undo") { withAnimation { model.undo(u); libraryUndo = nil } }.fontWeight(.semibold)
                }
                .font(.subheadline)
                .padding(.horizontal, 18).padding(.vertical, 12)
                .background(.regularMaterial, in: Capsule())
                .shadow(color: .black.opacity(0.14), radius: 10, y: 4)
                .padding(.bottom, 24)
                .transition(.move(edge: .bottom).combined(with: .opacity))
            }
        }
        .task(id: undoShown) {
            guard libraryUndo != nil else { return }
            try? await Task.sleep(for: .seconds(5))
            if !Task.isCancelled { withAnimation { libraryUndo = nil } }
        }
        .task { model.fetchMissingCovers() }
        .sheet(isPresented: $showPlan) {
            if let plan = model.readingPlan { ReadingPlanSheet(plan: plan) }
        }
        .confirmationDialog(removing.map { "Remove “\($0.title)”?" } ?? "", isPresented: Binding(get: { removing != nil }, set: { if !$0 { removing = nil } }), titleVisibility: .visible, presenting: removing) { b in
            Button("Remove Book", role: .destructive) { model.remove(b.id) }
        } message: { b in
            Text("This removes Calliope’s copy of the \(b.formats.lowercased()) and your reading and listening places. It’s kept in Recently Removed for 7 days. The original files in Files aren’t touched.")
        }
        .alert("Import didn’t finish", isPresented: Binding(get: { flow.error != nil }, set: { if !$0 { flow.error = nil } })) {
            Button("OK", role: .cancel) {}
        } message: { Text(flow.error ?? "") }
    }

    private var sidebar: some View {
        @Bindable var store = model.store
        return list
            .navigationTitle("Library")
            .searchable(text: $store.lastQuery, placement: .navigationBarDrawer(displayMode: .always), prompt: "Title or author")
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button { showingSettings = true } label: { Label("Settings", systemImage: "gearshape") }
                }
                ToolbarItem(placement: .primaryAction) {
                    Button { importing = true } label: { Label("Import", systemImage: "plus") }
                        .disabled(flow.isBusy)
                }
                // Activity and Taste are tabs of their own; these only show where there are no tabs.
                if strip == nil {
                    ToolbarItem(placement: .primaryAction) {
                        Button { showingActivity = true } label: { Label("Activity", systemImage: "chart.bar.xaxis") }
                    }
                    ToolbarItem(placement: .primaryAction) {
                        Button { showingTaste = true } label: { Label("Your taste", systemImage: "text.bubble") }
                    }
                }
                if let onClose {
                    ToolbarItem(placement: .cancellationAction) { Button("Done", action: onClose) }
                }
            }
            .safeAreaInset(edge: .bottom) { NowPlayingStrip() }
    }

    @ViewBuilder private var detail: some View {
        if let s = model.session, model.selectedBook == s.book.id {
            ReaderView(session: s).id(s.id)
        } else {
            ContentUnavailableView("Choose a book", systemImage: "books.vertical", description: Text("Your books stay on this device."))
                .background(Theme.paper)
        }
    }

    /// Cover-led, like the Mac: Reading now as large covers, then Up next and the rest as cover grids.
    /// Titles live on long-press and in Details; the plan's notes are in its sheet.
    @ViewBuilder private var list: some View {
        let store = model.store
        let q = store.lastQuery.trimmingCharacters(in: .whitespaces)
        let matches = store.books
            .filter { $0.title.localizedCaseInsensitiveContains(q) || $0.author.localizedCaseInsensitiveContains(q) }
        let now = readingNow
        let rest = store.books.filter { b in !now.contains { $0.id == b.id } && !model.isFinished(b.id) }.sorted { $0.title < $1.title }
        ScrollView {
            VStack(alignment: .leading, spacing: 30) {
                if let status = model.inboxStatus {
                    HStack(spacing: 12) { ProgressView(); Text(status).font(.subheadline).foregroundStyle(.secondary) }
                }
                if flow.isBusy {
                    HStack(spacing: 12) {
                        ProgressView()
                        Text(flow.progress).font(.subheadline).foregroundStyle(.secondary).lineLimit(2)
                        Spacer()
                        Button("Cancel") { flow.cancel(model: model) }.buttonStyle(.borderless)
                    }
                }
                if !q.isEmpty {
                    if matches.isEmpty { ContentUnavailableView.search(text: q) }
                    else { shelf("Matching", matches) }
                } else {
                    // The book you're reading, then big covers of what's current and coming up, and a box to ask.
                    // Past reading (Read, finished, the rest of Calliope) isn't shown here for now; search finds it.
                    let current = now.first
                    if let current { hero(current) }
                    let next = upcoming(after: current, now: now)
                    if !next.isEmpty {
                        LazyVGrid(columns: [GridItem(.flexible(), spacing: 16, alignment: .top), GridItem(.flexible(), spacing: 16, alignment: .top)],
                                  alignment: .leading, spacing: 18) {
                            ForEach(next) { item in
                                if let b = item.book { tile(b, width: nil) } else {
                                    VStack(alignment: .trailing, spacing: 6) {
                                        FetchedCover(title: item.title, author: item.author, tick: model.coversFetched)
                                            .clipShape(RoundedRectangle(cornerRadius: 4, style: .continuous))
                                            .shadow(color: .black.opacity(0.12), radius: 6, y: 3)
                                        Text("Up next").font(.caption).foregroundStyle(.secondary)
                                    }
                                    .contextMenu {
                                        Button { offerUndo(model.finishFromLibrary(title: item.title, author: item.author, book: nil)) } label: {
                                            Label("Mark as complete", systemImage: "checkmark.circle")
                                        }
                                        Button { offerUndo(model.removeFromLibrary(title: item.title, author: item.author, book: nil, reading: false)) } label: {
                                            Label("Mark as not interested", systemImage: "minus.circle")
                                        }
                                        Divider()
                                        mindToggle(item.title, item.author)
                                    }
                                }
                            }
                        }
                    } else {
                        Text("Long-press a book to keep it on your mind; your next books appear here.")
                            .font(.subheadline).foregroundStyle(.secondary)
                    }
                    AskLine(question: $question) {
                        let q = question.trimmingCharacters(in: .whitespacesAndNewlines)
                        guard !q.isEmpty else { return }
                        model.tasteQuestion = q
                        question = ""
                        if let strip { strip.go(.taste) } else { showingTaste = true }
                    }
                }
            }
            .padding(.horizontal, 20)
            .padding(.vertical, 12)
        }
        .background(Theme.paper)
        .overlay {
            if store.books.isEmpty && !flow.isBusy && model.inboxStatus == nil && model.downloadableBooks.isEmpty { EmptyLibrary(importing: $importing, flow: flow).padding(.horizontal, 24) }
        }
    }

    /// In progress (started, not finished) or the plan's Now books, most recently read first.
    private var readingNow: [Book] {
        let store = model.store
        func when(_ b: Book) -> Date {
            [model.activity?.lastRead(b.id), model.syncSeen[b.id]?.date, store.states[b.id]?.updatedAt]
                .compactMap { $0 }.max() ?? .distantPast
        }
        let plan = Set((model.readingPlan?.now ?? []).compactMap { ReadingPlan.book(for: $0, in: store)?.id })
        return store.books.filter { b in
            if PlaceSync.hiddenFromNow(store.states[b.id], lastRead: model.activity?.lastRead(b.id)) || model.isFinished(b.id) { return false }
            let f = PlaceSync.furthestFraction(store.states[b.id], book: b)
            return plan.contains(b.id) || (f > 0.005 && f < 0.995)
        }.sorted { when($0) > when($1) }
    }

    private func title(_ t: String) -> some View {
        Text(t).font(.system(.title2, design: .serif).weight(.semibold))
    }

    /// Three covers across.
    private func shelf(_ name: String, _ books: [Book]) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            title(name)
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 14, alignment: .top), count: 3), alignment: .leading, spacing: 18) {
                ForEach(books) { tile($0, width: nil) }
            }
        }
    }

    /// The book you're reading, large, with Keep reading.
    /// The book you're reading, big, with where you are in it beside the cover (what Home used to show).
    /// Tapping either opens it at your place.
    private func hero(_ b: Book) -> some View {
        Button { if let onOpen { onOpen(b.id) } else { model.selectedBook = b.id } } label: {
            HStack(alignment: .top, spacing: 18) {
                CoverTile(book: b, percent: "", available: model.store.isAvailable(b)).frame(width: 176)
                    .shadow(color: .black.opacity(0.14), radius: 10, y: 6)
                if let s = model.session, s.book.id == b.id, let activity = model.activity {
                    HomeFactsBlock(facts: PhoneHome.facts(s, model: model, activity: activity))
                } else {
                    Text(model.coverLabel(b)).font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
        }
        .buttonStyle(.plain)
    }

    struct UpcomingItem: Identifiable { var title: String; var author: String; var book: Book?; var id: String { MindList.key(title: title, author: "") } }

    /// Other books in progress, then pinned books, then the plan's Up next, each once.
    private func upcoming(after current: Book?, now: [Book]) -> [UpcomingItem] {
        var out: [UpcomingItem] = [], seen = Set<String>()
        func key(_ t: String) -> String { MindList.key(title: t, author: "") }
        if let current { seen.insert(key(current.title)) }
        for b in now where seen.insert(key(b.title)).inserted { out.append(.init(title: b.title, author: b.author, book: b)) }
        for p in model.mind.pins where seen.insert(key(p.title)).inserted {
            let b = model.store.books.first { key($0.title) == key(p.title) }
            if model.showsUpcoming(title: p.title, book: b?.id) { out.append(.init(title: p.title, author: p.author, book: b)) }
        }
        for it in model.readingPlan?.next ?? [] where seen.insert(key(it.title)).inserted {
            let b = ReadingPlan.book(for: it, in: model.store)
            if model.showsUpcoming(title: it.title, book: b?.id) { out.append(.init(title: it.title, author: it.author, book: b)) }
        }
        return out
    }

    /// On my mind: only the books pinned, in a row; a quiet line until there are any.
    @ViewBuilder private var mindRow: some View {
        VStack(alignment: .leading, spacing: 10) {
            title("On my mind")
            if model.mind.pins.isEmpty {
                Text("Long-press a book to keep it on your mind.").font(.subheadline).foregroundStyle(.secondary)
            } else {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(alignment: .top, spacing: 12) {
                        ForEach(model.mind.pins) { pin in
                            let book = model.store.books.first { MindList.key(title: $0.title, author: "") == MindList.key(title: pin.title, author: "") }
                            Group {
                                if let book { tile(book, width: 92) } else {
                                    TypeCover(title: pin.title, author: pin.author).frame(width: 92)
                                        .clipShape(RoundedRectangle(cornerRadius: 4, style: .continuous))
                                        .contextMenu { mindToggle(pin.title, pin.author) }
                                }
                            }
                        }
                    }
                    .padding(.horizontal, 20)
                }
                .padding(.horizontal, -20)
            }
        }
    }

    private func mindToggle(_ title: String, _ author: String) -> some View {
        let on = model.onMind(title, author)
        return Button { withAnimation { model.toggleMind(title, author) } } label: {
            Label(on ? "Remove from On my mind" : "Add to On my mind", systemImage: on ? "minus.circle" : "pin")
        }
    }

    private func tile(_ b: Book, width: CGFloat?) -> some View {
        Button { if let onOpen { onOpen(b.id) } else { model.selectedBook = b.id } } label: {
            CoverTile(book: b, percent: model.coverLabel(b),
                      available: model.store.isAvailable(b))
                .frame(width: width)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(b.title)
        .contextMenu {
            if model.isFinished(b.id) {
                Button { toggleFinished(b) } label: { Label("Mark as Not Finished", systemImage: "arrow.uturn.backward.circle") }
            } else {
                Button { offerUndo(model.finishFromLibrary(title: b.title, author: b.author, book: b.id)) } label: { Label("Mark as complete", systemImage: "checkmark.circle") }
            }
            Button { offerUndo(model.removeFromLibrary(title: b.title, author: b.author, book: b.id, reading: true)) } label: { Label("Mark as not interested", systemImage: "minus.circle") }
            Divider()
            Button { if let onOpen { onOpen(b.id) } else { model.selectedBook = b.id } } label: { Label("Open", systemImage: "book") }
            Button { details = b } label: { Label("Details", systemImage: "info.circle") }
            mindToggle(b.title, b.author)
            Button(role: .destructive) { removing = b } label: { Label("Remove…", systemImage: "trash") }
        } preview: {
            VStack(alignment: .leading, spacing: 4) {
                Text(b.title).font(.system(.headline, design: .serif))
                if !b.author.isEmpty { Text(b.author).font(.subheadline).foregroundStyle(.secondary) }
            }
            .padding()
        }
    }

    /// Undoable with shake (or three-finger swipe); syncs either way.
    /// Does a Remove or Finish and offers Undo for a few seconds.
    private func offerUndo(_ u: @autoclosure () -> LibraryUndo) {
        withAnimation {
            libraryUndo = u()
            undoShown += 1
        }
    }

    private func toggleFinished(_ b: Book) {
        let was = model.isFinished(b.id)
        let before = withAnimation { model.setFinished(b.id, !was) }
        undoManager?.registerUndo(withTarget: model) { m in withAnimation { m.restoreFinish(b.id, before) } }
        undoManager?.setActionName(was ? "Mark as Not Finished" : "Mark as Finished")
    }

    private func row(_ b: Book, continuing: Bool) -> some View {
        Button { if let onOpen { onOpen(b.id) } else { model.selectedBook = b.id } } label: {
            BookRow(book: b, continuing: continuing, available: model.store.isAvailable(b), state: model.store.states[b.id])
                .contentShape(Rectangle())
        }
            .buttonStyle(.plain)
            .accessibilityHint("Opens the book, paused")
            .contextMenu {
                Button { model.selectedBook = b.id } label: { Label("Open", systemImage: "book") }
                Button { details = b } label: { Label("Details", systemImage: "info.circle") }
                Button(role: .destructive) { removing = b } label: { Label("Remove…", systemImage: "trash") }
            }
            .swipeActions {
                Button(role: .destructive) { removing = b } label: { Label("Remove", systemImage: "trash") }
                Button { details = b } label: { Label("Details", systemImage: "info.circle") }
            }
            .listRowBackground(model.selectedBook == b.id ? Theme.accent.opacity(0.14) : Theme.card)
    }
}

struct BookRow: View {
    let book: Book
    let continuing: Bool
    let available: Bool
    let state: ReadingState?
    @Environment(AppModel.self) private var model
    @State private var cover: UIImage?

    var body: some View {
        HStack(spacing: 14) {
            CoverView(book: book, image: cover).frame(width: continuing ? 56 : 44, height: continuing ? 80 : 62)
            VStack(alignment: .leading, spacing: 3) {
                Text(book.title).font(.system(continuing ? .title3 : .body, design: .serif).weight(.semibold)).lineLimit(2)
                if !book.author.isEmpty { Text(book.author).font(.subheadline).foregroundStyle(.secondary).lineLimit(1) }
                HStack(spacing: 6) {
                    if !available { Label("Files missing", systemImage: "exclamationmark.triangle").foregroundStyle(.orange) }
                    else { Text(book.formats) }
                    Text("· " + PlaceSync.percentLabel(PlaceSync.furthestFraction(state, book: book)))
                }
                .font(.caption).foregroundStyle(.secondary)
                if let d = book.lastOpenedAt { Text(d, format: .relative(presentation: .named)).font(.caption2).foregroundStyle(.tertiary) }
            }
        }
        .padding(.vertical, 4)
        .accessibilityElement(children: .combine)
        .task(id: book.id) {
            let b = book, paths = model.store.paths
            cover = await Task.detached { CoverStore.cover(for: b, paths: paths) }.value
        }
    }
}

struct EmptyLibrary: View {
    @Binding var importing: Bool
    let flow: ImportFlow
    @Environment(AppModel.self) private var model

    var body: some View {
        VStack(spacing: 16) {
            Text("A quiet place for a book and its narrator.")
                .font(.system(.title2, design: .serif)).multilineTextAlignment(.center)
            Text("Choose a PDF and its MP3 or M4A audiobook from Files. Add the `.words.json` from the Mac transcriber to keep text and voice in step.")
                .font(.subheadline).foregroundStyle(.secondary).multilineTextAlignment(.center)
            Button { importing = true } label: { Label("Import from Files", systemImage: "folder").frame(maxWidth: .infinity) }
                .buttonStyle(.borderedProminent).controlSize(.large)
            Button("Try the 90-second sample") { flow.importSample(model: model) }
                .buttonStyle(.bordered)
        }
        .padding(.vertical, 24)
        .frame(maxWidth: 420)
        .frame(maxWidth: .infinity)
    }
}

/// When a book is playing and you're back at the library, one tap returns to it.
struct NowPlayingStrip: View {
    @Environment(AppModel.self) private var model
    var body: some View {
        if let s = model.session, model.selectedBook == nil, s.player.isLoaded {
            HStack(spacing: 12) {
                Button { model.selectedBook = s.book.id } label: {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(s.book.title).font(.system(.subheadline, design: .serif).weight(.semibold)).lineLimit(1)
                        Text("\(Clock.format(s.player.time)) of \(Clock.format(s.player.duration))").font(.caption).foregroundStyle(.secondary).monospacedDigit()
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                .buttonStyle(.plain)
                .accessibilityHint("Opens the book")
                Button { s.send(.togglePlay) } label: {
                    Image(systemName: s.state.wantsPlay ? "pause.fill" : "play.fill").font(.title2).frame(width: 44, height: 44)
                }
                .accessibilityLabel(s.state.wantsPlay ? "Pause" : "Play")
            }
            .padding(.horizontal, 16).padding(.vertical, 8)
            .background(.bar)
        }
    }
}

/// Staging → review → commit, with cancellation at every step and nothing in the library until commit.
@MainActor @Observable
final class ImportFlow {
    var draft: ImportDraft?
    var progress = ""
    var error: String?
    private(set) var isBusy = false
    private var task: Task<Void, Never>?

    func start(_ urls: [URL], model: AppModel) {
        guard !isBusy else { return }
        isBusy = true
        progress = "Preparing…"
        let importer = model.importer
        task = Task {
            do {
                var d = try await importer.stage(urls) { msg in Task { @MainActor in self.progress = msg } }
                try Task.checkCancellation()
                let hashes = Set(([d.pdf].compactMap { $0 } + d.audio).map(\.sha256))
                d.duplicateOf = model.store.duplicate(ofHashes: hashes)?.id
                draft = d
            } catch is CancellationError {
            } catch {
                self.error = error.localizedDescription
            }
            isBusy = false
        }
    }

    func importSample(model: AppModel) {
        let names = ["sample.pdf", "sample.mp3", "sample.words.json"]
        let urls = names.compactMap { n in Bundle.main.url(forResource: (n as NSString).deletingPathExtension, withExtension: (n as NSString).pathExtension) }
        start(urls, model: model)
    }

    func commit(_ d: ImportDraft, model: AppModel) {
        draft = nil
        do {
            let book = try model.importer.commit(d)
            model.store.add(book)
            model.selectedBook = book.id
        } catch {
            model.importer.discard(d)
            self.error = "The book couldn’t be saved: \(error.localizedDescription)"
        }
    }

    func cancel(model: AppModel) {
        task?.cancel()
        if let d = draft { model.importer.discard(d) }
        draft = nil
        isBusy = false
    }
}

struct CatalogRow: View {
    let book: CatalogBook
    @Environment(AppModel.self) private var model

    var body: some View {
        let st = model.catalog.status[book.slug]
        HStack(spacing: 14) {
            VStack(alignment: .leading, spacing: 4) {
                Text(book.title).font(.system(.body, design: .serif).weight(.semibold))
                Text(book.author).font(.subheadline).foregroundStyle(.secondary)
                if let st, st.error == nil {
                    if st.finishing { Text("Adding to your library…").font(.caption).foregroundStyle(.secondary) }
                    else {
                        ProgressView(value: st.expected > 0 ? Double(st.received) / Double(st.expected) : 0)
                        Text(st.expected > 0 ? "\(ByteCountFormatter.string(fromByteCount: st.received, countStyle: .file)) of \(ByteCountFormatter.string(fromByteCount: st.expected, countStyle: .file))" : "Starting…")
                            .font(.caption).foregroundStyle(.secondary).monospacedDigit()
                    }
                } else if let err = st?.error {
                    Text(err).font(.caption).foregroundStyle(.orange).lineLimit(2)
                }
            }
            Spacer()
            if let st, st.error == nil {
                Button { model.catalog.cancel(book) } label: { Image(systemName: "xmark.circle").font(.title2) }
                    .buttonStyle(.borderless).accessibilityLabel("Cancel download")
            } else {
                Button(st?.error == nil ? "Download" : "Retry") { model.catalog.download(book) }
                    .buttonStyle(.borderedProminent).controlSize(.small)
            }
        }
        .padding(.vertical, 4)
        .listRowBackground(Theme.card)
    }
}

/// The activity log as a CSV file for sharing.
struct ActivityCSV: Transferable {
    var text: String
    static var transferRepresentation: some TransferRepresentation {
        DataRepresentation(exportedContentType: .commaSeparatedText) { Data($0.text.utf8) }
            .suggestedFileName("Calliope Activity.csv")
    }
}

/// A cover with just the percentage under it.
struct CoverTile: View {
    let book: Book
    let percent: String
    var available = true
    @Environment(AppModel.self) private var model
    @State private var cover: UIImage?

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            CoverView(book: book, image: cover)
                .aspectRatio(2 / 3, contentMode: .fit)
                .shadow(color: .black.opacity(0.12), radius: 6, y: 3)
                .overlay(alignment: .topTrailing) {
                    if !available { Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange).padding(6) }
                }
            Text(percent).font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                .frame(maxWidth: .infinity, alignment: .trailing)
        }
        .task(id: book.id) {
            let b = book, paths = model.store.paths
            cover = await Task.detached { CoverStore.cover(for: b, paths: paths) }.value
        }
    }
}

/// The books you've read, shared from the Mac through iCloud: a dense cover grid, titles on long-press.
struct PhoneReadShelf: View {
    let root: URL?
    /// Books finished in Calliope, newest first: shown at the top with the day each was finished.
    var finished: [Book] = []
    var tile: (Book) -> AnyView
    @State private var shelf: SharedShelf?

    var body: some View {
        // The collection gets Calliope's finished books too: show each once, as finished here.
        let shared = (shelf?.books ?? []).filter { e in !finished.contains { CollectionEntry.sameTitle($0.title, e.title) } }
        Group {
            if !shared.isEmpty || !finished.isEmpty {
                VStack(alignment: .leading, spacing: 16) {
                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                        Text("Read").font(.system(.title2, design: .serif).weight(.semibold))
                        Text("\(shared.count + finished.count)").foregroundStyle(.secondary)
                    }
                    if !finished.isEmpty {
                        VStack(alignment: .leading, spacing: 8) {
                            Text("FINISHED IN CALLIOPE").font(.caption.weight(.semibold)).tracking(1).foregroundStyle(.secondary)
                            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 14, alignment: .top), count: 3), alignment: .leading, spacing: 18) {
                                ForEach(finished) { tile($0) }
                            }
                        }
                    }
                    if let root { ForEach(SharedShelf.groups, id: \.self) { g in
                        let list = shared.filter { $0.group == g }
                        if !list.isEmpty {
                            VStack(alignment: .leading, spacing: 8) {
                                Text(g.uppercased()).font(.caption.weight(.semibold)).tracking(1).foregroundStyle(.secondary)
                                LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 10), count: 4), spacing: 12) {
                                    ForEach(list) { ReadCoverTile(entry: $0, root: root) }
                                }
                            }
                        }
                    } }
                }
            } else {
                Color.clear.frame(height: 1)
            }
        }
        .task(id: root) {
            guard let root else { return }
            for _ in 0..<10 {
                let r = root
                if let s = await Task.detached(operation: { SharedShelf.load(root: r) }).value { shelf = s; return }
                try? await Task.sleep(for: .seconds(3))
            }
        }
    }
}

private struct ReadCoverTile: View {
    let entry: SharedShelf.Entry
    let root: URL
    @Environment(AppModel.self) private var model
    @State private var image: UIImage?

    var body: some View {
        Group {
            if let image { Color.clear.overlay(alignment: .bottom) { Image(uiImage: image).resizable().aspectRatio(contentMode: .fit) } }
            else { TypeCover(title: entry.title, author: entry.author) }
        }
        .aspectRatio(2 / 3, contentMode: .fit)
        .clipShape(RoundedRectangle(cornerRadius: 3, style: .continuous))
        .shadow(color: .black.opacity(0.1), radius: 2, y: 1)
        .contextMenu {
            Button { withAnimation { model.toggleMind(entry.title, entry.author) } } label: {
                Label(model.onMind(entry.title, entry.author) ? "Remove from On my mind" : "Add to On my mind", systemImage: "pin")
            }
            Text(entry.title)
            Text(entry.author)
        }
        .accessibilityLabel("\(entry.title), \(entry.author)")
        .task(id: entry.id) {
            guard let name = entry.cover else { return }
            let url = root.appendingPathComponent("shelf/covers/\(name)")
            for _ in 0..<10 {
                if FileManager.default.fileExists(atPath: url.path) {
                    image = await Task.detached { UIImage(contentsOfFile: url.path) }.value
                    return
                }
                try? FileManager.default.startDownloadingUbiquitousItem(at: url)
                try? await Task.sleep(for: .seconds(3))
            }
        }
    }
}

/// Activity on the phone: the same page as the Mac's, scrolling, two records across.
struct PhoneMotivation: View {
    @Environment(AppModel.self) private var model
    @Environment(SectionStrip.self) private var strip: SectionStrip?
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            ScrollView {
                MotivationView(columns: 2, gutter: 14) {
                    ShareLink(item: ActivityCSV(text: model.activity?.csv() ?? ""),
                              preview: SharePreview("Calliope Activity.csv")) { Label("Export CSV", systemImage: "square.and.arrow.up") }
                        .font(.callout)
                }
                .padding(20)
            }
            .background(Theme.paper)
            .navigationTitle("Activity")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { if strip == nil { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } } }
        }
    }
}

/// A one-line box in the library: ask the taste chat what to read next.
private struct AskLine: View {
    @Binding var question: String
    let submit: () -> Void
    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: "text.bubble").foregroundStyle(.secondary)
            TextField("Ask about what to read next…", text: $question)
                .submitLabel(.send)
                .onSubmit(submit)
        }
        .padding(.horizontal, 14).padding(.vertical, 12)
        .background(Theme.card, in: Capsule())
        .overlay(Capsule().strokeBorder(Color.primary.opacity(0.08)))
    }
}

/// A cover fetched for a book not in Calliope (see CoverFetcher), or the typographic one until there is one.
private struct FetchedCover: View {
    let title: String
    let author: String
    let tick: Int
    @State private var image: UIImage?
    var body: some View {
        Group {
            if let image { Color.clear.overlay(alignment: .bottom) { Image(uiImage: image).resizable().aspectRatio(contentMode: .fit) } }
            else { TypeCover(title: title, author: author) }
        }
        .aspectRatio(2 / 3, contentMode: .fit)
        .task(id: tick) {
            let t = title, a = author
            image = await Task.detached { CoverFetcher.cached(title: t, author: a).flatMap { UIImage(contentsOfFile: $0.path) } }.value
        }
    }
}
