import SwiftUI

/// While reading, the top bar stays out of the way. A tap (or click) on the text shows a small round button at
/// the top right for a few seconds; tapping that brings the bar back. The next tap on the text, starting to
/// scroll, or Esc on the Mac puts it away again. The text never moves either way.
@MainActor @Observable
final class ReaderChrome {
    static let shared = ReaderChrome()
    /// The full top bar is showing.
    private(set) var revealed = false
    /// The round button is showing.
    private(set) var peeking = false
    @ObservationIgnored private var fade: Task<Void, Never>?

    static let animation = Animation.easeInOut(duration: 0.22)
    /// The Menu button's own arrival and departure: a soft spring.
    static let buttonSpring = Animation.spring(response: 0.35, dampingFraction: 0.85)

    /// A tap on the text: put the bar away if it's out, else offer the button.
    func tapText() {
        if revealed { hide() } else { peek() }
    }

    func peek(for seconds: Double = 3) {
        guard !revealed else { return }
        withAnimation(Self.buttonSpring) { peeking = true }
        fade?.cancel()
        fade = Task { [weak self] in
            try? await Task.sleep(for: .seconds(seconds))
            guard !Task.isCancelled else { return }
            withAnimation(ReaderChrome.buttonSpring) { self?.peeking = false }
        }
    }

    func reveal() {
        fade?.cancel()
        withAnimation(Self.animation) { revealed = true; peeking = false }
    }

    func hide() {
        fade?.cancel()
        guard revealed || peeking else { return }
        withAnimation(Self.animation) { revealed = false; peeking = false }
    }

    func userScrolled() { if revealed || peeking { hide() } }
}

/// The small round button that brings the top bar back.
/// "Menu": a small capsule that brings the top bar back. Always in place, it only fades and scales in and out
/// (a soft spring), so nothing pops and the text never moves.
struct ChromePeekButton: View {
    var chrome = ReaderChrome.shared
    var visible = true

    var body: some View {
        Button { chrome.reveal() } label: {
            Text("Menu")
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(Theme.accent)
                .padding(.horizontal, 12).frame(height: 28)
                .background(.ultraThinMaterial, in: Capsule())
                .overlay(Capsule().strokeBorder(.primary.opacity(0.08)))
                .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .opacity(visible ? 1 : 0)
        .scaleEffect(visible ? 1 : 0.85)
        .allowsHitTesting(visible)
        .animation(ReaderChrome.buttonSpring, value: visible)
        .accessibilityHidden(!visible)
        .accessibilityLabel("Menu")
        .help("Show controls")
    }
}
