import AppKit
import SwiftUI

/// The chosen colour theme's colours, as dynamic AppKit colours. Reading one in a view's body ties that view
/// to the choice.
enum Theme {
    private struct Resolved {
        let paperNS, accentNS, narratorParagraph, previewParagraph, spokenWord: NSColor
        let paper, card, accent, listen: Color
        init(_ c: ColourTheme.Colours) {
            func ns(_ p: ColourTheme.Pair, _ light: Double = 1, _ dark: Double = 1) -> NSColor {
                NSColor(name: nil) { a in
                    let d = a.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua, c = d ? p.dark : p.light
                    return NSColor(red: c.r, green: c.g, blue: c.b, alpha: d ? dark : light)
                }
            }
            paperNS = ns(c.paper)
            accentNS = ns(c.accent)
            paper = Color(nsColor: paperNS)
            card = Color(nsColor: ns(c.card))
            accent = Color(nsColor: accentNS)
            listen = Color(nsColor: ns(c.listen))
            narratorParagraph = ns(c.narrator, 0.26, 0.16)
            previewParagraph = ns(c.preview, 0.18, 0.18)
            spokenWord = ns(c.narrator, 0.45, 0.3)
        }
    }
    private static let all = Dictionary(uniqueKeysWithValues: ColourTheme.allCases.map { ($0, Resolved($0.colours)) })
    private static var now: Resolved { all[ThemeChoice.shared.theme]! }

    static var paper: Color { now.paper }
    static var card: Color { now.card }
    static var accent: Color { now.accent }
    static var listen: Color { now.listen }
    static var paperNS: NSColor { now.paperNS }
    static var accentNS: NSColor { now.accentNS }
    static var narratorParagraph: NSColor { now.narratorParagraph }
    static var previewParagraph: NSColor { now.previewParagraph }
    /// Listen mode: the word being spoken, text already spoken, and text still to come.
    static var spokenWord: NSColor { now.spokenWord }
    static let ink = NSColor.labelColor
    static let inkSpoken = NSColor.labelColor.withAlphaComponent(0.5)
    static let inkUpcoming = NSColor.labelColor.withAlphaComponent(0.32)
}

/// A simple typographic cover when there's no PDF to draw one from.
/// Bumped when the cover cache has been filled, so a cover drawn before its picture existed redraws.
@MainActor @Observable
final class CoverCache {
    static let shared = CoverCache()
    var generation = 0
}

struct CoverView: View {
    let book: Book
    var image: NSImage?

    var body: some View {
        // A picture passed in, or else the cached one (made at launch), or else the typographic cover.
        let _ = CoverCache.shared.generation
        let image = image ?? CoverStore.cachedCover(for: book.id)
        Group {
            if let image {
                // Never cropped: the whole cover at its own shape, sitting on the bottom of its slot so a row
                // of covers shares one baseline. No bars, no visible slot.
                Color.clear.overlay(alignment: .bottom) {
                    Image(nsImage: image).resizable().aspectRatio(contentMode: .fit)
                        .clipShape(RoundedRectangle(cornerRadius: 3, style: .continuous))
                }
            } else {
                // No picture: a typographic cover, never an empty slot.
                TypeCover(title: book.title, author: book.author)
            }
        }
        .clipShape(RoundedRectangle(cornerRadius: 3, style: .continuous))
        .shadow(color: .black.opacity(0.12), radius: 2, y: 1)
        .accessibilityHidden(true)
    }
}

func formatTime(_ t: Double) -> String {
    guard t.isFinite, t >= 0 else { return "0:00" }
    let s = Int(t.rounded(.down))
    return s >= 3600 ? String(format: "%d:%02d:%02d", s / 3600, s / 60 % 60, s % 60) : String(format: "%d:%02d", s / 60, s % 60)
}
