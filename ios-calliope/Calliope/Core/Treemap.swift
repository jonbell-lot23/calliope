import CoreGraphics

/// Squarified treemap (Bruls, Huizing & van Wijk): rectangles whose areas are in proportion to the values,
/// kept as close to square as the order allows. The order is kept (first value top-left), so a day reads
/// from its first sitting. Pure and deterministic.
enum Treemap {
    static func layout(_ values: [Double], in rect: CGRect) -> [CGRect] {
        let total = values.reduce(0, +)
        guard total > 0, rect.width > 0, rect.height > 0 else { return values.map { _ in .zero } }
        let scale = Double(rect.width * rect.height) / total
        let areas = values.map { max(0, $0) * scale }
        var out = [CGRect](repeating: .zero, count: values.count)
        var free = rect
        var i = 0
        while i < areas.count {
            // Grow a row along the free rectangle's shorter side while that keeps its worst aspect improving.
            let side = Double(min(free.width, free.height))
            var row = [i]
            var j = i + 1
            while j < areas.count, worst(row.map { areas[$0] }, side) >= worst((row + [j]).map { areas[$0] }, side) {
                row.append(j); j += 1
            }
            let sum = row.reduce(0) { $0 + areas[$1] }
            let thickness = side > 0 ? sum / side : 0
            var offset = 0.0
            if free.width >= free.height {
                // A column down the left of the free space.
                for k in row {
                    let h = thickness > 0 ? areas[k] / thickness : 0
                    out[k] = CGRect(x: free.minX, y: free.minY + offset, width: thickness, height: h)
                    offset += h
                }
                free = CGRect(x: free.minX + thickness, y: free.minY, width: max(0, free.width - thickness), height: free.height)
            } else {
                // A row across the top of the free space.
                for k in row {
                    let w = thickness > 0 ? areas[k] / thickness : 0
                    out[k] = CGRect(x: free.minX + offset, y: free.minY, width: w, height: thickness)
                    offset += w
                }
                free = CGRect(x: free.minX, y: free.minY + thickness, width: free.width, height: max(0, free.height - thickness))
            }
            i = j
        }
        return out
    }

    /// The worst (largest) aspect ratio in a row laid along a side of length `w`.
    private static func worst(_ row: [Double], _ w: Double) -> Double {
        let s = row.reduce(0, +)
        guard s > 0, w > 0, let mx = row.max(), let mn = row.min(), mn > 0 else { return .infinity }
        return max(w * w * mx / (s * s), (s * s) / (w * w * mn))
    }

    /// How big a day's box is: full width, its height (so its area) in proportion to the day's minutes against
    /// a reference (the biggest of the days shown), so a short day is a low box.
    static func dayBox(total: Double, reference: Double, full: CGSize) -> CGSize {
        guard total > 0, reference > 0 else { return .zero }
        // Every day is the full column wide (so the days line up evenly); only the height grows with the
        // minutes, which keeps area in proportion on one scale.
        return CGSize(width: full.width, height: full.height * min(1, total / reference))
    }
}
