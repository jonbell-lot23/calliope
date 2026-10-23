import XCTest
@testable import Calliope

/// The session coordinator over a real imported book and player, for rules the pure reducer can't see.
@MainActor
final class ReaderSessionTests: XCTestCase {
    var root: URL!
    var paths: AppPaths { AppPaths(root: root) }

    override func setUp() async throws {
        root = FileManager.default.temporaryDirectory.appendingPathComponent("calliope-session-\(UUID().uuidString)")
        try paths.prepare()
    }
    override func tearDown() async throws { try? FileManager.default.removeItem(at: root) }

    func openSample() async throws -> (ReaderSession, LibraryStore) {
        let b = Bundle(for: Self.self)
        let files = [b.url(forResource: "sample", withExtension: "pdf")!, b.url(forResource: "sample", withExtension: "mp3")!,
                     b.url(forResource: "sample.words", withExtension: "json")!]
        let imp = ImportCoordinator(paths: paths)
        let book = try imp.commit(try await imp.stage(files) { _ in })
        let store = LibraryStore(paths: paths)
        store.add(book)
        let s = ReaderSession(book: book, store: store, player: PlaybackController())
        s.load { true }
        for _ in 0..<200 where s.isLoading { try await Task.sleep(for: .milliseconds(50)) }
        XCTAssertFalse(s.isLoading)
        XCTAssertNil(s.loadError)
        return (s, store)
    }

    func testPlayAfterALapsedSleepTimerStillPlays() async throws {
        let (s, _) = try await openSample()
        defer { s.close() }
        s.setSleep(until: Date().addingTimeInterval(-1)) // ran out while suspended, unnoticed
        s.send(.togglePlay)
        XCTAssertTrue(s.state.wantsPlay, "the first Play after the timer lapsed must not be swallowed")
        XCTAssertNil(s.sleepDeadline)
    }

    func testToggleAtTheMomentTheTimerEndsDoesNotRestart() async throws {
        let (s, _) = try await openSample()
        defer { s.close() }
        s.send(.play)
        s.setSleep(until: Date().addingTimeInterval(-1))
        s.send(.togglePlay)
        XCTAssertFalse(s.state.wantsPlay)
        XCTAssertNil(s.sleepDeadline)
    }
}
