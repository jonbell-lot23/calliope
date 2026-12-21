import AppKit
import SwiftUI

@main
struct CalliopeMacApp: App {
    @NSApplicationDelegateAdaptor(MacAppDelegate.self) private var delegate
    @State private var model = AppModel()
    @State private var ui = ReaderUI()
    @Environment(\.scenePhase) private var phase

    var body: some Scene {
        Window("Calliope", id: "main") {
            ContentView()
                .environment(model)
                .environment(ui)
                .tint(Theme.accent)
                .frame(minWidth: 640, minHeight: 480)
                .onReceive(NotificationCenter.default.publisher(for: NSApplication.willTerminateNotification)) { _ in
                    model.session?.save(now: true)
                }
                .onReceive(NotificationCenter.default.publisher(for: NSApplication.didResignActiveNotification)) { _ in
                    model.sceneChanged(.inactive)
                }
        }
        .defaultSize(width: 1100, height: 760)
        .onChange(of: phase) { _, p in model.sceneChanged(p) }
        .commands { CalliopeCommands(model: model, ui: ui) }
    }
}

struct CalliopeCommands: Commands {
    let model: AppModel
    let ui: ReaderUI

    private var session: ReaderSession? { model.session }

    var body: some Commands {
        CommandGroup(replacing: .newItem) {
            Button("Add Book…") { NotificationCenter.default.post(name: .calliopeImport, object: nil) }
                .keyboardShortcut("o")
            Button("Import Books from a Folder…") { NotificationCenter.default.post(name: .calliopeImportFolders, object: nil) }
                .keyboardShortcut("o", modifiers: [.command, .shift])
        }
        CommandGroup(after: .textEditing) {
            Button("Find in Book…") { ui.searching = true }
                .keyboardShortcut("f")
                .disabled(session?.hasText != true)
        }
        CommandMenu("Reading") {
            Button(ui.focusMode ? "Leave Focus Mode" : "Enter Focus Mode") { ui.toggleFocus() }
                .keyboardShortcut("f", modifiers: [.command, .shift])
            Menu("Start Focus Session") {
                ForEach(ReaderUI.sessionLengths, id: \.self) { m in
                    Button("\(m) minutes") { ui.startSession(minutes: m, reader: session) }
                }
            }
            .disabled(session == nil)
            if ui.sessionActive {
                Button("End Focus Session") { ui.finishSession(reader: session, early: true) }
            }
            Divider()
            Toggle("Dim Other Paragraphs in Focus Mode", isOn: Binding(get: { ui.dimOthers }, set: { ui.dimOthers = $0 }))
            Toggle("Typewriter Scrolling in Focus Mode", isOn: Binding(get: { ui.typewriter }, set: { ui.typewriter = $0 }))
            Divider()
            Button("Bigger Text") { ui.changeTextSize(by: 0.1) }.keyboardShortcut("=")
            Button("Smaller Text") { ui.changeTextSize(by: -0.1) }.keyboardShortcut("-")
            Button("Actual Size") { ui.textScale = 1 }.keyboardShortcut("0")
            Divider()
            ForEach(Array(ReaderMode.allCases.enumerated()), id: \.offset) { i, m in
                Button(m.title) { session?.send(.selectMode(m)) }
                    .keyboardShortcut(KeyEquivalent(Character("\(i + 1)")), modifiers: .command)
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
                .keyboardShortcut("]", modifiers: .command)
            Button("Slower") { if let s = session { s.setSpeed(Self.nextRate(after: s.speed, up: false)) } }
                .keyboardShortcut("[", modifiers: .command)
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
