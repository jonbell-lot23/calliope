import Foundation

/// The most recent things said in Taste, so it opens like a chat instead of an empty page. One small JSON
/// file next to what it remembers (Sync/taste/history.json in iCloud, so the Mac and the phone show the same
/// history; Calliope's own folder without iCloud). Only the newest `limit` messages are kept.
struct TasteHistory: Codable, Equatable, Sendable {
    struct Entry: Codable, Equatable, Identifiable, Sendable {
        enum Role: String, Codable, Sendable { case me, calliope }
        var id = UUID()
        var role: Role
        var text: String
        var at: Date = .now
    }

    static let limit = 80

    var version = 1
    var entries: [Entry] = []
    /// When "New chat" was last pressed: entries before it are an earlier conversation.
    var clearedAt: Date?

    /// Adds entries (newest last), dropping the oldest past the limit.
    mutating func append(_ new: [Entry]) {
        for e in new where !e.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && !entries.contains(where: { $0.id == e.id }) {
            entries.append(e)
        }
        entries.sort { $0.at < $1.at }
        if entries.count > Self.limit { entries.removeFirst(entries.count - Self.limit) }
    }

    /// Both devices' histories together.
    func merged(with other: TasteHistory) -> TasteHistory {
        var out = self
        out.append(other.entries)
        out.clearedAt = [clearedAt, other.clearedAt].compactMap { $0 }.max()
        return out
    }

    /// The last few exchanges, for the model to pick up where the conversation left off.
    func recap(maxEntries: Int = 8, maxCharacters: Int = 2400) -> String {
        var lines: [String] = []
        var total = 0
        for e in entries.reversed().prefix(maxEntries) {
            let who = e.role == .me ? "Reader" : "You"
            let text = e.text.count > 600 ? String(e.text.prefix(600)) + "…" : e.text
            total += text.count
            if total > maxCharacters { break }
            lines.insert("\(who): \(text)", at: 0)
        }
        return lines.joined(separator: "\n")
    }

    // MARK: the file

    static func url(cloudRoot: URL?, localRoot: URL) -> URL {
        if let cloudRoot { return cloudRoot.appendingPathComponent("taste/history.json") }
        return localRoot.appendingPathComponent("taste-history.json")
    }

    static func load(from url: URL) -> TasteHistory {
        if !FileManager.default.fileExists(atPath: url.path) { try? FileManager.default.startDownloadingUbiquitousItem(at: url) }
        let dec = JSONDecoder(); dec.dateDecodingStrategy = .iso8601
        return (try? Data(contentsOf: url)).flatMap { try? dec.decode(TasteHistory.self, from: $0) } ?? TasteHistory()
    }

    /// Writes this history merged with whatever is in the file now.
    @discardableResult
    func save(to url: URL) -> TasteHistory {
        let all = merged(with: Self.load(from: url))
        try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        let enc = JSONEncoder(); enc.dateEncodingStrategy = .iso8601; enc.outputFormatting = [.sortedKeys]
        if let d = try? enc.encode(all) { try? d.write(to: url, options: .atomic) }
        return all
    }
}
