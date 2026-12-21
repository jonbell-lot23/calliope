import SwiftUI

/// The one layout grid every Mac view uses: 16 columns (8 in a narrow window), one margin on every side,
/// gutters and column width derived from the window width. Every edge lands on a column line.
struct MacGrid: Equatable {
    let size: CGSize

    var columns: Int { size.width < 820 ? 8 : 16 }
    var margin: CGFloat { (max(28, min(72, size.width * 0.045))).rounded() }
    var gutter: CGFloat { columns == 16 ? 20 : 14 }
    var column: CGFloat { (size.width - 2 * margin - CGFloat(columns - 1) * gutter) / CGFloat(columns) }
    var contentHeight: CGFloat { size.height - 2 * margin }

    /// Left edge of column n (1-based).
    func x(_ n: Int) -> CGFloat { margin + CGFloat(n - 1) * (column + gutter) }
    /// Width of columns a…b inclusive.
    func width(_ a: Int, _ b: Int) -> CGFloat { CGFloat(b - a + 1) * column + CGFloat(b - a) * gutter }
    /// Columns scaled to a 16-column design: col(4) is column 4 of 16, or its equivalent in 8.
    func col(_ n16: Int) -> Int { columns == 16 ? n16 : max(1, Int((Double(n16) / 2).rounded(.up))) }

    // MARK: the reading measure

    /// Read's text spans columns 4–13 (2–7 of 8): the same measure everywhere the page appears.
    var textFirst: Int { columns == 16 ? 4 : 2 }
    var textLast: Int { columns == 16 ? 13 : 7 }
    var textX: CGFloat { x(textFirst) }
    var measure: CGFloat { width(textFirst, textLast) }

    /// A centred span of `n` columns within columns a…b (n and the range's width share parity).
    func centred(_ n: Int, in a: Int, _ b: Int) -> (Int, Int) {
        let pad = ((b - a + 1) - n) / 2
        return (a + pad, a + pad + n - 1)
    }
}

/// Columns drawn over a view for checking alignment in debug builds only:
/// `defaults write com.lot23.calliope.mac debugGrid -bool YES`.
struct GridDebugOverlay: View {
    let grid: MacGrid
    var body: some View {
        #if DEBUG
        if UserDefaults.standard.bool(forKey: "debugGrid") {
            ZStack(alignment: .topLeading) {
                ForEach(1...grid.columns, id: \.self) { n in
                    Rectangle().fill(Color.red.opacity(0.07))
                        .frame(width: grid.column, height: grid.contentHeight)
                        .offset(x: grid.x(n), y: grid.margin)
                }
            }
            .frame(width: grid.size.width, height: grid.size.height, alignment: .topLeading)
            .allowsHitTesting(false)
        }
        #endif
    }
}

private struct MacGridKey: EnvironmentKey { static let defaultValue = MacGrid(size: CGSize(width: 1060, height: 780)) }
extension EnvironmentValues {
    /// The grid of the window or sheet a view is laid out in.
    var macGrid: MacGrid {
        get { self[MacGridKey.self] }
        set { self[MacGridKey.self] = newValue }
    }
}
