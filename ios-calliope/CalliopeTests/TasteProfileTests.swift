import XCTest
@testable import Calliope

final class TasteProfileTests: XCTestCase {
    private let src = #"""
    export const books: Book[] = [
      { title: "A Loved Memoir", author: "Ann Author", source: "apple", status: "read", rating: 5, genrePrimary: "memoir", genreSecondary: "food", themes: ["identity", "family"], vibe: "warm funny", energyLevel: "low", whyRead: "Voice-driven and \"honest\".", goodreadsUrl: "https://x" },
      { title: "Fine Novel", author: "Bo Writer", source: "kobo", status: "read", rating: 3, genrePrimary: "", genreSecondary: "", themes: [], vibe: "", energyLevel: "", whyRead: "", goodreadsUrl: "https://x" },
      { title: "Someday", author: "Cy Later", source: "apple", status: "unread", rating: 0, genrePrimary: "essays", genreSecondary: "", themes: ["work"], vibe: "", energyLevel: "", whyRead: "", goodreadsUrl: "https://x" },
    ];
    """#

    func testParsesReadAndUnreadWithNotes() {
        let b = CollectionBook.parse(src)
        XCTAssertEqual(b.count, 3)
        XCTAssertEqual(b[0].title, "A Loved Memoir")
        XCTAssertTrue(b[0].read)
        XCTAssertEqual(b[0].rating, 5)
        XCTAssertEqual(b[0].genre, "memoir, food")
        XCTAssertEqual(b[0].themes, ["identity", "family"])
        XCTAssertEqual(b[0].vibe, "warm funny")
        XCTAssertEqual(b[0].why, "Voice-driven and \"honest\".")
        // Empty fields are absent, not empty strings.
        XCTAssertNil(b[1].genre); XCTAssertNil(b[1].themes); XCTAssertNil(b[1].vibe); XCTAssertNil(b[1].why)
        XCTAssertFalse(b[2].read)
        XCTAssertEqual(b[2].themes, ["work"])
    }

    func testTextGroundsTheModel() {
        var cal = Calendar(identifier: .gregorian); cal.timeZone = TimeZone(identifier: "UTC")!
        var p = TasteProfile()
        p.asOf = cal.date(from: DateComponents(year: 2026, month: 12, day: 21))!
        p.collection = CollectionBook.parse(src)
        p.library = [.init(title: "Now Reading", author: "Di Current", finishedOn: nil, progress: 0.42, minutes: 95,
                           lastRead: p.asOf, listenShare: 0.9)]
        p.minutesLast30 = 300; p.daysLast30 = 12; p.streak = 4
        let full = p.text(.full, calendar: cal)
        XCTAssertTrue(full.contains("Today is 21 Dec 2026."))
        XCTAssertTrue(full.contains("- A Loved Memoir by Ann Author [5/5] — memoir, food; themes: identity, family; vibe: warm funny"))
        XCTAssertTrue(full.contains("- Fine Novel by Bo Writer [3/5]"))
        // Loved before also read.
        XCTAssertLessThan(full.range(of: "A Loved Memoir")!.lowerBound, full.range(of: "Fine Novel")!.lowerBound)
        XCTAssertTrue(full.contains("ON THEIR TO-READ LIST:\n- Someday by Cy Later — essays; themes: work"))
        XCTAssertTrue(full.contains("- Now Reading by Di Current; 42% through; 1 h 35 min spent; mostly listened; last opened 21 Dec 2026"))
        XCTAssertTrue(full.contains("5 h of reading over the last 30 days, on 12 of them; a 4-day reading streak going"))
        let compact = p.text(.compact, calendar: cal)
        XCTAssertFalse(compact.contains("vibe:"))
        XCTAssertTrue(compact.contains("- A Loved Memoir by Ann Author [5/5] — memoir, food"))
    }

    func testSharedShelfBecomesCollection() {
        let shelf = SharedShelf(books: [.init(title: "Old Shelf", author: "No Rating", group: "Liked"),
                                        .init(title: "New Shelf", author: "Rated", group: "Loved", rating: 5, genre: "memoir")],
                                toRead: [.init(title: "Later", author: "Some One", group: "To read")])
        let c = shelf.collection
        XCTAssertEqual(c.map(\.rating), [4, 5, 0])
        XCTAssertEqual(c.map(\.read), [true, true, false])
        XCTAssertEqual(c[1].genre, "memoir")
        // Shelves written before the notes still decode.
        let old = #"{"version":1,"books":[{"title":"T","author":"A","group":"Loved"}]}"#
        XCTAssertEqual(try JSONDecoder().decode(SharedShelf.self, from: Data(old.utf8)).collection.first?.rating, 5)
    }
}
