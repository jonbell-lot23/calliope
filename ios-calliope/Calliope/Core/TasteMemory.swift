import Foundation

/// What the reader has told the taste chat about themselves, kept so every later conversation starts knowing it.
/// One small JSON file; in iCloud (Sync/taste/notes.json) when there is a Sync folder, so the Mac and the
/// phone remember the same things, else in Calliope's own folder. Forgetting keeps the id, so a note
/// forgotten on one device doesn't come back from the other.
struct TasteMemory: Codable, Equatable, Sendable {
    struct Note: Codable, Equatable, Identifiable, Sendable {
        var id = UUID()
        var text: String
        var savedAt: Date = .now
    }

    var version = 1
    var notes: [Note] = []
    var forgotten: Set<UUID> = []

    /// The notes in the order they were saved, less any forgotten.
    var current: [Note] {
        // Saved times are kept to the second, so ties keep the order they were added in.
        notes.enumerated().filter { !forgotten.contains($0.element.id) }
            .sorted { (Int($0.element.savedAt.timeIntervalSince1970), $0.offset) < (Int($1.element.savedAt.timeIntervalSince1970), $1.offset) }
            .map(\.element)
    }

    /// Adds a note unless the same words are already remembered. Returns whether it was added.
    @discardableResult
    mutating func remember(_ raw: String, at date: Date = .now) -> Bool {
        let text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard text.count >= 3 else { return false }
        let key = Self.normalize(text)
        guard !current.contains(where: { Self.normalize($0.text) == key }) else { return false }
        notes.append(Note(text: text, savedAt: date))
        return true
    }

    mutating func forget(_ id: UUID) { forgotten.insert(id) }

    /// Both devices' notes and forgettings together.
    func merged(with other: TasteMemory) -> TasteMemory {
        var out = self
        for n in other.notes where !out.notes.contains(where: { $0.id == n.id }) { out.notes.append(n) }
        out.forgotten.formUnion(other.forgotten)
        return out
    }

    /// Whether something the reader typed is worth keeping as it is: a statement about themselves, not a question.
    static func worthKeeping(_ message: String) -> Bool {
        let t = message.trimmingCharacters(in: .whitespacesAndNewlines)
        guard t.count >= 12, !t.hasSuffix("?") else { return false }
        let lower = t.lowercased()
        let questionStarts = ["what ", "which ", "who ", "why ", "how ", "should ", "can ", "could ", "would ", "is ", "are ", "do ", "does ", "tell me", "recommend", "suggest", "give me", "list "]
        return !questionStarts.contains { lower.hasPrefix($0) }
    }

    static func normalize(_ s: String) -> String { s.lowercased().filter { $0.isLetter || $0.isNumber } }

    // MARK: the file

    static func url(cloudRoot: URL?, localRoot: URL) -> URL {
        if let cloudRoot { return cloudRoot.appendingPathComponent("taste/notes.json") }
        return localRoot.appendingPathComponent("taste-notes.json")
    }

    static func load(from url: URL) -> TasteMemory {
        if !FileManager.default.fileExists(atPath: url.path) { try? FileManager.default.startDownloadingUbiquitousItem(at: url) }
        let dec = JSONDecoder(); dec.dateDecodingStrategy = .iso8601
        return (try? Data(contentsOf: url)).flatMap { try? dec.decode(TasteMemory.self, from: $0) } ?? TasteMemory()
    }

    /// Writes this memory merged with whatever is in the file now, and returns what was written.
    @discardableResult
    func save(to url: URL) -> TasteMemory {
        let all = merged(with: Self.load(from: url))
        try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        let enc = JSONEncoder(); enc.dateEncodingStrategy = .iso8601; enc.outputFormatting = [.prettyPrinted, .sortedKeys]
        if let d = try? enc.encode(all) { try? d.write(to: url, options: .atomic) }
        return all
    }
}
