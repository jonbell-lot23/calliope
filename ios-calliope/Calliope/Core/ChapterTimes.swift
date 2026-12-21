import Foundation
import Observation

/// When each chapter starts in a book's audio, remembered after the book has been opened once, so the
/// library can say how long is left in the chapter without loading the book. Application Support only.
@MainActor @Observable
final class ChapterTimes {
    private(set) var starts: [UUID: [Double]] = [:]
    @ObservationIgnored private let url: URL

    init(paths: AppPaths) {
        url = paths.root.appendingPathComponent("chapter-times-v3.json")
        if let d = try? Data(contentsOf: url), let s = try? JSONDecoder().decode([UUID: [Double]].self, from: d) { starts = s }
    }

    func record(_ book: UUID, _ times: [Double]) {
        guard !times.isEmpty, starts[book] != times else { return }
        starts[book] = times
        let snapshot = starts, url = url
        Task.detached { try? JSONEncoder().encode(snapshot).write(to: url, options: .atomic) }
    }

    /// Works out and records a session's chapter start times, once its text and alignment are loaded.
    func record(_ s: ReaderSession, chapters: [Chapter]) {
        guard s.book.hasAudio, !chapters.isEmpty, starts[s.book.id] == nil else { return }
        let times = chapters.compactMap { s.time(forWord: $0.firstWord) }
        if times.count == chapters.count { record(s.book.id, times) }
    }
}
