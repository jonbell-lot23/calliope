import Foundation

/// "On my mind": books Jon has chosen to keep in view at the top of the Library, in his order. Only what he
/// pins, never filled in for him. Books are named by title and author so a pin can be a book in Calliope, one
/// up next on the reading plan, or one on the Read shelf, and means the same book on every device.
struct MindPin: Codable, Equatable, Hashable, Sendable, Identifiable {
    var title: String
    var author: String
    var id: String { MindList.key(title: title, author: author) }
}

/// The whole list, with when it last changed. Each device writes its own copy; the newest wins.
struct MindList: Codable, Equatable, Sendable {
    var pins: [MindPin] = []
    var updated: Date = .distantPast

    /// "Together (new sync)" and "together" are the same book.
    static func key(title: String, author: String) -> String {
        var t = title.lowercased()
        if let p = t.firstIndex(of: "(") { t = String(t[..<p]) }
        return t.trimmingCharacters(in: .whitespaces) + "|" + author.lowercased().trimmingCharacters(in: .whitespaces)
    }

    func contains(title: String, author: String) -> Bool {
        let k = Self.key(title: title, author: author)
        // An author missing on one side (a plan entry, an imported file) still matches on the title.
        return pins.contains { $0.id == k || (Self.key(title: $0.title, author: "") == Self.key(title: title, author: "")
                                                && ($0.author.isEmpty || author.isEmpty)) }
    }

    mutating func toggle(title: String, author: String, now: Date = .now) {
        if contains(title: title, author: author) {
            let bare = Self.key(title: title, author: "")
            pins.removeAll { Self.key(title: $0.title, author: "") == bare }
        } else {
            pins.append(MindPin(title: title, author: author))
        }
        updated = now
    }

    mutating func move(from: IndexSet, to: Int, now: Date = .now) {
        let moving = from.map { pins[$0] }
        var rest = pins.enumerated().filter { !from.contains($0.offset) }.map(\.element)
        let at = min(rest.count, to - from.filter { $0 < to }.count)
        rest.insert(contentsOf: moving, at: at)
        pins = rest
        updated = now
    }

    /// The newest of several devices' lists.
    static func newest(_ lists: [MindList]) -> MindList? { lists.max { $0.updated < $1.updated } }
}

extension AppModel {
    private var mindURL: URL { store.paths.root.appendingPathComponent("mind.json") }

    func loadMind() {
        if let d = try? Data(contentsOf: mindURL), let m = try? JSONDecoder().decode(MindList.self, from: d) { mind = m }
    }

    func onMind(_ title: String, _ author: String) -> Bool { mind.contains(title: title, author: author) }

    /// Add to or remove from On my mind; saved here and shared with the other device.
    func toggleMind(_ title: String, _ author: String) {
        mind.toggle(title: title, author: author)
        saveMind()
    }

    func moveMind(from: IndexSet, to: Int) {
        mind.move(from: from, to: to)
        saveMind()
    }

    private func saveMind() {
        let m = mind, url = mindURL
        let cloud = cloud.flatMap { c in c.root.map { $0.appendingPathComponent("mind/\(c.deviceID).json") } }
        Task.detached(priority: .utility) {
            guard let d = try? JSONEncoder().encode(m) else { return }
            try? d.write(to: url, options: .atomic)
            if let cloud {
                try? FileManager.default.createDirectory(at: cloud.deletingLastPathComponent(), withIntermediateDirectories: true)
                try? d.write(to: cloud, options: .atomic)
            }
        }
    }

    /// Takes the other device's list when it changed more recently.
    func pullMind() {
        guard let root = cloud?.root else { return }
        let dir = root.appendingPathComponent("mind", isDirectory: true)
        let files = (try? FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil)) ?? []
        let lists = files.compactMap { (try? Data(contentsOf: $0)).flatMap { try? JSONDecoder().decode(MindList.self, from: $0) } }
        if let n = MindList.newest(lists), n.updated > mind.updated {
            mind = n
            if let d = try? JSONEncoder().encode(n) { try? d.write(to: mindURL, options: .atomic) }
        }
    }
}
