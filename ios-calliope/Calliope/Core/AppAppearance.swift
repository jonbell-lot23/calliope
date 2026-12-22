import SwiftUI

/// Light, Dark, or follow the system (the default). Kept on this device.
enum AppAppearance: String, CaseIterable, Identifiable, Sendable {
    case system, light, dark
    static let key = "appearance"

    var id: String { rawValue }
    var title: String {
        switch self {
        case .system: "System"
        case .light: "Light"
        case .dark: "Dark"
        }
    }

    /// nil follows the system.
    var colorScheme: ColorScheme? {
        switch self {
        case .system: nil
        case .light: .light
        case .dark: .dark
        }
    }

    /// The stored choice; anything unknown or missing is System.
    static func current(_ d: UserDefaults = .standard) -> AppAppearance {
        d.string(forKey: key).flatMap(AppAppearance.init(rawValue:)) ?? .system
    }
}
