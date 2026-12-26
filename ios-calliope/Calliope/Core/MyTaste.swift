import Foundation

/// The reader's wider taste from MyTaste (films, TV, music, games, manga, books), read at runtime from its
/// folder on the Mac (web/data/bundle.json and the written profile) and shared with the phone as a smaller
/// digest in iCloud (Sync/taste/mytaste.json). Nothing of it is in this app or its repository.
struct MyTaste: Codable, Equatable, Sendable {
    struct Item: Codable, Equatable, Sendable {
        var type: String
        var title: String
        var creator: String?
        var year: Int?
        /// Best enjoyment rating out of 5; nil when unrated.
        var rating: Int?
        var notes: String?
        var watchlist: Bool?
        /// Music only: how much it's played, as MyTaste ranks it.
        var affinity: Double?
    }

    var version = 1
    var generated: String?
    /// The written profile (it covers films).
    var profile: String?
    var items: [Item] = []

    var isEmpty: Bool { items.isEmpty && profile == nil }

    // MARK: reading MyTaste's own files

    /// The bundle MyTaste rebuilds nightly. Keeps everything rated, noted or on a watchlist, and the 150 most
    /// played artists; drops the rest of the music library.
    static func parse(bundle data: Data, profile: String?) -> MyTaste? {
        guard let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let itemsByType = root["items"] as? [String: [[String: Any]]] else { return nil }
        let ratingsByType = root["ratings"] as? [String: [String: [[String: Any]]]] ?? [:]
        var out = MyTaste(generated: root["generated"] as? String, profile: profile)
        for (type, list) in itemsByType {
            let ratings = ratingsByType[type] ?? [:]
            var typed: [Item] = []
            for raw in list {
                guard let id = raw["id"] as? String, let title = raw["title"] as? String else { continue }
                var best = 0
                var notes: [String] = []
                for r in ratings[id] ?? [] {
                    let scores = (r["ratings"] as? [String: Any])?.values.compactMap { ($0 as? NSNumber)?.intValue } ?? []
                    let enjoyment = ((r["ratings"] as? [String: Any])?["enjoyment"] as? NSNumber)?.intValue
                    let letterboxd = (r["letterboxd_rating"] as? NSNumber)?.doubleValue.rounded()
                    best = max(best, enjoyment ?? scores.max() ?? 0, Int(letterboxd ?? 0))
                    if let n = r["notes"] as? String, !n.isEmpty, !notes.contains(n) { notes.append(n) }
                }
                let creator = (raw["author"] as? String) ?? (raw["director"] as? String) ?? (raw["developer"] as? String)
                    ?? (raw["artist"] as? String)
                let note = notes.isEmpty ? nil : String(notes.joined(separator: " ").prefix(400))
                typed.append(Item(type: type, title: title, creator: creator, year: (raw["year"] as? NSNumber)?.intValue,
                                  rating: best > 0 ? min(best, 5) : nil, notes: note,
                                  watchlist: (raw["watchlist"] as? Bool) == true ? true : nil,
                                  affinity: (raw["affinity"] as? NSNumber)?.doubleValue))
            }
            if type == "music" {
                let keep = Set(typed.sorted { ($0.affinity ?? 0) > ($1.affinity ?? 0) }.prefix(150).map(\.title))
                typed = typed.filter { keep.contains($0.title) || $0.rating != nil || $0.notes != nil }
            } else {
                typed = typed.filter { $0.rating != nil || $0.notes != nil || $0.watchlist == true }
            }
            out.items += typed
        }
        out.items.sort { ($0.type, $1.rating ?? 0, $0.title) < ($1.type, $0.rating ?? 0, $1.title) }
        return out
    }

    /// The written profile is a template string in MyTaste's MCP route; take the text between its backticks.
    static func profile(fromRoute src: String) -> String? {
        guard let start = src.range(of: "const TASTE_PROFILE = `") else { return nil }
        guard let end = src.range(of: "`;", range: start.upperBound..<src.endIndex) else { return nil }
        let text = src[start.upperBound..<end.lowerBound].trimmingCharacters(in: .whitespacesAndNewlines)
        return text.isEmpty ? nil : text
    }

    static func load(folder: URL) -> MyTaste? {
        guard let data = try? Data(contentsOf: folder.appendingPathComponent("web/data/bundle.json")) else { return nil }
        let route = try? String(contentsOf: folder.appendingPathComponent("web/app/api/[transport]/route.ts"), encoding: .utf8)
        return parse(bundle: data, profile: route.flatMap(profile(fromRoute:)))
    }

    // MARK: the shared digest

    static func sharedURL(cloudRoot: URL) -> URL { cloudRoot.appendingPathComponent("taste/mytaste.json") }

    static func loadShared(cloudRoot: URL) -> MyTaste? {
        let url = sharedURL(cloudRoot: cloudRoot)
        if !FileManager.default.fileExists(atPath: url.path) { try? FileManager.default.startDownloadingUbiquitousItem(at: url) }
        return (try? Data(contentsOf: url)).flatMap { try? JSONDecoder().decode(MyTaste.self, from: $0) }
    }

    /// Writes the digest for the phone when it has changed.
    func publish(cloudRoot: URL) {
        let url = Self.sharedURL(cloudRoot: cloudRoot)
        if Self.loadShared(cloudRoot: cloudRoot) == self { return }
        try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        let enc = JSONEncoder(); enc.outputFormatting = [.sortedKeys]
        if let d = try? enc.encode(self) { try? d.write(to: url, options: .atomic) }
    }

    // MARK: for the model

    static let typeNames = ["movie": "Films", "tv": "TV", "music": "Music (most played artists)", "game": "Games", "manga": "Manga", "book": "Books"]

    private func line(_ i: Item, notes: Bool) -> String {
        var s = "- \(i.title)"
        if let c = i.creator { s += " (\(c))" } else if let y = i.year { s += " (\(y))" }
        if let r = i.rating { s += " [\(r)/5]" }
        if notes, let n = i.notes { s += " — " + (n.count > 160 ? String(n.prefix(160)) + "…" : n) }
        return s
    }

    /// The part of the reading record about everything else they love: the written profile, then loves and
    /// dislikes by kind, and their most played music. Compact leaves out the notes and keeps fewer of each.
    func summary(compact: Bool) -> String {
        var out: [String] = []
        if let p = profile { out.append(compact ? String(p.prefix(1500)) : p) }
        let perType = compact ? 8 : 25
        for type in ["movie", "tv", "book", "game", "manga"] {
            let list = items.filter { $0.type == type }
            let loved = list.filter { ($0.rating ?? 0) >= 5 }.prefix(perType)
            let disliked = list.filter { ($0.rating ?? 9) <= 2 }.prefix(compact ? 4 : 12)
            guard !loved.isEmpty || !disliked.isEmpty else { continue }
            out.append("")
            out.append("\(Self.typeNames[type] ?? type):")
            if !loved.isEmpty { out.append("Loved:"); out += loved.map { line($0, notes: !compact) } }
            if !disliked.isEmpty { out.append("Didn't like:"); out += disliked.map { line($0, notes: !compact) } }
        }
        let music = items.filter { $0.type == "music" }.sorted { ($0.affinity ?? 0) > ($1.affinity ?? 0) }.prefix(compact ? 10 : 30)
        if !music.isEmpty {
            out.append("")
            out.append("\(Self.typeNames["music"]!): " + music.map(\.title).joined(separator: ", "))
        }
        return out.joined(separator: "\n")
    }

    /// Items whose title, creator or notes contain every word of the query, best rated first.
    func search(_ query: String, type: String? = nil, limit: Int = 15) -> String {
        let words = query.lowercased().split(separator: " ").map(String.init).filter { $0.count > 1 }
        guard !words.isEmpty else { return "Give a word or two to look for." }
        let hits = items.filter { i in
            if let type, i.type != type { return false }
            let hay = [i.title, i.creator ?? "", i.notes ?? "", i.type].joined(separator: " ").lowercased()
            return words.allSatisfy { hay.contains($0) }
        }
        .sorted { ($0.rating ?? 0) > ($1.rating ?? 0) }
        guard !hits.isEmpty else { return "Nothing in MyTaste matches \"\(query)\"." }
        return hits.prefix(limit).map { "\(Self.typeNames[$0.type]?.components(separatedBy: " ").first ?? $0.type): " + line($0, notes: true).dropFirst(2) }
            .joined(separator: "\n")
    }
}
