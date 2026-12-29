import SwiftUI

/// The chosen theme's paper, ink and single accent, for widgets on either platform.
enum Palette {
    #if os(iOS)
    private static func dynamic(_ p: ColourTheme.Pair) -> Color {
        Color(uiColor: UIColor { t in
            let c = t.userInterfaceStyle == .dark ? p.dark : p.light
            return UIColor(red: c.r, green: c.g, blue: c.b, alpha: 1)
        })
    }
    #else
    private static func dynamic(_ p: ColourTheme.Pair) -> Color {
        Color(nsColor: NSColor(name: nil) { a in
            let c = a.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua ? p.dark : p.light
            return NSColor(red: c.r, green: c.g, blue: c.b, alpha: 1)
        })
    }
    #endif

    /// The theme chosen in the app, read afresh each time the widgets redraw.
    static var paper: Color { dynamic(ColourTheme.loadShared().colours.paper) }
    static var accent: Color { dynamic(ColourTheme.loadShared().colours.accent) }
    static var listen: Color { dynamic(ColourTheme.loadShared().colours.listen) }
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
