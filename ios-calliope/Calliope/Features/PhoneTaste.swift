import SwiftUI

/// Talk about your taste on the phone: the conversation, starters when it's empty, the question field above the
/// keyboard. Grounded in the Read shelf the Mac shares (ratings and the collection's notes), Calliope's
/// library, the reading plan and your activity.
struct PhoneTaste: View {
    @Environment(AppModel.self) private var model
    @Environment(ActivityStore.self) private var activity
    @Environment(\.dismiss) private var dismiss
    @Environment(SectionStrip.self) private var strip: SectionStrip?
    @State private var chat = TasteChat()

    var body: some View {
        NavigationStack {
            TasteChatView(chat: chat, gutter: 16)
                .padding(.horizontal, 20)
                .background(Theme.paper)
                .navigationTitle("Your taste")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    if strip == nil { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
                    ToolbarItem(placement: .cancellationAction) { TasteMemoryButton(chat: chat) }
                    ToolbarItem(placement: .primaryAction) {
                        Button { chat.reset() } label: { Label("New chat", systemImage: "square.and.pencil") }
                            .disabled(chat.messages.isEmpty)
                    }
                }
        }
        // In the strip it's always alive, so a question from the Library's ask line arrives as it's asked.
        .onChange(of: model.tasteQuestion) { _, q in
            guard let q, chat.loaded else { return }
            model.tasteQuestion = nil
            chat.ask(q)
        }
        .task {
            guard !chat.loaded else { return }
            var collection: [CollectionBook] = []
            if let root = model.cloud?.root {
                // The shelf may still be on its way down from iCloud.
                for _ in 0..<3 {
                    if let s = await Task.detached(operation: { SharedShelf.load(root: root) }).value { collection = s.collection; break }
                    try? await Task.sleep(for: .seconds(2))
                }
            }
            var profile = TasteChat.profile(model: model, activity: activity, collection: collection)
            if let root = model.cloud?.root { profile.wider = await Task.detached { MyTaste.loadShared(cloudRoot: root) }.value }
            chat.load(profile,
                      memoryURL: TasteMemory.url(cloudRoot: model.cloud?.root, localRoot: model.store.paths.root),
                      historyURL: TasteHistory.url(cloudRoot: model.cloud?.root, localRoot: model.store.paths.root))
            if let q = model.tasteQuestion { model.tasteQuestion = nil; chat.ask(q) }
        }
    }
}
