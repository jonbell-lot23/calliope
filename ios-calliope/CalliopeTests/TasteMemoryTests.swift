import XCTest
@testable import Calliope

final class TasteMemoryTests: XCTestCase {
    func testRemembersOnceAndForgetsAcrossDevices() throws {
        var mac = TasteMemory()
        XCTAssertTrue(mac.remember("Loves voice-driven memoirs"))
        XCTAssertFalse(mac.remember("loves voice driven memoirs!"))
        var phone = TasteMemory()
        phone.remember("Can't stand slow fantasy")
        var both = mac.merged(with: phone)
        XCTAssertEqual(both.current.map(\.text), ["Loves voice-driven memoirs", "Can't stand slow fantasy"])
        both.forget(both.current[0].id)
        // A forgotten note doesn't come back from the device that still has it.
        XCTAssertEqual(both.merged(with: mac).current.map(\.text), ["Can't stand slow fantasy"])
    }

    func testSavesMergingWithTheFile() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString).appendingPathComponent("taste/notes.json")
        var a = TasteMemory(); a.remember("Likes short books lately")
        a.save(to: url)
        var b = TasteMemory(); b.remember("Rereads Pratchett every winter")
        let written = b.save(to: url)
        XCTAssertEqual(Set(written.current.map(\.text)), ["Likes short books lately", "Rereads Pratchett every winter"])
        XCTAssertEqual(Set(TasteMemory.load(from: url).current.map(\.id)), Set(written.current.map(\.id)))
    }

    func testKeepsStatementsNotQuestions() {
        XCTAssertTrue(TasteMemory.worthKeeping("I love books where the narrator is funny and a bit unreliable"))
        XCTAssertFalse(TasteMemory.worthKeeping("What should I read next?"))
        XCTAssertFalse(TasteMemory.worthKeeping("Recommend me something short"))
        XCTAssertFalse(TasteMemory.worthKeeping("ok thanks"))
    }

    func testNotesComeFirstInTheProfile() {
        var p = TasteProfile()
        p.notes = (1...15).map { "note \($0)" }
        p.collection = [CollectionBook(title: "T", author: "A", read: true, rating: 5)]
        let compact = p.text(.compact)
        XCTAssertFalse(compact.contains("- note 3\n"))
        XCTAssertTrue(compact.contains("- note 15"))
        XCTAssertLessThan(compact.range(of: "WHAT THE READER HAS TOLD YOU")!.lowerBound, compact.range(of: "BOOKS THE READER HAS READ")!.lowerBound)
        XCTAssertTrue(p.text(.full).contains("- note 1\n"))
    }
}
