import XCTest
@testable import Calliope

final class ColourThemeTests: XCTestCase {
    func testMissingOrUnknownChoiceIsBrown() {
        let d = UserDefaults(suiteName: "theme-tests")!
        defer { d.removePersistentDomain(forName: "theme-tests") }
        XCTAssertEqual(ColourTheme.current(d), .brown)
        d.set("plaid", forKey: ColourTheme.key)
        XCTAssertEqual(ColourTheme.current(d), .brown)
        d.set("pink", forKey: ColourTheme.key)
        XCTAssertEqual(ColourTheme.current(d), .pink)
    }

    /// Accent text (chapter names, buttons) has to be readable on the paper and on cards, light and dark.
    func testAccentIsReadableInEveryTheme() {
        for t in ColourTheme.allCases {
            let c = t.colours
            for (accent, ground) in [(c.accent.light, c.paper.light), (c.accent.light, c.card.light),
                                     (c.accent.dark, c.paper.dark), (c.accent.dark, c.card.dark)] {
                XCTAssertGreaterThanOrEqual(contrast(accent, ground), 4.5, "\(t)")
            }
        }
    }

    /// Listening blocks stand out from the paper, and their white minutes can be read in light mode.
    func testListeningColourStandsOut() {
        for t in ColourTheme.allCases {
            let c = t.colours
            XCTAssertNotEqual(c.listen, c.accent)
            XCTAssertGreaterThanOrEqual(contrast(c.listen.light, c.paper.light), 3, "\(t)")
            XCTAssertGreaterThanOrEqual(contrast(c.listen.dark, c.paper.dark), 3, "\(t)")
            XCTAssertGreaterThanOrEqual(contrast(c.listen.light, .init(1, 1, 1)), 3.5, "\(t)")
        }
    }

    private func contrast(_ a: ColourTheme.RGB, _ b: ColourTheme.RGB) -> Double {
        func lum(_ c: ColourTheme.RGB) -> Double {
            func f(_ v: Double) -> Double { v <= 0.03928 ? v / 12.92 : pow((v + 0.055) / 1.055, 2.4) }
            return 0.2126 * f(c.r) + 0.7152 * f(c.g) + 0.0722 * f(c.b)
        }
        let x = lum(a), y = lum(b)
        return (max(x, y) + 0.05) / (min(x, y) + 0.05)
    }
}
