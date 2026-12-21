import AppKit
import Foundation

/// Brings in places from Calliope on the iPhone. Copies of other devices' library.json live in
/// Application Support/Calliope/Other Devices/<device>.json (never in the repository). A book with no real
/// progress on this Mac takes the furthest place silently, as the web reader's "Picked up where you left
/// off" does; a book with its own progress gets a "Pick up at …" offer instead of a jump.
@MainActor
enum PlaceSyncer {
    static func folder(_ paths: AppPaths) -> URL { paths.root.appendingPathComponent("Other Devices", isDirectory: true) }

    /// Reads the copies and applies them. Returns one line per book that changed or has an offer.
    @discardableResult
    static func apply(model: AppModel, ui: ReaderUI) -> [String] {
        let dir = folder(model.store.paths)
        let files = ((try? FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil)) ?? [])
            .filter { $0.pathExtension == "json" }
        let others = files.compactMap { u -> (source: String, file: LibraryFile)? in
            guard let d = try? Data(contentsOf: u), let f = PlaceSync.decode(d) else { return nil }
            return (u.deletingPathExtension().lastPathComponent, f)
        }
        guard !others.isEmpty else { return [] }
        var report: [String] = []
        ui.pickUp = [:]
        for (id, place) in PlaceSync.furthest(for: model.store.books, in: others) {
            guard let book = model.store.book(id) else { continue }
            ui.elsewhere[id] = (place.source, place.state.updatedAt)
            // The other device's furthest place counts as yours here too.
            var raised = model.store.state(for: id)
            let before = raised.furthest
            raised.raiseFurthest(with: place.state)
            if raised.furthest != before {
                var keep = model.store.state(for: id)
                keep.furthest = raised.furthest
                model.store.setState(keep, immediately: true)
            }
            let mine = model.store.states[id]
            let pct = Int((place.fraction * 100).rounded())
            if !PlaceSync.hasRealProgress(mine) {
                adopt(place, model: model)
                report.append("\(book.title): picked up at \(pct)% from \(place.source)")
            } else if let mine, place.fraction > PlaceSync.fraction(mine, book: book) + 0.005 {
                ui.pickUp[id] = place
                report.append("\(book.title): \(place.source) is further on (\(pct)%)")
            }
        }
        return report
    }

    /// Takes the other device's place (reading place, narrator, mode, speed), keeping this Mac's
    /// sync correction and recent places. An open copy of the book is reopened so it can't save over it.
    static func adopt(_ place: OutsidePlace, model: AppModel) {
        let id = place.state.bookID
        var s = model.store.state(for: id)
        s.reading = place.state.reading
        s.narratorTime = place.state.narratorTime
        s.mode = place.state.mode
        s.follow = true
        s.speed = place.state.speed
        s.correction = place.state.correction
        let reopen = model.session?.book.id == id
        if reopen { model.closeSession() }
        model.store.setState(s, immediately: true)
        if reopen { model.selectedBook = nil; model.selectedBook = id }
    }

    /// Copies library.json from every connected iPhone with Calliope (read-only on the phone),
    /// using Xcode's devicectl. Returns what happened, for the person.
    nonisolated static func fetchFromPhones(into dir: URL) async -> String {
        let tmp = FileManager.default.temporaryDirectory.appendingPathComponent("calliope-devices-\(UUID().uuidString).json")
        defer { try? FileManager.default.removeItem(at: tmp) }
        guard run(["devicectl", "list", "devices", "--json-output", tmp.path]) == 0,
              let data = try? Data(contentsOf: tmp),
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let devices = (json["result"] as? [String: Any])?["devices"] as? [[String: Any]]
        else { return "Couldn’t list devices. Is Xcode installed?" }
        let phones = devices.compactMap { d -> (String, String)? in
            let props = d["deviceProperties"] as? [String: Any]
            let hw = d["hardwareProperties"] as? [String: Any]
            let conn = d["connectionProperties"] as? [String: Any]
            guard (hw?["platform"] as? String) == "iOS", (hw?["reality"] as? String) == "physical",
                  (conn?["tunnelState"] as? String) == "connected",
                  let id = d["identifier"] as? String else { return nil }
            return ((props?["name"] as? String) ?? "iPhone", id)
        }
        guard !phones.isEmpty else { return "No iPhone is connected. Unlock it, keep it nearby, and try again." }
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        var got: [String] = []
        for (name, id) in phones {
            let safe = ImportCoordinator.safeName(name)
            let dest = dir.appendingPathComponent(safe + ".json")
            let part = dir.appendingPathComponent(safe + ".json.part")
            try? FileManager.default.removeItem(at: part)
            let rc = run(["devicectl", "device", "copy", "from", "--device", id, "--domain-type", "appDataContainer",
                          "--domain-identifier", "com.lot23.calliope", "--source", "Library/Application Support/Calliope/library.json",
                          "--destination", part.path])
            if rc == 0, let d = try? Data(contentsOf: part), PlaceSync.decode(d) != nil {
                try? FileManager.default.removeItem(at: dest)
                try? FileManager.default.moveItem(at: part, to: dest)
                got.append(name)
            } else {
                try? FileManager.default.removeItem(at: part)
            }
        }
        return got.isEmpty ? "Couldn’t read Calliope on \(phones.map(\.0).joined(separator: ", ")). Unlock the phone and try again."
                           : "Read places from \(got.joined(separator: ", "))."
    }

    nonisolated private static func run(_ args: [String]) -> Int32 {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/usr/bin/xcrun")
        p.arguments = args
        p.standardOutput = FileHandle.nullDevice
        p.standardError = FileHandle.nullDevice
        do { try p.run() } catch { return -1 }
        p.waitUntilExit()
        return p.terminationStatus
    }
}
