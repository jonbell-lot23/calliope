import SwiftUI
import UIKit

/// The chosen colour theme's colours. Reading one in a view's body ties that view to the choice.
enum Theme {
    private struct Resolved {
        let paper, card, accent, listen: Color
        let paperUI, narratorHighlight, previewHighlight, narratorParagraph, previewParagraph: UIColor
        init(_ c: ColourTheme.Colours) {
            func ui(_ p: ColourTheme.Pair, _ light: Double = 1, _ dark: Double = 1) -> UIColor {
                UIColor { t in
                    let d = t.userInterfaceStyle == .dark, c = d ? p.dark : p.light
                    return UIColor(red: c.r, green: c.g, blue: c.b, alpha: d ? dark : light)
                }
            }
            paperUI = ui(c.paper)
            paper = Color(uiColor: paperUI)
            card = Color(uiColor: ui(c.card))
            accent = Color(uiColor: ui(c.accent))
            narratorHighlight = ui(c.narrator, 0.55, 0.45)
            previewHighlight = ui(c.preview, 0.40, 0.45)
            listen = Color(uiColor: ui(c.listen))
            narratorParagraph = ui(c.narrator, 0.26, 0.16)
            previewParagraph = ui(c.preview, 0.18, 0.18)
        }
    }
    private static let all = Dictionary(uniqueKeysWithValues: ColourTheme.allCases.map { ($0, Resolved($0.colours)) })
    private static var now: Resolved { all[ThemeChoice.shared.theme]! }

    static var paper: Color { now.paper }
    static var card: Color { now.card }
    static var accent: Color { now.accent }
    static var listen: Color { now.listen }
    static var paperUI: UIColor { now.paperUI }
    static var narratorHighlight: UIColor { now.narratorHighlight }
    static var previewHighlight: UIColor { now.previewHighlight }
    static var narratorParagraph: UIColor { now.narratorParagraph }
    static var previewParagraph: UIColor { now.previewParagraph }
}

/// A simple typographic cover when there's no PDF to draw one from.
struct CoverView: View {
    let book: Book
    var image: UIImage?

    var body: some View {
        Group {
            if let image {
                // Never cropped: the whole cover at its own shape, sitting on the bottom of its slot so a row
                // of covers shares one baseline. No bars, no visible slot.
                Color.clear.overlay(alignment: .bottom) {
                    Image(uiImage: image).resizable().aspectRatio(contentMode: .fit)
                        .clipShape(RoundedRectangle(cornerRadius: 3, style: .continuous))
                }
            } else {
                // No picture: a typographic cover, never an empty slot.
                TypeCover(title: book.title, author: book.author)
            }
        }
        .clipShape(RoundedRectangle(cornerRadius: 4, style: .continuous))
        .shadow(color: .black.opacity(0.12), radius: 2, y: 1)
        .accessibilityHidden(true)
    }
}
