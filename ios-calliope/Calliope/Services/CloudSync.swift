import Foundation
import Observation

/// Keeps places and reading activity in step across your devices through iCloud Drive. Each device writes only
/// its own files, Sync/places/<device>.json and Sync/activity/<device>/YYYY-MM.jsonl, and reads everyone
/// else's; PlaceMerge decides what to do with them. Watches the folder so changes arrive while the app is open.
@MainActor @Observable
final class CloudSync {
    nonisolated static let containerID = "iCloud.com.lot23.calliope"

    /// Nil until iCloud answers; stays nil when iCloud Drive is off or the user isn't signed in.
    private(set) var root: URL?
    private(set) var status = "Not connected"
    /// Device names seen, for "on your iPhone" wording.
    private(set) var otherDevices: [String: String] = [:]

    @ObservationIgnored let deviceID: String
    @ObservationIgnored let deviceName: String
    @ObservationIgnored let platform: String
    @ObservationIgnored private weak var store: LibraryStore?
    @ObservationIgnored private weak var activity: ActivityStore?
    @ObservationIgnored private var query: NSMetadataQuery?
    @ObservationIgnored private var publishTask: Task<Void, Never>?
    @ObservationIgnored private var observers: [NSObjectProtocol] = []
    /// What to do with what other devices said; the app decides how (adopt, offer, raise furthest).
    @ObservationIgnored var onMerge: (([UUID: PlaceMerge.Result], [UUID: (source: String, date: Date)]) -> Void)?

    init(store: LibraryStore, activity: ActivityStore?, deviceName: String, platform: String, root: URL? = nil) {
        self.store = store
        self.activity = activity
        self.deviceName = deviceName
        self.platform = platform
        let d = UserDefaults.standard
        if let id = d.string(forKey: "syncDeviceID") { deviceID = id } else {
            let id = UUID().uuidString
            d.set(id, forKey: "syncDeviceID")
            deviceID = id
        }
        if let root { self.root = root; status = "Local folder" }
    }

    /// Finds the iCloud folder (off the main thread, as Apple asks), then publishes, pulls and starts watching.
    func start() {
        store?.onSave = { [weak self] in self?.schedulePublish() }
        guard root == nil else { publishNow(); pull(); return }
        Task { [weak self] in
            let url = await Task.detached { FileManager.default.url(forUbiquityContainerIdentifier: CloudSync.containerID) }.value
            guard let self else { return }
            guard let url else { self.status = "iCloud Drive is off or not signed in"; return }
            let r = url.appendingPathComponent("Documents/Sync", isDirectory: true)
            try? FileManager.default.createDirectory(at: r.appendingPathComponent("places"), withIntermediateDirectories: true)
            self.root = r
            self.status = "Syncing with iCloud"
            self.publishNow()
            self.pull()
            self.watch()
            // Another look once iCloud has had a moment to bring down the other device's newest place.
            try? await Task.sleep(for: .seconds(6))
            self.pull()
        }
    }

    // MARK: publishing

    func schedulePublish() {
        publishTask?.cancel()
        publishTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(3))
            guard !Task.isCancelled else { return }
            self?.publishNow()
        }
    }

    func publishNow() {
        guard let root, let store else { return }
        let places = DevicePlaces(deviceID: deviceID, deviceName: deviceName, platform: platform,
                                  books: store.books, states: store.states)
        let url = root.appendingPathComponent("places/\(deviceID).json")
        let journalDir = activity?.journal.dir
        let activityDir = root.appendingPathComponent("activity/\(deviceID)", isDirectory: true)
        Task.detached(priority: .utility) {
            guard let data = try? JSONEncoder.iso.encode(places) else { return }
            Self.coordinatedWrite(data, to: url)
            // Activity: copy this device's month files across when they've changed.
            guard let journalDir else { return }
            let fm = FileManager.default
            try? fm.createDirectory(at: activityDir, withIntermediateDirectories: true)
            for f in (try? fm.contentsOfDirectory(at: journalDir, includingPropertiesForKeys: [.contentModificationDateKey])) ?? []
            where f.pathExtension == "jsonl" {
                let dest = activityDir.appendingPathComponent(f.lastPathComponent)
                let a = (try? f.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate ?? .distantPast
                let b = (try? dest.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate ?? .distantPast
                if a > b, let d = try? Data(contentsOf: f) { Self.coordinatedWrite(d, to: dest) }
            }
        }
    }

    nonisolated private static func coordinatedWrite(_ data: Data, to url: URL) {
        var err: NSError?
        NSFileCoordinator().coordinate(writingItemAt: url, options: .forReplacing, error: &err) { u in
            try? data.write(to: u, options: .atomic)
        }
    }

    nonisolated private static func coordinatedRead(_ url: URL) -> Data? {
        var out: Data?, err: NSError?
        NSFileCoordinator().coordinate(readingItemAt: url, options: [], error: &err) { u in out = try? Data(contentsOf: u) }
        return out
    }

    // MARK: pulling

    /// Reads every other device's places and activity and hands the merge to the app.
    func pull() {
        guard let root, let store else { return }
        let books = store.books
        let mine = deviceID
        Task { [weak self] in
            let (others, sessions) = await Task.detached(priority: .utility) { () -> ([DevicePlaces], [ReadingSession]) in
                let fm = FileManager.default
                let placesDir = root.appendingPathComponent("places")
                var others: [DevicePlaces] = []
                var sessions: [ReadingSession] = []
                for f in (try? fm.contentsOfDirectory(at: placesDir, includingPropertiesForKeys: nil)) ?? [] {
                    let name = f.lastPathComponent
                    // Files not yet downloaded show up as ".<name>.icloud" placeholders.
                    if name.hasSuffix(".icloud") { try? fm.startDownloadingUbiquitousItem(at: f); continue }
                    guard f.pathExtension == "json", f.deletingPathExtension().lastPathComponent != mine,
                          let d = Self.coordinatedRead(f), let p = try? JSONDecoder.iso.decode(DevicePlaces.self, from: d) else { continue }
                    others.append(p)
                    let adir = root.appendingPathComponent("activity/\(p.deviceID)")
                    var remote: [ReadingSession] = []
                    for a in (try? fm.contentsOfDirectory(at: adir, includingPropertiesForKeys: nil)) ?? [] {
                        if a.lastPathComponent.hasSuffix(".icloud") { try? fm.startDownloadingUbiquitousItem(at: a); continue }
                        if a.pathExtension == "jsonl", let d = Self.coordinatedRead(a) { remote += ActivityJournal.parse(d) }
                    }
                    // Later lines supersede earlier ones for the same session.
                    var latest: [UUID: ReadingSession] = [:]
                    for s in remote { latest[s.id] = s }
                    sessions += PlaceMerge.sessions(Array(latest.values), from: p, books: books)
                }
                return (others, sessions)
            }.value
            guard let self, let store = self.store else { return }
            var results: [UUID: PlaceMerge.Result] = [:]
            var seen: [UUID: (source: String, date: Date)] = [:]
            for b in store.books {
                var remotes: [(source: String, state: ReadingState)] = []
                for p in others {
                    for e in p.books where PlaceMerge.matches(e, b) {
                        remotes.append((p.deviceName, PlaceMerge.translate(e, for: b)))
                    }
                }
                if let newest = remotes.max(by: { $0.state.updatedAt < $1.state.updatedAt }) {
                    seen[b.id] = (newest.source, newest.state.updatedAt)
                }
                let r = PlaceMerge.merge(local: store.states[b.id], book: b, remotes: remotes)
                if !r.isEmpty { results[b.id] = r }
            }
            self.otherDevices = Dictionary(others.map { ($0.deviceID, $0.deviceName) }, uniquingKeysWith: { a, _ in a })
            self.activity?.setRemote(sessions)
            self.onMerge?(results, seen)
        }
    }

    // MARK: watching

    private func watch() {
        guard query == nil else { return }
        let q = NSMetadataQuery()
        q.searchScopes = [NSMetadataQueryUbiquitousDocumentsScope]
        q.predicate = NSPredicate(format: "%K LIKE '*.json*'", NSMetadataItemFSNameKey)
        let center = NotificationCenter.default
        for name in [Notification.Name.NSMetadataQueryDidFinishGathering, .NSMetadataQueryDidUpdate] {
            observers.append(center.addObserver(forName: name, object: q, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.pull() }
            })
        }
        q.start()
        query = q
    }
}
