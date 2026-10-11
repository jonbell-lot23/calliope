import XCTest
@testable import Calliope

final class ImportTests: XCTestCase {
    var root: URL!
    var paths: AppPaths { AppPaths(root: root) }

    override func setUpWithError() throws {
        root = FileManager.default.temporaryDirectory.appendingPathComponent("calliope-tests-\(UUID().uuidString)")
        try paths.prepare()
    }
    override func tearDownWithError() throws { try? FileManager.default.removeItem(at: root) }

    func fixtures() -> [URL] {
        let b = Bundle(for: Self.self)
        return [b.url(forResource: "sample", withExtension: "pdf")!, b.url(forResource: "sample", withExtension: "mp3")!,
                b.url(forResource: "sample.words", withExtension: "json")!]
    }

    func testStageInspectCommit() async throws {
        let imp = ImportCoordinator(paths: paths)
        let d = try await imp.stage(fixtures()) { _ in }
        XCTAssertEqual(d.pdf?.pageCount, 1, "sample is one page") // adjust if the sample changes
        XCTAssertEqual(d.audio.count, 1)
        XCTAssertEqual(d.audio[0].duration ?? 0, 81.27, accuracy: 0.2)
        XCTAssertNotNil(d.alignment)
        XCTAssertTrue(d.warnings.contains { $0.contains("outside the audio") })
        XCTAssertTrue(d.needsEditionConfirmation)
        XCTAssertEqual(d.pdf?.sha256.count, 64)

        let book = try imp.commit(d)
        let folder = paths.folder(for: book.id)
        for a in book.allAssets { XCTAssertTrue(FileManager.default.fileExists(atPath: folder.appendingPathComponent(a.relativePath).path)) }
        XCTAssertFalse(FileManager.default.fileExists(atPath: d.stagingDir.path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: folder.appendingPathComponent(ImportCoordinator.manifestName).path))
    }

    func testCancelledStageLeavesNothing() async throws {
        let imp = ImportCoordinator(paths: paths)
        let task = Task { try await imp.stage(self.fixtures()) { _ in } }
        task.cancel()
        _ = try? await task.value
        let staged = try FileManager.default.contentsOfDirectory(atPath: paths.staging.path)
        XCTAssertTrue(staged.isEmpty)
        XCTAssertTrue(try FileManager.default.contentsOfDirectory(atPath: paths.books.path).isEmpty)
    }

    func testUnusableFilesAreRejected() async throws {
        let junk = root.appendingPathComponent("notes.txt")
        try Data("hello".utf8).write(to: junk)
        do { _ = try await ImportCoordinator(paths: paths).stage([junk]) { _ in }; XCTFail() } catch {}
        XCTAssertTrue(try FileManager.default.contentsOfDirectory(atPath: paths.staging.path).isEmpty)
    }

    func testMalformedAlignmentIsOmittedButBookStillImports() async throws {
        let bad = root.appendingPathComponent("broken.words.json")
        try Data("{\"words\": 7}".utf8).write(to: bad)
        let d = try await ImportCoordinator(paths: paths).stage(Array(fixtures().prefix(2)) + [bad]) { _ in }
        XCTAssertNil(d.alignment)
        XCTAssertNotNil(d.pdf); XCTAssertEqual(d.audio.count, 1)
        XCTAssertTrue(d.warnings.contains { $0.contains("left out") })
    }

    @MainActor
    func testRecoveryRestoresCommittedFolderAndClearsStaging() async throws {
        let imp = ImportCoordinator(paths: paths)
        let d = try await imp.stage(fixtures()) { _ in }
        let book = try imp.commit(d)              // crash here: files moved, metadata never saved
        let orphan = paths.staging.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: orphan, withIntermediateDirectories: true)
        let store = LibraryStore(paths: paths)    // next launch
        XCTAssertEqual(store.books.map(\.id), [book.id])
        XCTAssertFalse(FileManager.default.fileExists(atPath: orphan.path))
    }

    @MainActor
    func testRemoveKeepsARecoveryCopyAndNeverTouchesTheSource() async throws {
        let src = fixtures()
        let imp = ImportCoordinator(paths: paths)
        let book = try imp.commit(try await imp.stage(src) { _ in })
        let store = LibraryStore(paths: paths)
        store.remove(book.id)
        XCTAssertTrue(store.books.isEmpty)
        XCTAssertTrue(FileManager.default.fileExists(atPath: paths.trash.appendingPathComponent(book.id.uuidString).path))
        for u in src { XCTAssertTrue(FileManager.default.fileExists(atPath: u.path)) }
    }

    func testAudioOrderingPrefersTranscriptThenNatural() {
        func f(_ n: String) -> ImportDraft.File { .init(role: .audio, stagedURL: URL(fileURLWithPath: "/x/\(n)"), originalFilename: n, byteCount: 1, sha256: n) }
        let files = ["Track 10.mp3", "Track 2.mp3", "Track 1.mp3"].map(f)
        XCTAssertEqual(ImportCoordinator.ordered(files, transcriptNames: nil).map(\.originalFilename), ["Track 1.mp3", "Track 2.mp3", "Track 10.mp3"])
        XCTAssertEqual(ImportCoordinator.ordered(files, transcriptNames: ["Track 2.mp3", "Track 1.mp3", "Track 10.mp3"]).map(\.originalFilename),
                       ["Track 2.mp3", "Track 1.mp3", "Track 10.mp3"])
        // A name that doesn't match falls back to natural order.
        XCTAssertEqual(ImportCoordinator.ordered(files, transcriptNames: ["a", "b", "c"]).map(\.originalFilename).first, "Track 1.mp3")
    }

    func testWriterDropsOlderRevisions() async throws {
        let w = LibraryWriter(url: paths.libraryFile)
        var newer = LibraryFile(); newer.lastQuery = "newer"
        var older = LibraryFile(); older.lastQuery = "older"
        try await w.write(newer, revision: 5)
        try await w.write(older, revision: 4)
        let f = try JSONDecoder.iso.decode(LibraryFile.self, from: Data(contentsOf: paths.libraryFile))
        XCTAssertEqual(f.lastQuery, "newer")
    }
}
