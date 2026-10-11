import SwiftUI

@main
struct CalliopeApp: App {
    @UIApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
    @State private var model = AppModel()
    @Environment(\.scenePhase) private var phase

    var body: some Scene {
        WindowGroup {
            LibraryView()
                .environment(model)
                .tint(Theme.accent)
        }
        .onChange(of: phase) { _, p in model.sceneChanged(p) }
    }
}
