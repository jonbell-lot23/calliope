import AppKit
import SwiftUI

/// The iPhone app's paper and ink, as dynamic AppKit colours.
enum Theme {
    private static func dynamic(light: NSColor, dark: NSColor) -> NSColor {
        NSColor(name: nil) { a in a.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua ? dark : light }
    }
    static let paperNS = dynamic(light: NSColor(red: 0.965, green: 0.945, blue: 0.905, alpha: 1),
                                 dark: NSColor(red: 0.11, green: 0.10, blue: 0.09, alpha: 1))
    static let cardNS = dynamic(light: NSColor(red: 0.988, green: 0.976, blue: 0.95, alpha: 1),
                                dark: NSColor(red: 0.16, green: 0.15, blue: 0.135, alpha: 1))
    static let accentNS = dynamic(light: NSColor(red: 0.62, green: 0.29, blue: 0.18, alpha: 1),
                                  dark: NSColor(red: 0.87, green: 0.56, blue: 0.42, alpha: 1))
    static let paper = Color(nsColor: paperNS)
    static let card = Color(nsColor: cardNS)
    static let accent = Color(nsColor: accentNS)

    static let narratorParagraph = dynamic(light: NSColor(red: 0.98, green: 0.78, blue: 0.36, alpha: 0.26),
                                           dark: NSColor(red: 0.95, green: 0.70, blue: 0.35, alpha: 0.16))
    static let previewParagraph = dynamic(light: NSColor(red: 0.45, green: 0.65, blue: 0.95, alpha: 0.18),
                                          dark: NSColor(red: 0.45, green: 0.65, blue: 0.95, alpha: 0.18))
    static let ink = NSColor.labelColor
    /// Listen mode: text already spoken, text still to come, and the word being spoken.
    static let inkSpoken = NSColor.labelColor.withAlphaComponent(0.5)
    static let inkUpcoming = NSColor.labelColor.withAlphaComponent(0.32)
    static let spokenWord = dynamic(light: NSColor(red: 0.98, green: 0.78, blue: 0.36, alpha: 0.45),
                                    dark: NSColor(red: 0.98, green: 0.78, blue: 0.36, alpha: 0.3))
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
