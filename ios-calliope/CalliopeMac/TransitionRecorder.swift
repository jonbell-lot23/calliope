#if DEBUG
import AppKit

/// Debug only: captures this app's window at about 60 fps for a moment, to check that animations don't jump.
/// Turn on with `defaults write com.lot23.calliope.mac captureTransition -bool YES`; frames go to
/// /tmp/calliope-frames/. Uses the old window-capture call, which still works for an app's own windows.
@MainActor
enum TransitionRecorder {
    private typealias Capture = @convention(c) (CGRect, UInt32, UInt32, UInt32) -> Unmanaged<CGImage>?

    static func captureIfEnabled(seconds: Double = 0.9) {
        guard UserDefaults.standard.bool(forKey: "captureTransition"),
              let window = NSApp.keyWindow ?? NSApp.mainWindow ?? NSApp.windows.first(where: { $0.isVisible && $0.contentView != nil }),
              let sym = dlsym(UnsafeMutableRawPointer(bitPattern: -2), "CGWindowListCreateImage") else { return }
        let capture = unsafeBitCast(sym, to: Capture.self)
        let dir = URL(fileURLWithPath: "/tmp/calliope-frames", isDirectory: true)
        try? FileManager.default.removeItem(at: dir)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let id = UInt32(window.windowNumber)
        let start = Date()
        var n = 0
        let timer = Timer(timeInterval: 1.0 / 60, repeats: true) { t in
            MainActor.assumeIsolated {
                let elapsed = Date().timeIntervalSince(start)
                if elapsed > seconds { t.invalidate(); return }
                // kCGWindowListOptionIncludingWindow = 1 << 3, kCGWindowImageBoundsIgnoreFraming = 1 << 0
                guard let img = capture(.null, 1 << 3, id, 1 << 0)?.takeRetainedValue() else { return }
                let rep = NSBitmapImageRep(cgImage: img)
                let name = String(format: "%03d-%04dms.png", n, Int(elapsed * 1000))
                try? rep.representation(using: .png, properties: [:])?.write(to: dir.appendingPathComponent(name))
                n += 1
            }
        }
        RunLoop.main.add(timer, forMode: .common)
    }
}
#endif
