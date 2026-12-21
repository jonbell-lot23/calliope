import SwiftUI

@main
struct CalliopeApp: App {
    @UIApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
    @State private var model = AppModel()
    @State private var activity = ActivityStore(paths: .live)
    @State private var tracker: PhoneActivityTracker?
    @Environment(\.scenePhase) private var phase

    var body: some Scene {
        WindowGroup {
            PhoneRoot()
                .environment(model)
                .environment(activity)
                .tint(Theme.accent)
                .onAppear {
                    if tracker == nil { tracker = PhoneActivityTracker(store: activity) }
                    tracker?.start(model: model)
                    model.startSync(activity: activity, deviceName: UIDevice.current.name, platform: "iphone")
                    model.warmChapterTimes()
                }
        }
        .onChange(of: phase) { _, p in
            model.sceneChanged(p)
            if p == .background { activity.save() }
        }
    }
}
