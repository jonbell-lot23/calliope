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
                .modifier(PhoneAppearance())
                .environment(model)
                .environment(activity)
                .modifier(ThemeTint())
                .onAppear {
                    if tracker == nil { tracker = PhoneActivityTracker(store: activity) }
                    tracker?.start(model: model)
                    if AppPaths.sandboxRoot == nil {
                        model.startSync(activity: activity, deviceName: UIDevice.current.name, platform: "iphone")
                    }
                    model.warmChapterTimes()
                }
        }
        .onChange(of: phase) { _, p in
            model.sceneChanged(p)
            if p == .background { activity.save() }
        }
    }
}

/// Applies the Appearance setting to the whole window, so sheets and full-screen covers follow it too.
struct PhoneAppearance: ViewModifier {
    @AppStorage(AppAppearance.key) private var appearance = AppAppearance.system.rawValue
    func body(content: Content) -> some View {
        content
            .onAppear { apply() }
            .onChange(of: appearance) { _, _ in apply() }
    }
    private func apply() {
        let style: UIUserInterfaceStyle = switch AppAppearance(rawValue: appearance) ?? .system {
        case .system: .unspecified
        case .light: .light
        case .dark: .dark
        }
        for scene in UIApplication.shared.connectedScenes {
            for w in (scene as? UIWindowScene)?.windows ?? [] { w.overrideUserInterfaceStyle = style }
        }
    }
}

/// Settings on the phone, from the Library: appearance, colours and the reading toggles.
struct PhoneSettings: View {
    @AppStorage(AppAppearance.key) private var appearance = AppAppearance.system.rawValue
    @AppStorage("sessionRing") private var sessionRing = true
    @AppStorage(ReadingDay.key) private var dayEnds = ReadingDay.defaultHour
    @Environment(ActivityStore.self) private var activity
    @Environment(\.dismiss) private var dismiss
    var body: some View {
        NavigationStack {
            Form {
                Picker("Appearance", selection: $appearance) {
                    ForEach(AppAppearance.allCases) { Text($0.title).tag($0.rawValue) }
                }
                .pickerStyle(.segmented)
                ThemePicker()
                Section {
                    Picker("Day ends at", selection: $dayEnds) {
                        ForEach(ReadingDay.choices, id: \.self) { Text(ReadingDay.label($0)).tag($0) }
                    }
                    .onChange(of: dayEnds) { _, _ in activity.recountDays() }
                    // A menu keeps the tint it was made with, so a new theme makes a new one.
                    .id(ThemeChoice.shared.theme)
                } footer: { Text("Reading after midnight counts toward the day before, until this time.") }
                Toggle("Session ring while reading", isOn: $sessionRing)
                Section("Recent opens") {
                    let lines = RestoreLog.entries().reversed().map(RestoreLog.line)
                    if lines.isEmpty { Text("No books opened yet.").foregroundStyle(.secondary) }
                    ForEach(Array(lines.enumerated()), id: \.offset) { Text($0.element).font(.caption).monospacedDigit() }
                }
            }
            .navigationTitle("Settings")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
        }
    }
}
