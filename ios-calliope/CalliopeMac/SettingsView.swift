import AppKit
import SwiftUI

/// Calliope ▸ Settings… (⌘,): the one place for preferences.
struct SettingsView: View {
    @AppStorage(AppAppearance.key) private var appearance = AppAppearance.system.rawValue
    @AppStorage("sessionRing") private var sessionRing = true
    @AppStorage("hideListenText") private var hideListenText = false
    @AppStorage("hideListenCover") private var hideListenCover = false

    var body: some View {
        Form {
            Picker("Appearance", selection: $appearance) {
                ForEach(AppAppearance.allCases) { Text($0.title).tag($0.rawValue) }
            }
            .pickerStyle(.segmented)
            Toggle("Session ring while reading", isOn: $sessionRing)
            Toggle("Show text while listening", isOn: Binding(get: { !hideListenText }, set: { hideListenText = !$0 }))
            Toggle("Show cover while listening", isOn: Binding(get: { !hideListenCover }, set: { hideListenCover = !$0 }))
        }
        .formStyle(.grouped)
        .frame(width: 420)
        .fixedSize()
    }
}

/// Applies the Appearance setting to every window (Settings included): nil follows the system.
@MainActor enum MacAppearance {
    static func apply(_ a: AppAppearance = .current()) {
        switch a {
        case .system: NSApp.appearance = nil
        case .light: NSApp.appearance = NSAppearance(named: .aqua)
        case .dark: NSApp.appearance = NSAppearance(named: .darkAqua)
        }
    }
}
