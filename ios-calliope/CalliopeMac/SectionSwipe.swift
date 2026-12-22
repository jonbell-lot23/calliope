import AppKit

/// A two-finger horizontal swipe on the trackpad moves one section along the strip: left for the next,
/// right for the previous. Vertical scrolling (reading, lists) is left alone; one swipe moves one section.
@MainActor
final class SectionSwipe {
    private var token: Any?
    private var dx: CGFloat = 0, dy: CGFloat = 0
    private var fired = false

    func install(ui: ReaderUI) {
        guard token == nil else { return }
        token = NSEvent.addLocalMonitorForEvents(matching: .scrollWheel) { [weak self, weak ui] e in
            MainActor.assumeIsolated {
                guard let self, let ui, e.hasPreciseScrollingDeltas else { return }
                switch e.phase {
                case .began:
                    self.dx = 0; self.dy = 0; self.fired = false
                case .changed:
                    self.dx += e.scrollingDeltaX
                    self.dy += abs(e.scrollingDeltaY)
                    if !self.fired, abs(self.dx) > 140, abs(self.dx) > self.dy * 2.5 {
                        self.fired = true
                        ui.move(self.dx > 0 ? -1 : 1)
                    }
                default: break
                }
            }
            return e
        }
    }
}
