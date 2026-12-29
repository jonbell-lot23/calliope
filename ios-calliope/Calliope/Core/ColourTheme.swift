import Foundation

/// The colours Calliope is drawn in: the paper, the cards on it, and the single accent. Chosen in Settings,
/// kept on this device, and separate from Light and Dark (every theme has both).
enum ColourTheme: String, CaseIterable, Identifiable, Sendable {
    case brown, pink, blue
    static let key = "colourTheme"

    var id: String { rawValue }
    var title: String {
        switch self {
        case .brown: "Brown"
        case .pink: "Pink"
        case .blue: "Bright blue"
        }
    }

    struct RGB: Equatable, Sendable {
        var r, g, b: Double
        init(_ r: Double, _ g: Double, _ b: Double) { self.r = r; self.g = g; self.b = b }
    }
    struct Pair: Equatable, Sendable { var light, dark: RGB }

    struct Colours: Sendable {
        var paper, card, accent: Pair
        /// Listening, where it is drawn beside reading (which takes the accent).
        var listen: Pair
        /// The wash behind what the narrator is reading, and behind a preview; solid here, thinned where used.
        var narrator, preview: Pair
    }

    var colours: Colours {
        switch self {
        case .brown:
            Colours(paper: Pair(light: RGB(0.965, 0.945, 0.905), dark: RGB(0.11, 0.10, 0.09)),
                    card: Pair(light: RGB(0.988, 0.976, 0.95), dark: RGB(0.16, 0.15, 0.135)),
                    accent: Pair(light: RGB(0.62, 0.29, 0.18), dark: RGB(0.87, 0.56, 0.42)),
                    listen: Pair(light: RGB(0.20, 0.42, 0.64), dark: RGB(0.47, 0.69, 0.92)),
                    narrator: Pair(light: RGB(0.98, 0.78, 0.36), dark: RGB(0.95, 0.70, 0.35)),
                    preview: Pair(light: RGB(0.45, 0.65, 0.95), dark: RGB(0.45, 0.65, 0.95)))
        case .pink:
            Colours(paper: Pair(light: RGB(0.995, 0.925, 0.95), dark: RGB(0.125, 0.08, 0.10)),
                    card: Pair(light: RGB(1.0, 0.97, 0.98), dark: RGB(0.185, 0.125, 0.15)),
                    accent: Pair(light: RGB(0.82, 0.11, 0.43), dark: RGB(0.98, 0.42, 0.65)),
                    listen: Pair(light: RGB(0.37, 0.29, 0.80), dark: RGB(0.63, 0.60, 1.0)),
                    narrator: Pair(light: RGB(0.98, 0.45, 0.66), dark: RGB(0.98, 0.45, 0.66)),
                    preview: Pair(light: RGB(0.45, 0.65, 0.95), dark: RGB(0.45, 0.65, 0.95)))
        case .blue:
            Colours(paper: Pair(light: RGB(0.915, 0.953, 1.0), dark: RGB(0.065, 0.085, 0.13)),
                    card: Pair(light: RGB(0.97, 0.985, 1.0), dark: RGB(0.105, 0.135, 0.195)),
                    accent: Pair(light: RGB(0.0, 0.36, 0.92), dark: RGB(0.33, 0.62, 1.0)),
                    listen: Pair(light: RGB(0.84, 0.36, 0.04), dark: RGB(1.0, 0.62, 0.30)),
                    narrator: Pair(light: RGB(0.25, 0.65, 1.0), dark: RGB(0.30, 0.65, 1.0)),
                    // The narrator is blue here, so a preview takes the amber.
                    preview: Pair(light: RGB(0.98, 0.72, 0.30), dark: RGB(0.95, 0.70, 0.35)))
        }
    }

    /// The stored choice; anything unknown or missing is brown.
    static func current(_ d: UserDefaults = .standard) -> ColourTheme {
        d.string(forKey: key).flatMap(ColourTheme.init(rawValue:)) ?? .brown
    }

    // MARK: widgets

    /// The widgets can't see the app's settings, so the choice is also left beside the sittings they read.
    private static var sharedURL: URL? {
        SittingFile.url?.deletingLastPathComponent().appendingPathComponent("theme.txt")
    }
    static func loadShared() -> ColourTheme {
        guard let u = sharedURL, let s = try? String(contentsOf: u, encoding: .utf8) else { return .brown }
        return ColourTheme(rawValue: s) ?? .brown
    }
    /// Returns whether the shared choice changed.
    func share() -> Bool {
        guard let u = Self.sharedURL, Self.loadShared() != self else { return false }
        do { try rawValue.write(to: u, atomically: true, encoding: .utf8); return true }
        catch { print("[theme] share failed: \(error)"); return false }
    }
}
