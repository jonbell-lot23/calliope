import Foundation
#if canImport(UIKit)
import UIKit
/// The image type of whichever platform this target builds for.
typealias PlatformImage = UIImage
#else
import AppKit
typealias PlatformImage = NSImage

extension NSImage {
    /// Matches UIImage's API so the cover cache is shared code.
    func jpegData(compressionQuality q: CGFloat) -> Data? {
        guard let tiff = tiffRepresentation, let rep = NSBitmapImageRep(data: tiff) else { return nil }
        return rep.representation(using: .jpeg, properties: [.compressionFactor: q])
    }
}
#endif

extension AppPaths {
    /// Where finished downloads and dropped-in book folders wait to be imported. On iPhone this is the
    /// Files-visible Documents folder; on the Mac it is a private folder, never ~/Documents, because
    /// the import moves whatever it finds.
    static var inboxRoot: URL {
        #if os(iOS)
        FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
        #else
        AppPaths.live.root.appendingPathComponent("Inbox", isDirectory: true)
        #endif
    }
}
