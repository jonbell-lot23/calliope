import XCTest
@testable import Calliope

final class MyTasteTests: XCTestCase {
    let bundle = #"""
    {"generated":"2026-12-25T12:33:08Z","items":{
      "movie":[{"id":"a","type":"movie","title":"Punch-Drunk Love","year":2002},{"id":"b","type":"movie","title":"Inception","year":2010},{"id":"c","type":"movie","title":"Unseen","year":2020}],
      "music":[{"id":"m1","type":"music","title":"Phish","affinity":32902},{"id":"m2","type":"music","title":"Quiet One","affinity":1}],
      "book":[{"id":"k","type":"book","title":"Columbine","author":"Dave Cullen","watchlist":true}]},
     "ratings":{"movie":{"a":[{"ratings":{"enjoyment":5},"notes":"Self-deception, played sweet."}],"b":[{"letterboxd_rating":2.0}]},
                "book":{"k":[{"ratings":{"enjoyment":4}}]}}}
    """#

    func testParsesRatingsNotesAndTrims() throws {
        let t = try XCTUnwrap(MyTaste.parse(bundle: Data(bundle.utf8), profile: "LOVES: interiority"))
        XCTAssertNil(t.items.first { $0.title == "Unseen" }, "unrated, unnoted movies are dropped")
        XCTAssertEqual(t.items.first { $0.title == "Punch-Drunk Love" }?.rating, 5)
        XCTAssertEqual(t.items.first { $0.title == "Inception" }?.rating, 2)
        XCTAssertEqual(t.items.first { $0.title == "Columbine" }?.creator, "Dave Cullen")
        XCTAssertNotNil(t.items.first { $0.title == "Quiet One" }, "top 150 artists kept")
        let s = t.summary(compact: false)
        XCTAssertTrue(s.hasPrefix("LOVES: interiority"))
        XCTAssertTrue(s.contains("- Punch-Drunk Love (2002) [5/5] — Self-deception, played sweet."))
        XCTAssertTrue(s.contains("Didn't like:\n- Inception (2010) [2/5]"))
        XCTAssertTrue(s.contains("Music (most played artists): Phish, Quiet One"))
        XCTAssertTrue(t.search("self deception").contains("Punch-Drunk Love"))
        XCTAssertTrue(t.search("nothing here").hasPrefix("Nothing in MyTaste"))
    }

    func testProfileFromRoute() {
        let src = "const X = 1;\nconst TASTE_PROFILE = `\nJon's profile\nLOVES: craft\n`;\nconst Y = 2;"
        XCTAssertEqual(MyTaste.profile(fromRoute: src), "Jon's profile\nLOVES: craft")
    }
}
