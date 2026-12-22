import CoreGraphics
import Foundation

/// Cover scans and PDF first pages often carry a thin dark line along an edge (a crop mark, a scanner edge,
/// a page border). Trims those rows and columns so a cover never shows a black border.
enum CoverTrim {
    /// Looks at most this far in from each side.
    static let maxFraction = 0.03

    static func trim(_ image: CGImage) -> CGImage {
        guard let px = Pixels(image) else { return image }
        let w = px.width, h = px.height
        let maxX = max(1, Int(Double(w) * maxFraction)), maxY = max(1, Int(Double(h) * maxFraction))
        var top = 0, bottom = 0, left = 0, right = 0
        while top < maxY, isBorder(px.row(top), interior: px.row(maxY + 2)) { top += 1 }
        while bottom < maxY, isBorder(px.row(h - 1 - bottom), interior: px.row(h - 1 - maxY - 2)) { bottom += 1 }
        while left < maxX, isBorder(px.column(left), interior: px.column(maxX + 2)) { left += 1 }
        while right < maxX, isBorder(px.column(w - 1 - right), interior: px.column(w - 1 - maxX - 2)) { right += 1 }
        guard top + bottom + left + right > 0 else { return image }
        let rect = CGRect(x: left, y: top, width: w - left - right, height: h - top - bottom)
        return image.cropping(to: rect) ?? image
    }

    /// Whether a first page looks like a cover rather than a title page: a title page is nearly all white
    /// paper with a little type; a cover is mostly picture or colour.
    static func looksLikeCover(_ image: CGImage) -> Bool {
        guard let px = Pixels(image) else { return false }
        var pale = 0, total = 0
        for y in stride(from: 0, to: px.height, by: 4) {
            for v in px.row(y).enumerated() where v.offset % 4 == 0 { total += 1; if v.element > 0.9 { pale += 1 } }
        }
        return total > 0 && Double(pale) / Double(total) < 0.8
    }

    /// A cover laid out on a page with a pale margin all round (an EPUB's cover page): crops to the picture.
    /// Only when every side has the margin and what's left is book-shaped, so a cover that is itself pale
    /// at the edges is left alone.
    static func trimMatte(_ image: CGImage) -> CGImage {
        guard let px = Pixels(image) else { return image }
        let w = px.width, h = px.height
        func pale(_ line: [Double]) -> Bool {
            guard !line.isEmpty else { return false }
            let mean = line.reduce(0, +) / Double(line.count)
            let sd = (line.map { ($0 - mean) * ($0 - mean) }.reduce(0, +) / Double(line.count)).squareRoot()
            return mean > 0.85 && sd < 0.03
        }
        let maxX = Int(Double(w) * 0.35), maxY = Int(Double(h) * 0.35)
        var top = 0, bottom = 0, left = 0, right = 0
        while top < maxY, pale(px.row(top)) { top += 1 }
        while bottom < maxY, pale(px.row(h - 1 - bottom)) { bottom += 1 }
        while left < maxX, pale(px.column(left)) { left += 1 }
        while right < maxX, pale(px.column(w - 1 - right)) { right += 1 }
        let minEdge = 3
        guard top >= minEdge, bottom >= minEdge, left >= minEdge, right >= minEdge else { return image }
        let cw = w - left - right, ch = h - top - bottom
        let aspect = Double(cw) / Double(max(ch, 1))
        guard (0.5...0.85).contains(aspect), cw > w / 3 else { return image }
        return image.cropping(to: CGRect(x: left, y: top, width: cw, height: ch)) ?? image
    }

    /// A line is border when it is dark and even, unlike the picture a little further in.
    static func isBorder(_ line: [Double], interior: [Double]) -> Bool {
        guard !line.isEmpty else { return false }
        let mean = line.reduce(0, +) / Double(line.count)
        let sd = (line.map { ($0 - mean) * ($0 - mean) }.reduce(0, +) / Double(line.count)).squareRoot()
        let inside = interior.isEmpty ? 1 : interior.reduce(0, +) / Double(interior.count)
        let dark = mean < 0.35 && sd < 0.12
        let darkerThanInside = mean < inside - 0.2 && sd < 0.12
        return dark && (darkerThanInside || inside < 0.35 && sd < 0.04) || darkerThanInside && mean < 0.55
    }

    /// Luminance 0–1 per pixel, read once.
    struct Pixels {
        let width: Int, height: Int
        private let lum: [Double]
        init?(_ image: CGImage) {
            let w = image.width, h = image.height
            guard w > 8, h > 8 else { return nil }
            var data = [UInt8](repeating: 0, count: w * h * 4)
            let ok = data.withUnsafeMutableBytes { buf -> Bool in
                guard let ctx = CGContext(data: buf.baseAddress, width: w, height: h, bitsPerComponent: 8,
                                          bytesPerRow: w * 4, space: CGColorSpaceCreateDeviceRGB(),
                                          bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return false }
                ctx.draw(image, in: CGRect(x: 0, y: 0, width: w, height: h))
                return true
            }
            guard ok else { return nil }
            width = w; height = h
            var l = [Double](repeating: 0, count: w * h)
            for i in 0..<(w * h) {
                l[i] = (0.299 * Double(data[i * 4]) + 0.587 * Double(data[i * 4 + 1]) + 0.114 * Double(data[i * 4 + 2])) / 255
            }
            lum = l
        }
        /// Row y counted from the top of the picture.
        func row(_ y: Int) -> [Double] {
            guard y >= 0, y < height else { return [] }
            return Array(lum[(y * width)..<((y + 1) * width)])
        }
        func column(_ x: Int) -> [Double] {
            guard x >= 0, x < width else { return [] }
            return (0..<height).map { lum[$0 * width + x] }
        }
    }
}
