import SwiftUI

/// Talk about your taste, full window on the 16-column grid: the conversation at Read's measure. The strip's
/// fourth section; ⇧⌘N starts again. Grounded in the book collection's folder, Calliope's library, the reading
/// plan and your activity.
struct MacTaste: View {
    @Environment(ReaderUI.self) private var ui
    @Environment(AppModel.self) private var model
    @Environment(ActivityStore.self) private var activity
    @State private var chat = TasteChat()

    var body: some View {
        GeometryReader { g in
            let grid = MacGrid(size: g.size)
            VStack(alignment: .leading, spacing: 0) {
                HStack(alignment: .firstTextBaseline) {
                    Text("Your taste").font(.system(size: 30, weight: .semibold, design: .serif))
                    Spacer()
                    HStack(spacing: 14) {
                        TasteMemoryButton(chat: chat)
                        Button { chat.reset() } label: { Label("New chat", systemImage: "square.and.pencil") }
                            .keyboardShortcut("n", modifiers: [.command, .shift])
                            .help("New chat (⇧⌘N)")
                            .disabled(chat.messages.isEmpty)
                    }
                    .labelStyle(.iconOnly).buttonStyle(.borderless).font(.title3)
                }
                .frame(width: grid.measure)
                .offset(x: grid.textX - grid.margin)
                TasteChatView(chat: chat, measure: grid.measure, gutter: grid.gutter)
            }
            .padding(.horizontal, grid.margin)
            .padding(.top, grid.margin + 28)
            .padding(.bottom, grid.margin * 0.6)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .environment(\.macGrid, grid)
        }
        .background(Theme.paper)
        // Always alive in the strip, so a question from the Library's ask box arrives here as it's asked.
        .onChange(of: model.tasteQuestion) { _, q in
            guard let q, chat.loaded else { return }
            model.tasteQuestion = nil
            chat.ask(q)
        }
        .task {
            guard !chat.loaded else { return }
            let collection = await Task.detached { CollectionBook.load(folder: ReadCollection.folder) }.value
            var profile = TasteChat.profile(model: model, activity: activity, collection: collection)
            profile.wider = await Task.detached { MyTaste.load(folder: MyTasteFolder.url) }.value
            chat.load(profile,
                      memoryURL: TasteMemory.url(cloudRoot: model.cloud?.root, localRoot: model.store.paths.root),
                      historyURL: TasteHistory.url(cloudRoot: model.cloud?.root, localRoot: model.store.paths.root))
            if let q = model.tasteQuestion { model.tasteQuestion = nil; chat.ask(q) }
        }
    }
}

/// MyTaste's folder on this Mac: ~/cmd/mytaste, or `defaults write com.lot23.calliope.mac mytasteFolder <path>`.
enum MyTasteFolder {
    static var url: URL {
        if let p = UserDefaults.standard.string(forKey: "mytasteFolder") { return URL(fileURLWithPath: (p as NSString).expandingTildeInPath) }
        return FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("cmd/mytaste")
    }
}
