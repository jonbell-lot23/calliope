import Foundation

/// The web reader's `.words.json`: `files` (name, duration) and `words` (w, s, e).
/// Word times are global audiobook seconds, not track-local.
struct WebTranscript: Codable, Equatable, Sendable {
    struct File: Codable, Equatable, Sendable { var name: String; var duration: Double }
    struct Word: Codable, Equatable, Sendable { var w: String; var s: Double; var e: Double? }
    var files: [File]?
    var words: [Word]
}

/// A transcript that has been checked against the audio that was actually imported.
struct ValidatedTranscript: Equatable, Sendable {
    struct Word: Equatable, Sendable { var text: String; var start: Double; var end: Double }
    var words: [Word]
    /// Intervals dropped because they were non-finite, reversed, out of order or past the end of the audio.
    var quarantined: Int
    var warnings: [String]
}

enum TranscriptError: LocalizedError, Equatable {
    case tooLarge, unreadable, empty, tooManyWords, badTrackDetails, duplicateTrackNames

    var errorDescription: String? {
        switch self {
        case .tooLarge: "The alignment file is too large to be a word timing file."
        case .unreadable: "The alignment file isn’t a Calliope word timing file."
        case .empty: "The alignment file has no words."
        case .tooManyWords: "The alignment file has more words than any book could."
        case .badTrackDetails: "The alignment file lists audio tracks with invalid durations."
        case .duplicateTrackNames: "The alignment file lists the same audio track twice."
        }
    }
}

enum TranscriptValidator {
    static let maxBytes = 80 * 1024 * 1024
    static let maxWords = 2_500_000

    static func decode(_ data: Data) throws -> WebTranscript {
        guard data.count <= maxBytes else { throw TranscriptError.tooLarge }
        let t: WebTranscript
        do { t = try JSONDecoder().decode(WebTranscript.self, from: data) } catch { throw TranscriptError.unreadable }
        guard !t.words.isEmpty else { throw TranscriptError.empty }
        guard t.words.count <= maxWords else { throw TranscriptError.tooManyWords }
        if let files = t.files {
            if files.contains(where: { !$0.duration.isFinite || $0.duration <= 0 }) { throw TranscriptError.badTrackDetails }
            if Set(files.map(\.name)).count != files.count { throw TranscriptError.duplicateTrackNames }
        }
        return t
    }

    /// Keeps only intervals with 0 ≤ start ≤ end ≤ actual duration, in start order.
    /// The source is never rewritten; this is the playable view of it.
    static func validate(_ t: WebTranscript, actualDuration: Double) -> ValidatedTranscript {
        var out: [ValidatedTranscript.Word] = []
        out.reserveCapacity(t.words.count)
        var quarantined = 0, last = -Double.infinity
        let limit = actualDuration + 0.05
        for w in t.words {
            let end = w.e ?? w.s
            guard w.s.isFinite, end.isFinite, w.s >= 0, end >= w.s, w.s >= last, end <= limit else { quarantined += 1; continue }
            out.append(.init(text: w.w, start: w.s, end: min(end, actualDuration)))
            last = w.s
        }
        var warnings: [String] = []
        if let files = t.files {
            let declared = files.reduce(0) { $0 + $1.duration }
            if abs(declared - actualDuration) > 1 {
                warnings.append("The alignment expects \(Clock.format(declared)) of audio; the audio is \(Clock.format(actualDuration)).")
            }
        }
        if quarantined > 0 {
            warnings.append("\(quarantined) word \(quarantined == 1 ? "time was" : "times were") outside the audio and will be ignored.")
        }
        return .init(words: out, quarantined: quarantined, warnings: warnings)
    }
}

enum Clock {
    static func format(_ seconds: Double) -> String {
        guard seconds.isFinite else { return "–:––" }
        let s = Int(max(0, seconds).rounded(.down))
        let h = s / 3600, m = (s % 3600) / 60, sec = s % 60
        return h > 0 ? String(format: "%d:%02d:%02d", h, m, sec) : String(format: "%d:%02d", m, sec)
    }

    /// "4500", "1:15:00", "75:00", "1h15m", "75m", "1h15m30s"
    static func parse(_ text: String) -> Double? {
        let v = text.trimmingCharacters(in: .whitespaces).lowercased()
        guard !v.isEmpty else { return nil }
        if v.contains(":") {
            let parts = v.split(separator: ":").map { Double($0) }
            guard parts.count <= 3, parts.allSatisfy({ $0 != nil }) else { return nil }
            return parts.compactMap { $0 }.reduce(0) { $0 * 60 + $1 }
        }
        if let n = Double(v) { return n }
        var total = 0.0, num = ""
        for c in v {
            if c.isNumber || c == "." { num.append(c); continue }
            guard let n = Double(num) else { return nil }
            switch c { case "h": total += n * 3600; case "m": total += n * 60; case "s": total += n; default: return nil }
            num = ""
        }
        if !num.isEmpty { guard let n = Double(num) else { return nil }; total += n * 60 }
        return total
    }
}
