import SwiftUI

/// Calliope's paper, ink and single accent, for widgets on either platform.
enum Palette {
    #if os(iOS)
    private static func dynamic(_ light: (Double, Double, Double), _ dark: (Double, Double, Double)) -> Color {
        Color(uiColor: UIColor { t in
            let c = t.userInterfaceStyle == .dark ? dark : light
            return UIColor(red: c.0, green: c.1, blue: c.2, alpha: 1)
        })
    }
    #else
    private static func dynamic(_ light: (Double, Double, Double), _ dark: (Double, Double, Double)) -> Color {
        Color(nsColor: NSColor(name: nil) { a in
            let c = a.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua ? dark : light
            return NSColor(red: c.0, green: c.1, blue: c.2, alpha: 1)
        })
    }
    #endif

    static let paper = dynamic((0.965, 0.945, 0.905), (0.11, 0.10, 0.09))
    static let accent = dynamic((0.62, 0.29, 0.18), (0.87, 0.56, 0.42))
    static let rule = Color.primary.opacity(0.12)
    static let faint = Color.primary.opacity(0.18)
}

extension Font {
    static func serif(_ size: CGFloat, _ weight: Font.Weight = .regular) -> Font {
        .system(size: size, weight: weight, design: .serif)
    }
    /// Small caps-ish labels: the quiet text around the numbers.
    static let label = Font.system(size: 10, weight: .medium).smallCaps()
}

extension View {
    /// Paper behind every sitting widget, and the accent for anything tinted.
    func sittingBackground() -> some View {
        containerBackground(for: .widget) { Palette.paper }
    }
}

/// "+1.2m vs last week", or nothing when there's no last week to compare with.
func deltaText(_ now: Double?, _ before: Double?) -> String? {
    guard let now, let before else { return nil }
    let d = now - before
    if abs(d) < 0.05 { return "same as last week" }
    return (d > 0 ? "+" : "−") + SittingFormat.short(abs(d)) + " vs last week"
}
