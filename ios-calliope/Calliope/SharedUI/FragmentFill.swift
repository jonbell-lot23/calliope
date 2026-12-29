import SwiftUI

/// A fragment's fill: the reading colour, with the share spent listening in the listening colour, split across
/// the block's longer side so each colour's area is its minutes. Shared with the fragments widget.
struct FragmentFill: View {
    /// 0 all reading, 1 all listening.
    let listening: Double
    let read: Color
    let listen: Color

    var body: some View {
        let share = min(1, max(0, listening))
        GeometryReader { g in
            if share <= 0 { read }
            else if share >= 1 { listen }
            else if g.size.width >= g.size.height {
                HStack(spacing: 0) { read; listen.frame(width: g.size.width * share) }
            } else {
                VStack(spacing: 0) { read; listen.frame(height: g.size.height * share) }
            }
        }
    }
}
