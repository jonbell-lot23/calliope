import Foundation
import Observation

/// The theme in use. `Theme`'s colours read it, so any view that draws with them redraws when it changes.
@Observable
final class ThemeChoice: @unchecked Sendable {
    static let shared = ThemeChoice()
    private(set) var theme = ColourTheme.current()

    @MainActor func choose(_ t: ColourTheme) {
        guard t != theme else { return }
        theme = t
        UserDefaults.standard.set(t.rawValue, forKey: ColourTheme.key)
        SittingShare.share(t)
    }
}
