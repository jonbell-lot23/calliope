import Foundation
import Observation
import UIKit

/// Jon's hosted books (the same files the web reader streams from Vercel Blob), downloaded straight to the
/// phone with a background URLSession so a 600 MB audiobook survives locking the screen.
/// Files land in Documents/<folder>.part/ and the folder is renamed, with calliope.json, only when complete,
/// so the inbox import never sees a half-downloaded book.
struct CatalogBook: Codable, Identifiable, Sendable {
    var slug: String
    var folder: String
    var title: String
    var author: String
    var pdf: String
    var audio: [String]
    var words: String?
    var cover: String?
    /// Full audio length, to recognise a cut-short copy already in the library.
    var duration: Double?
    var id: String { slug }

    /// (remote URL, local filename) pairs, named after the book, never generic.
    var files: [(URL, String)] {
        var out: [(URL, String)] = []
        if let u = URL(string: pdf) { out.append((u, "\(folder)-book.pdf")) }
        for (i, a) in audio.enumerated() {
            guard let u = URL(string: a) else { continue }
            let ext = u.pathExtension.isEmpty ? "mp3" : u.pathExtension
            out.append((u, audio.count == 1 ? "\(folder)-book.\(ext)" : "\(folder)-book-\(i + 1).\(ext)"))
        }
        if let w = words, let u = URL(string: w) { out.append((u, "\(folder)-book.words.json")) }
        if let c = cover, let u = URL(string: c) { out.append((u, "cover.jpg")) }
        return out
    }

    static func bundled() -> [CatalogBook] {
        guard let u = Bundle.main.url(forResource: "catalog", withExtension: "json"),
              let d = try? Data(contentsOf: u) else { return [] }
        return (try? JSONDecoder().decode([CatalogBook].self, from: d)) ?? []
    }
}

@MainActor @Observable
final class CatalogDownloader {
    struct Status: Equatable { var received: Int64 = 0; var expected: Int64 = 0; var error: String?; var finishing = false }
    let books = CatalogBook.bundled()
    private(set) var status: [String: Status] = [:]
    @ObservationIgnored var onBookReady: (() -> Void)?
    @ObservationIgnored private var delegate: SessionDelegate!
    @ObservationIgnored private var session: URLSession!
    @ObservationIgnored var backgroundCompletion: (() -> Void)?

    static let sessionID = "com.lot23.calliope.downloads"

    init() {
        delegate = SessionDelegate(owner: self)
        let cfg = URLSessionConfiguration.background(withIdentifier: Self.sessionID)
        cfg.sessionSendsLaunchEvents = true
        cfg.isDiscretionary = false
        cfg.allowsCellularAccess = true
        session = URLSession(configuration: cfg, delegate: delegate, delegateQueue: nil)
        // Pick up downloads still running from a previous launch.
        session.getAllTasks { tasks in
            let slugs = Set(tasks.compactMap { $0.taskDescription?.split(separator: "|").first.map(String.init) })
            Task { @MainActor in for s in slugs where self.status[s] == nil { self.status[s] = Status() } }
        }
    }

    func isDownloading(_ slug: String) -> Bool { status[slug].map { $0.error == nil } ?? false }

    static func partDir(_ b: CatalogBook) -> URL {
        FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0].appendingPathComponent(b.folder + ".part", isDirectory: true)
    }

    func download(_ b: CatalogBook) {
        let dir = Self.partDir(b)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        status[b.slug] = Status()
        for (url, name) in b.files where !FileManager.default.fileExists(atPath: dir.appendingPathComponent(name).path) {
            let t = session.downloadTask(with: url)
            t.taskDescription = "\(b.slug)|\(name)"
            t.resume()
        }
        finishIfComplete(b.slug)
    }

    func cancel(_ b: CatalogBook) {
        session.getAllTasks { tasks in for t in tasks where t.taskDescription?.hasPrefix(b.slug + "|") == true { t.cancel() } }
        status[b.slug] = nil
    }

    // MARK: delegate callbacks (main actor)

    fileprivate func progress(slug: String) {
        session.getAllTasks { tasks in
            let mine = tasks.filter { $0.taskDescription?.hasPrefix(slug + "|") == true }
            let got = mine.reduce(Int64(0)) { $0 + $1.countOfBytesReceived }
            let exp = mine.reduce(Int64(0)) { $0 + max($1.countOfBytesExpectedToReceive, 0) }
            Task { @MainActor in
                guard var s = self.status[slug], s.error == nil else { return }
                s.received = got; s.expected = max(exp, s.expected); self.status[slug] = s
            }
        }
    }

    fileprivate func failed(slug: String, message: String) {
        var s = status[slug] ?? Status()
        s.error = message
        status[slug] = s
    }

    fileprivate func finishIfComplete(_ slug: String) {
        guard let b = books.first(where: { $0.slug == slug }) else { return }
        let dir = Self.partDir(b)
        let fm = FileManager.default
        guard b.files.allSatisfy({ fm.fileExists(atPath: dir.appendingPathComponent($0.1).path) }) else { return }
        let meta = ["title": b.title, "author": b.author]
        try? JSONSerialization.data(withJSONObject: meta).write(to: dir.appendingPathComponent("calliope.json"))
        let final = dir.deletingLastPathComponent().appendingPathComponent(b.folder, isDirectory: true)
        try? fm.removeItem(at: final)
        do {
            try fm.moveItem(at: dir, to: final)
            status[slug]?.finishing = true
            onBookReady?()
        } catch {
            failed(slug: slug, message: error.localizedDescription)
        }
    }

    final class SessionDelegate: NSObject, URLSessionDownloadDelegate {
        weak var owner: CatalogDownloader?
        init(owner: CatalogDownloader) { self.owner = owner }

        private func parts(_ t: URLSessionTask) -> (String, String)? {
            guard let d = t.taskDescription?.split(separator: "|", maxSplits: 1), d.count == 2 else { return nil }
            return (String(d[0]), String(d[1]))
        }

        func urlSession(_ s: URLSession, downloadTask t: URLSessionDownloadTask, didFinishDownloadingTo location: URL) {
            guard let (slug, name) = parts(t) else { return }
            if let http = t.response as? HTTPURLResponse, http.statusCode != 200 {
                Task { @MainActor in self.owner?.failed(slug: slug, message: "Server said \(http.statusCode) for \(name).") }
                return
            }
            // Must move before returning; the system deletes `location` afterwards.
            let docs = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
            let folder = CatalogBook.bundled().first { $0.slug == slug }?.folder ?? slug
            let dir = docs.appendingPathComponent(folder + ".part", isDirectory: true)
            try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            let dest = dir.appendingPathComponent(name)
            try? FileManager.default.removeItem(at: dest)
            do { try FileManager.default.moveItem(at: location, to: dest) }
            catch { Task { @MainActor in self.owner?.failed(slug: slug, message: error.localizedDescription) }; return }
            Task { @MainActor in self.owner?.finishIfComplete(slug) }
        }

        func urlSession(_ s: URLSession, downloadTask t: URLSessionDownloadTask, didWriteData: Int64, totalBytesWritten: Int64, totalBytesExpectedToWrite: Int64) {
            guard let (slug, _) = parts(t) else { return }
            Task { @MainActor in self.owner?.progress(slug: slug) }
        }

        func urlSession(_ s: URLSession, task t: URLSessionTask, didCompleteWithError error: Error?) {
            guard let error, (error as NSError).code != NSURLErrorCancelled, let (slug, _) = parts(t) else { return }
            Task { @MainActor in self.owner?.failed(slug: slug, message: error.localizedDescription) }
        }

        func urlSessionDidFinishEvents(forBackgroundURLSession s: URLSession) {
            Task { @MainActor in self.owner?.backgroundCompletion?(); self.owner?.backgroundCompletion = nil }
        }
    }
}

/// Delivers background download events when iOS relaunches the app for them.
final class AppDelegate: NSObject, UIApplicationDelegate {
    static var pendingBackgroundCompletion: (() -> Void)?
    func application(_ application: UIApplication, handleEventsForBackgroundURLSession identifier: String, completionHandler: @escaping () -> Void) {
        AppDelegate.pendingBackgroundCompletion = completionHandler
    }
}
