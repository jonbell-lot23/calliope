#if os(macOS)
import XCTest
import SwiftUI
@testable import Calliope

/// Renders the taste page to PNGs in $TASTE_SHOTS for a look; skipped without it.
@MainActor final class TasteSnapshotTests: XCTestCase {
    func testRender() throws {
        guard let dir = ProcessInfo.processInfo.environment["TASTE_SHOTS"] ?? (FileManager.default.fileExists(atPath: "/private/tmp/claude-501/s/015540443702/scratchpad/shots") ? "/private/tmp/claude-501/s/015540443702/scratchpad/shots" : nil) else { throw XCTSkip("no TASTE_SHOTS") }
        let full = TasteChat()
        full.showForPreview([
            .init(role: .me, text: "I loved Fresh Off the Boat. What else has that voice?"),
            .init(role: .calliope, text: "You keep rating **voice-driven memoirs** highest: Fresh Off the Boat, and the others you gave 5/5 share swagger plus vulnerability.\n\n- *Crying in H Mart* by Michelle Zauner: food, family, grief, very funny in places.\n- *Born a Crime* by Trevor Noah: the same outsider wit."),
            .init(role: .me, text: "I can't stand slow literary fantasy."),
            .init(role: .calliope, text: "Noted. I'll steer clear of it."),
        ])
        let empty = TasteChat(); empty.showForPreview([])
        let waiting = TasteChat(); waiting.showForPreview([], engine: .unavailable(TasteChat.downloading))
        for (name, chat) in [("conversation", full), ("empty", empty), ("downloading", waiting)] {
            let view = VStack(alignment: .leading, spacing: 14) {
                ForEach(chat.messages) { TasteBubble(message: $0, busy: false, size: 17) }
            }.frame(width: 640).padding(30).background(Theme.paper)
            let r = ImageRenderer(content: view); r.scale = 1
            guard let img = r.nsImage, let tiff = img.tiffRepresentation, let rep = NSBitmapImageRep(data: tiff),
                  let png = rep.representation(using: .png, properties: [:]) else { XCTFail("render"); continue }
            try png.write(to: URL(fileURLWithPath: dir).appendingPathComponent("\(name).png"))
        }
    }
}
#endif
