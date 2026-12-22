import SwiftUI

/// The cover for a book that has no picture: a book-shaped panel in a muted colour chosen from the title
/// (the same book always gets the same one), the title large in serif, balanced across lines, the author
/// small beneath, and a thin inner rule so it reads as a book.
struct TypeCover: View {
    let title: String
    let author: String

    /// Muted cloth colours that sit with the paper and the accent.
    static let palette: [Color] = [
        Color(red: 0.36, green: 0.27, blue: 0.22), Color(red: 0.24, green: 0.31, blue: 0.30),
        Color(red: 0.42, green: 0.24, blue: 0.20), Color(red: 0.23, green: 0.27, blue: 0.36),
        Color(red: 0.34, green: 0.33, blue: 0.24), Color(red: 0.31, green: 0.22, blue: 0.30),
    ]

    /// A stable index for a title: the same title, the same colour, on every device and launch.
    static func colorIndex(_ title: String) -> Int {
        var h: UInt64 = 1469598103934665603
        for b in title.lowercased().utf8 { h = (h ^ UInt64(b)) &* 1099511628211 }
        return Int(h % UInt64(palette.count))
    }

    /// The title broken into lines of similar length (at most four).
    static func lines(_ title: String) -> [String] {
        let words = title.split(separator: " ").map(String.init)
        guard words.count > 1 else { return [title] }
        let n = min(4, max(1, Int((Double(title.count) / 12).rounded(.up))))
        let target = Double(title.count) / Double(n)
        var out: [String] = [], cur = ""
        for w in words {
            let next = cur.isEmpty ? w : cur + " " + w
            if !cur.isEmpty, Double(next.count) > target * 1.15, out.count < n - 1 { out.append(cur); cur = w } else { cur = next }
        }
        if !cur.isEmpty { out.append(cur) }
        return out
    }

    var body: some View {
        GeometryReader { g in
            let w = g.size.width
            ZStack {
                Self.palette[Self.colorIndex(title)]
                LinearGradient(colors: [.white.opacity(0.06), .clear, .black.opacity(0.12)], startPoint: .topLeading, endPoint: .bottomTrailing)
                RoundedRectangle(cornerRadius: 2).strokeBorder(Color.white.opacity(0.22), lineWidth: max(0.5, w * 0.006))
                    .padding(w * 0.06)
                VStack(spacing: w * 0.06) {
                    VStack(spacing: w * 0.01) {
                        ForEach(Array(Self.lines(title).enumerated()), id: \.offset) { _, line in
                            Text(line).font(.system(size: max(8, w * 0.13), weight: .semibold, design: .serif))
                        }
                    }
                    .multilineTextAlignment(.center)
                    .minimumScaleFactor(0.5)
                    if !author.isEmpty {
                        Rectangle().fill(Color.white.opacity(0.35)).frame(width: w * 0.18, height: max(0.5, w * 0.005))
                        Text(author.uppercased()).font(.system(size: max(6, w * 0.055), weight: .medium)).tracking(w * 0.006)
                            .lineLimit(2).multilineTextAlignment(.center).minimumScaleFactor(0.6)
                    }
                }
                .foregroundStyle(.white.opacity(0.92))
                .padding(w * 0.12)
            }
        }
        .aspectRatio(2 / 3, contentMode: .fit)
        .accessibilityLabel("\(title), \(author)")
    }
}
