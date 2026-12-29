import XCTest
@testable import Calliope

final class TasteHistoryTests: XCTestCase {
    func testKeepsTheNewestAndMergesDevices() {
        var a = TasteHistory()
        let t0 = Date(timeIntervalSince1970: 1_000)
        a.append((0..<(TasteHistory.limit + 5)).map { .init(role: $0 % 2 == 0 ? .me : .calliope, text: "m\($0)", at: t0.addingTimeInterval(Double($0))) })
        XCTAssertEqual(a.entries.count, TasteHistory.limit)
        XCTAssertEqual(a.entries.first?.text, "m5")
        var b = TasteHistory(); b.append([.init(role: .me, text: "from phone", at: t0.addingTimeInterval(10_000))])
        b.clearedAt = t0.addingTimeInterval(9_000)
        let m = a.merged(with: b)
        XCTAssertEqual(m.entries.last?.text, "from phone")
        XCTAssertEqual(m.clearedAt, b.clearedAt)
        XCTAssertEqual(m.entries.count, TasteHistory.limit)
    }

    func testRecapIsTheLastFewInOrder() {
        var h = TasteHistory()
        h.append([.init(role: .me, text: "old", at: .init(timeIntervalSince1970: 1)),
                  .init(role: .me, text: "I'm enjoying Tomorrow, and Tomorrow", at: .init(timeIntervalSince1970: 2)),
                  .init(role: .calliope, text: "Try Sea of Tranquility.", at: .init(timeIntervalSince1970: 3))])
        XCTAssertEqual(h.recap(maxEntries: 2), "Reader: I'm enjoying Tomorrow, and Tomorrow\nYou: Try Sea of Tranquility.")
    }

    func testOpenLibraryResultsReadCleanly() {
        let json = #"{"docs":[{"title":"Sea of Tranquility","author_name":["Emily St. John Mandel"],"first_publish_year":2022,"subject":["Time travel","nyt:hardcover-fiction=2022-04-24","Fiction, science fiction, general","Pandemics"],"ratings_average":3.9,"ratings_count":120}]}"#
        let books = BookLookup.parse(Data(json.utf8))
        XCTAssertEqual(books.first?.subjects, ["Time travel", "Fiction, science fiction, general", "Pandemics"])
        XCTAssertEqual(BookLookup.describe(books), "- Sea of Tranquility by Emily St. John Mandel (2022); rated 3.9 by 120 readers; Time travel, Fiction, science fiction, general, Pandemics")
    }
}

@MainActor final class TasteWaitingTests: XCTestCase {
    func testWritingWhileNoModelIsKeptAndWaits() {
        let chat = TasteChat()
        chat.showForPreview([], engine: .unavailable("not ready"))
        chat.send("I love books where the narrator is funny and a bit unreliable")
        XCTAssertEqual(chat.messages.map(\.text), ["I love books where the narrator is funny and a bit unreliable"])
        XCTAssertEqual(chat.waiting, "I love books where the narrator is funny and a bit unreliable")
        XCTAssertFalse(chat.busy)
        XCTAssertEqual(chat.memory.current.map(\.text), ["I love books where the narrator is funny and a bit unreliable"])
    }
}
