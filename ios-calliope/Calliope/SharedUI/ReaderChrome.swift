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

    /// A tap on the text: put the bar away if it's out, else offer the button.
    func tapText() {
        if revealed { hide() } else { peek() }
    }

    func peek(for seconds: Double = 3) {
        guard !revealed else { return }
        withAnimation(Self.animation) { peeking = true }
        fade?.cancel()
        fade = Task { [weak self] in
            try? await Task.sleep(for: .seconds(seconds))
            guard !Task.isCancelled else { return }
            withAnimation(Self.animation) { self?.peeking = false }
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
struct ChromePeekButton: View {
    var chrome = ReaderChrome.shared

    var body: some View {
        Button { chrome.reveal() } label: {
            Image(systemName: "ellipsis")
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(.secondary)
                .frame(width: 32, height: 32)
                .background(.ultraThinMaterial, in: Circle())
                .overlay(Circle().strokeBorder(.primary.opacity(0.08)))
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Show controls")
        .help("Show controls")
        .transition(.opacity.combined(with: .scale(scale: 0.85)))
    }
}
