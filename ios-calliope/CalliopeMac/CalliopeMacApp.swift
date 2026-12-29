import AppKit
import SwiftUI

@main
struct CalliopeMacApp: App {
    @NSApplicationDelegateAdaptor(MacAppDelegate.self) private var delegate
    @State private var model = AppModel()
    @State private var ui = ReaderUI()
    @State private var activity = ActivityStore(paths: .live)
    @State private var tracker: ActivityTracker?
    @Environment(\.scenePhase) private var phase

    var body: some Scene {
        Window("Calliope", id: "main") {
            ContentView()
                .environment(model)
                .environment(ui)
                .environment(activity)
                .onAppear {
                    MacAppearance.apply()
                    // Straight back to where you were: the book you were reading, the library, or Activity.
                    // Straight back to the book you were reading, at your place; the Library only with no books.
                    ui.restore(AppRoute.opening(books: model.store.books), model: model)
                    if tracker == nil { tracker = ActivityTracker(store: activity) }
                    tracker?.start(model: model, ui: ui)
                    PlaceSyncer.apply(model: model, ui: ui)
                    activity.seed(fromOtherDevices: PlaceSyncer.folder(model.store.paths), books: model.store.books)
                    if AppPaths.sandboxRoot == nil {
                        model.startSync(activity: activity, deviceName: Host.current().localizedName ?? "Mac", platform: "mac")
                    }
                    model.warmChapterTimes()
                    // Covers for every book (the cache is per version), so no slot waits on a book being opened.
                    CoverStore.alternate = { ReadCollection.coverURL(title: $0.title, author: $0.author) }
                    model.fetchMissingCovers { ReadCollection.coverURL(title: $0, author: $1) != nil }
                    let books = model.store.books, paths = model.store.paths
                    Task { await CoverStore.warm(books, paths: paths); CoverCache.shared.generation += 1 }
                }
                .onChange(of: model.syncSeen.count) { _, _ in
                    for (id, s) in model.syncSeen { ui.elsewhere[id] = s }
                }
                .onChange(of: model.syncNote) { _, n in if let n { ui.notice = n } }
                .onChange(of: model.coversFetched) { _, _ in CoverCache.shared.generation += 1 }
                .onChange(of: ui.route(model: model)) { _, r in r.save() }
                .task(id: model.finishedBooks.map(\.id.uuidString) + (model.mind.finished ?? []).map(\.title)) {
                    guard AppPaths.sandboxRoot == nil else { return }
                    let notes = await CollectionWriter.sync(model)
                    if !notes.isEmpty { ui.notice = notes.joined(separator: ". ") + "." }
                }
                // The Read shelf goes to the phone through iCloud once iCloud is ready.
                .onChange(of: model.cloud?.root) { _, r in if let r { Task { await ShelfExport.publish(root: r) } } }
                .modifier(ThemeTint())
                .frame(minWidth: 640, minHeight: 480)
                .onReceive(NotificationCenter.default.publisher(for: UserDefaults.didChangeNotification)) { _ in MacAppearance.apply() }
                .onReceive(NotificationCenter.default.publisher(for: NSApplication.willTerminateNotification)) { _ in
                    model.session?.save(now: true)
                    tracker?.closeSession()
                    activity.save()
                }
                .onReceive(NotificationCenter.default.publisher(for: NSApplication.didResignActiveNotification)) { _ in
                    model.sceneChanged(.inactive)
                    activity.save()
                }
        }
        .defaultSize(width: 1100, height: 760)
        .onChange(of: phase) { _, p in model.sceneChanged(p) }
        .commands { CalliopeCommands(model: model, ui: ui, activity: activity) }

        Settings { SettingsView().environment(activity).modifier(ThemeTint()) }


        .defaultSize(width: 640, height: 720)
    }
}

struct CalliopeCommands: Commands {
    let model: AppModel
    let ui: ReaderUI
    let activity: ActivityStore
    @Environment(\.openWindow) private var openWindow

    private var session: ReaderSession? { model.session }

    var body: some Commands {
        CommandGroup(replacing: .newItem) {
            Button("Add Book…") { NotificationCenter.default.post(name: .calliopeImport, object: nil) }
                .keyboardShortcut("o")
            Button("Import Books from a Folder…") { NotificationCenter.default.post(name: .calliopeImportFolders, object: nil) }
                .keyboardShortcut("o", modifiers: [.command, .shift])
        }
        CommandMenu("Go") {
            // The four sections of the strip, in order: ⌘1 Read, ⌘2 Library, ⌘3 Activity, ⌘4 Taste.
            ForEach(AppSection.allCases, id: \.self) { s in
                Button(s.title) { ui.go(s) }
                    .keyboardShortcut(KeyEquivalent(s.digit), modifiers: .command)
            }
            Divider()
            Button("Previous Section") { ui.move(-1) }
                .keyboardShortcut("[", modifiers: .command)
                .disabled(ui.section.moved(-1) == nil)
            Button("Next Section") { ui.move(1) }
                .keyboardShortcut("]", modifiers: .command)
                .disabled(ui.section.moved(1) == nil)
            Divider()
            Button("Back to Where I Was on This Mac") { if let id = session?.book.id { model.backToBeforeSync(id) } }
                .disabled(session.map { model.placeBeforeSync[$0.book.id] == nil } ?? true)
        }
        CommandGroup(before: .sidebar) {
            Button("Get Places from iPhone") {
                ui.notice = "Reading places from your iPhone…"
                let dir = PlaceSyncer.folder(model.store.paths)
                Task { @MainActor in
                    let msg = await Task.detached { await PlaceSyncer.fetchFromPhones(into: dir) }.value
                    let changes = PlaceSyncer.apply(model: model, ui: ui)
                    activity.seed(fromOtherDevices: dir, books: model.store.books)
                    ui.notice = ([msg] + changes).joined(separator: "\n")
                }
            }
            Divider()
        }
        CommandGroup(after: .textEditing) {
            Button("Find in Book…") { ui.searching = true }
                .keyboardShortcut("f")
                .disabled(session?.hasText != true)
        }
        CommandMenu("Reading") {
            Button(ui.hideListenText ? "Show Text While Listening" : "Hide Text While Listening") { ui.toggleListenText() }
                .disabled(session == nil || session?.state.mode == .read)
            Button(ui.hideListenCover ? "Show Cover While Listening" : "Hide Cover While Listening") { ui.toggleListenCover() }
                .disabled(session == nil || session?.state.mode == .read)
            Divider()
            Button("Bigger Text") { ui.changeTextSize(by: 0.1) }.keyboardShortcut("=")
            Button("Smaller Text") { ui.changeTextSize(by: -0.1) }.keyboardShortcut("-")
            Button("Actual Size") { ui.textScale = 1 }.keyboardShortcut("0")
            Divider()
            Button(session.map { model.isFinished($0.book.id) } == true ? "Mark as not complete" : "Mark as complete") {
                if let b = session?.book { FinishButton.toggle(b, model: model, undo: NSApp.keyWindow?.undoManager) }
            }
            .disabled(session == nil)
            Divider()
            Toggle("Session Ring", isOn: Binding(get: { UserDefaults.standard.object(forKey: "sessionRing") as? Bool ?? true },
                                                 set: { UserDefaults.standard.set($0, forKey: "sessionRing") }))
            Button("Export Activity (CSV)…") { ActivityExporter.run(activity) }
            Button("Text Check…") { TextCheckReport.show(model) }
            Button("Recent Opens…") {
                let a = NSAlert()
                a.messageText = "Recent opens"
                let lines = RestoreLog.entries().reversed().map(RestoreLog.line)
                a.informativeText = lines.isEmpty ? "No books opened yet." : lines.joined(separator: "\n")
                a.runModal()
            }
            Divider()
            ForEach(Array([ReaderMode.read, .listen].enumerated()), id: \.offset) { i, m in
                // ⌥⌘1 / ⌥⌘2: plain ⌘1–⌘4 move between sections.
                Button(m.title) { session?.send(.selectMode(m)) }
                    .keyboardShortcut(KeyEquivalent(Character("\(i + 1)")), modifiers: [.command, .option])
                    .disabled(session == nil)
            }
        }
        CommandMenu("Playback") {
            Button(session?.state.wantsPlay == true ? "Pause" : "Play") { session?.send(.togglePlay) }
                .keyboardShortcut("p", modifiers: [.command, .option])
                .disabled(session?.book.hasAudio != true)
            Button("Back 15 Seconds") { session?.skip(-15) }.keyboardShortcut(.leftArrow, modifiers: .command)
                .disabled(session?.book.hasAudio != true)
            Button("Forward 15 Seconds") { session?.skip(15) }.keyboardShortcut(.rightArrow, modifiers: .command)
                .disabled(session?.book.hasAudio != true)
            Button("Back to Narrator") { session?.send(.returnToNarration) }
                .keyboardShortcut("b", modifiers: [.command, .shift])
                .disabled(session?.state.mode != .both)
            Divider()
            Button("Faster") { if let s = session { s.setSpeed(Self.nextRate(after: s.speed, up: true)) } }
                .keyboardShortcut("]", modifiers: [.command, .option])
            Button("Slower") { if let s = session { s.setSpeed(Self.nextRate(after: s.speed, up: false)) } }
                .keyboardShortcut("[", modifiers: [.command, .option])
        }
    }

    static func nextRate(after r: Double, up: Bool) -> Double {
        let rates = availablePlaybackRates
        let i = rates.firstIndex { abs($0 - r) < 0.001 } ?? rates.firstIndex(of: 1) ?? 0
        return rates[min(rates.count - 1, max(0, i + (up ? 1 : -1)))]
    }
}

extension Notification.Name {
    static let calliopeImport = Notification.Name("calliopeImport")
    /// object: [URL] to import those folders, or nil to ask for one.
    static let calliopeImportFolders = Notification.Name("calliopeImportFolders")
}

/// Folders dropped on the Dock icon (or `open -a Calliope <folder>`) are imported like a dropped folder.
final class MacAppDelegate: NSObject, NSApplicationDelegate {
    func application(_ application: NSApplication, open urls: [URL]) {
        let folders = urls.filter { (try? $0.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true }
        guard !folders.isEmpty else { return }
        // The window may still be opening on a cold launch; give it a moment to start listening.
        DispatchQueue.main.asyncAfter(deadline: .now() + 1) {
            NotificationCenter.default.post(name: .calliopeImportFolders, object: folders)
        }
    }
}

/// Reading › Text Check…: how cleanly each book's text came out of its PDF, with examples of anything odd.
@MainActor enum TextCheckReport {
    static func show(_ model: AppModel) {
        let a = NSAlert()
        a.messageText = "Text Check"
        let checks = model.store.books.compactMap { b in model.textChecks[b.id.uuidString].map { (b.title, $0.quality) } }
        if checks.isEmpty {
            a.informativeText = "Checking your books now. Try again in a minute."
            model.checkText()
        } else {
            a.informativeText = checks.map { title, q in
                var s = "\(title): \(q.paragraphs) paragraphs, \(q.chapters) chapters. \(q.summary)"
                for i in q.issues { for e in i.examples.prefix(2) { s += "\n   \(i.kind.rawValue): \(e.replacingOccurrences(of: "\n", with: " "))" } }
                return s
            }.joined(separator: "\n\n")
        }
        a.addButton(withTitle: "OK")
        a.addButton(withTitle: "Check Again")
        if a.runModal() == .alertSecondButtonReturn { model.checkText(force: true) }
    }
}
