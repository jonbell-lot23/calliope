import SwiftUI
import UIKit

enum Theme {
    static let paper = Color(uiColor: UIColor { t in
        t.userInterfaceStyle == .dark ? UIColor(red: 0.11, green: 0.10, blue: 0.09, alpha: 1)
                                      : UIColor(red: 0.965, green: 0.945, blue: 0.905, alpha: 1)
    })
    static let card = Color(uiColor: UIColor { t in
        t.userInterfaceStyle == .dark ? UIColor(red: 0.16, green: 0.15, blue: 0.135, alpha: 1)
                                      : UIColor(red: 0.988, green: 0.976, blue: 0.95, alpha: 1)
    })
    static let accent = Color(uiColor: UIColor { t in
        t.userInterfaceStyle == .dark ? UIColor(red: 0.87, green: 0.56, blue: 0.42, alpha: 1)
                                      : UIColor(red: 0.62, green: 0.29, blue: 0.18, alpha: 1)
    })
    static let narratorHighlight = UIColor { t in
        t.userInterfaceStyle == .dark ? UIColor(red: 0.95, green: 0.70, blue: 0.35, alpha: 0.45)
                                      : UIColor(red: 1.0, green: 0.80, blue: 0.35, alpha: 0.55)
    }
    static let previewHighlight = UIColor { t in
        t.userInterfaceStyle == .dark ? UIColor(red: 0.45, green: 0.65, blue: 0.95, alpha: 0.45)
                                      : UIColor(red: 0.45, green: 0.65, blue: 0.95, alpha: 0.40)
    }
    static let narratorParagraph = UIColor { t in
        t.userInterfaceStyle == .dark ? UIColor(red: 0.95, green: 0.70, blue: 0.35, alpha: 0.16)
                                      : UIColor(red: 0.98, green: 0.78, blue: 0.36, alpha: 0.26)
    }
    static let previewParagraph = UIColor { t in
        t.userInterfaceStyle == .dark ? UIColor(red: 0.45, green: 0.65, blue: 0.95, alpha: 0.18)
                                      : UIColor(red: 0.45, green: 0.65, blue: 0.95, alpha: 0.18)
    }
    static let paperUI = UIColor(Theme.paper)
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
