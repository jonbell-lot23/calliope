import Foundation
import ImageIO

/// Real covers for books without one, fetched once in the background and kept privately in Calliope's own
/// folder (never in the repo). A miss is remembered and tried again after a week.
actor CoverFetcher {
    static let shared = CoverFetcher()

    static var folder: URL { AppPaths.live.root.appendingPathComponent("covers-online", isDirectory: true) }

    static func key(_ title: String, _ author: String) -> String {
        CoverLookup.normal(title + " " + author).replacingOccurrences(of: " ", with: "-")
    }

    /// The cached cover file for a book, if one was found.
    nonisolated static func cached(title: String, author: String) -> URL? {
        let u = folder.appendingPathComponent(key(title, author) + ".jpg")
        return FileManager.default.fileExists(atPath: u.path) ? u : nil
    }

    private var misses: [String: Date] = [:]
    private var loaded = false
    private var running: Set<String> = []

    private var missesURL: URL { Self.folder.appendingPathComponent("misses.json") }

    /// Looks up every book in the list that has no cover yet. Returns how many were found.
    @discardableResult
    func fetch(_ books: [(title: String, author: String)]) async -> Int {
        if !loaded {
            loaded = true
            misses = (try? JSONDecoder().decode([String: Date].self, from: Data(contentsOf: missesURL))) ?? [:]
        }
        try? FileManager.default.createDirectory(at: Self.folder, withIntermediateDirectories: true)
        var found = 0
        for b in books {
            let k = Self.key(b.title, b.author)
            if Self.cached(title: b.title, author: b.author) != nil || running.contains(k) { continue }
            if let m = misses[k], Date().timeIntervalSince(m) < 7 * 86400 { continue }
            running.insert(k)
            if let data = await download(title: b.title, author: b.author) {
                try? data.write(to: Self.folder.appendingPathComponent(k + ".jpg"), options: .atomic)
                misses[k] = nil
                found += 1
            } else {
                misses[k] = Date()
            }
            running.remove(k)
        }
        if let d = try? JSONEncoder().encode(misses) { try? d.write(to: missesURL, options: .atomic) }
        return found
    }

    private func get(_ url: URL) async -> Data? {
        var r = URLRequest(url: url, timeoutInterval: 20)
        r.setValue("Calliope/1.0", forHTTPHeaderField: "User-Agent")
        guard let (data, resp) = try? await URLSession.shared.data(for: r),
              (resp as? HTTPURLResponse)?.statusCode == 200 else { return nil }
        return data
    }

    /// An image big enough to be a real cover (not a placeholder or a 1×1).
    static func usable(_ data: Data) -> Bool {
        guard let src = CGImageSourceCreateWithData(data as CFData, nil),
              let props = CGImageSourceCopyPropertiesAtIndex(src, 0, nil) as? [CFString: Any],
              let h = props[kCGImagePropertyPixelHeight] as? Int, let w = props[kCGImagePropertyPixelWidth] as? Int else { return false }
        return h >= 400 && w >= 200 && Double(h) / Double(w) > 1.1
    }

    private func download(title: String, author: String) async -> Data? {
        if let s = CoverLookup.openLibrarySearch(title: title, author: author), let d = await get(s),
           let u = CoverLookup.openLibraryCover(d, title: title, author: author), let img = await get(u), Self.usable(img) {
            return img
        }
        if let s = CoverLookup.googleSearch(title: title, author: author), let d = await get(s),
           let u = CoverLookup.googleCover(d, title: title, author: author), let img = await get(u), Self.usable(img) {
            return img
        }
        if let s = CoverLookup.appleSearch(title: title, author: author), let d = await get(s),
           let u = CoverLookup.appleCover(d, title: title, author: author), let img = await get(u), Self.usable(img) {
            return img
        }
        return nil
    }
}
