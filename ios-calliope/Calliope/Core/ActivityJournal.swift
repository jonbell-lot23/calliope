import Foundation

/// Append-only JSON Lines files, one per month: activity/YYYY-MM.jsonl. Each line is a whole ReadingSession;
/// a later line with the same id supersedes an earlier one. Appends are a single write to a file opened with
/// O_APPEND, then fsync. A torn last line (a crash mid-write) is skipped when reading, and the next append
/// starts on a fresh line so it never glues onto the fragment.
struct ActivityJournal: Sendable {
    let dir: URL

    init(dir: URL) {
        self.dir = dir
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    }

    static var encoder: JSONEncoder {
        let e = JSONEncoder()
        e.dateEncodingStrategy = .iso8601
        e.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        return e
    }

    /// The month file a session belongs to, by its start in the zone it started in. Fixed for the life of a
    /// session, so every line for one id lands in the same file.
    static func fileName(for s: ReadingSession) -> String {
        let tz = TimeZone(identifier: s.timeZone) ?? .current
        // Files go by calendar month (not reading day), so a session's file never changes.
        return String(Streaks.key(s.start, calendar: ActivityCalendar.gregorian(tz)).prefix(7)) + ".jsonl"
    }

    var files: [URL] {
        ((try? FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil)) ?? [])
            .filter { $0.pathExtension == "jsonl" }
            .sorted { $0.lastPathComponent < $1.lastPathComponent }
    }

    func append(_ s: ReadingSession) throws {
        var line = try Self.encoder.encode(s)
        line.append(0x0A)
        let url = dir.appendingPathComponent(Self.fileName(for: s))
        let fd = open(url.path, O_RDWR | O_APPEND | O_CREAT, 0o644)
        guard fd >= 0 else { throw CocoaError(.fileWriteUnknown) }
        defer { close(fd) }
        var st = stat()
        if fstat(fd, &st) == 0, st.st_size > 0 {
            var last: UInt8 = 0
            if pread(fd, &last, 1, st.st_size - 1) == 1, last != 0x0A { line.insert(0x0A, at: 0) }
        }
        try line.withUnsafeBytes { raw in
            var off = 0
            while off < raw.count {
                let n = write(fd, raw.baseAddress! + off, raw.count - off)
                if n < 0 { if errno == EINTR { continue }; throw CocoaError(.fileWriteUnknown) }
                off += n
            }
        }
        fsync(fd)
    }

    /// Every line that decodes, in file order. Lines that don't (a torn last line, a future format) are skipped.
    static func parse(_ data: Data) -> [ReadingSession] {
        let dec = JSONDecoder()
        dec.dateDecodingStrategy = .iso8601
        return data.split(separator: 0x0A, omittingEmptySubsequences: true).compactMap {
            try? dec.decode(ReadingSession.self, from: Data($0))
        }
    }

    /// The latest version of every session across all months.
    func loadAll() -> [UUID: ReadingSession] {
        var out: [UUID: ReadingSession] = [:]
        for f in files {
            guard let d = try? Data(contentsOf: f) else { continue }
            for s in Self.parse(d) { out[s.id] = s }
        }
        return out
    }

    /// Rewrites files that hold superseded or unreadable lines, keeping only the latest line per id, so a
    /// month of 30-second checkpoints shrinks to one line per session. Atomic replace; call at launch only.
    func compact() {
        for f in files {
            guard let d = try? Data(contentsOf: f) else { continue }
            let lines = d.split(separator: 0x0A, omittingEmptySubsequences: true)
            let all = Self.parse(d)
            var latest: [UUID: Int] = [:]
            for (i, s) in all.enumerated() { latest[s.id] = i }
            guard latest.count < lines.count else { continue }
            let keep = all.enumerated().filter { latest[$0.element.id] == $0.offset }.map(\.element)
            var out = Data()
            for s in keep { if let l = try? Self.encoder.encode(s) { out.append(l); out.append(0x0A) } }
            try? out.write(to: f, options: .atomic)
        }
    }

    /// Names and sizes of the month files, to tell whether the summary cache is still current.
    func fingerprint() -> String {
        files.map { f -> String in
            let attrs = try? FileManager.default.attributesOfItem(atPath: f.path)
            let size = (attrs?[.size] as? NSNumber)?.intValue ?? -1
            return "\(f.lastPathComponent):\(size)"
        }.joined(separator: ",")
    }
}
