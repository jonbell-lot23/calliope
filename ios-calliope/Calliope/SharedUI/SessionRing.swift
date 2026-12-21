import SwiftUI
#if os(iOS)
import UIKit
#endif

/// Live state for the reader's countdown ring, fed by the activity tracker.
@MainActor @Observable
final class SessionRing {
    static let shared = SessionRing()
    private(set) var countdown = SessionCountdown()
    /// Bumped when the ring reaches zero, so the view plays the burst once.
    private(set) var celebration = 0
    private(set) var now = Date()

    /// One tracker tick: `active` while reading or listening; the target is your average sitting.
    func step(now: Date, active: Bool, seconds: Double, book: UUID?, activity: ActivityStore) {
        self.now = now
        let done = countdown.step(now: now, active: active, seconds: seconds) {
            let all = SittingSnapshot.build(activity.sessions).sittings
            let mine = SittingSnapshot.build(activity.sessions.filter { $0.bookID == book }).sittings
            return SessionCountdown.target(book: mine, all: all)
        }
        if done { celebration += 1 }
    }

    func visible(at now: Date) -> Bool { countdown.isVisible(now: now) }
}

/// A small ring in the reader's bottom-right corner that empties toward your average sitting, then lets a
/// heart pop and fades away. No numbers unless asked (hover on the Mac, long-press on the iPhone).
struct SessionRingView: View {
    var ring = SessionRing.shared
    @AppStorage("sessionRing") private var enabled = true
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var burst = false
    @State private var showTime = false
    @State private var faded = false

    var body: some View {
        let c = ring.countdown
        let show = enabled && c.target != nil && !c.skipped && !faded
        ZStack {
            if show {
                ZStack {
                    Circle().stroke(Color.primary.opacity(0.08), lineWidth: 3)
                    Circle().trim(from: 0, to: 1 - c.progress)
                        .stroke(Theme.accent, style: StrokeStyle(lineWidth: 3, lineCap: .round))
                        .rotationEffect(.degrees(-90))
                        .animation(.linear(duration: 5), value: c.progress)
                    if c.isFinished {
                        Image(systemName: "heart.fill").font(.system(size: 11)).foregroundStyle(Theme.accent)
                            .scaleEffect(burst && !reduceMotion ? 1.25 : 1)
                    }
                    if burst && !reduceMotion { HeartBurst() }
                }
                .frame(width: 24, height: 24)
                .overlay(alignment: .trailing) {
                    if showTime, !c.isFinished {
                        Text("\(Self.clock(c.remaining)) to your average")
                            .font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                            .padding(.horizontal, 8).padding(.vertical, 4)
                            .background(.regularMaterial, in: Capsule())
                            .fixedSize()
                            .offset(x: -32)
                            .transition(.opacity)
                    }
                }
                .transition(.opacity)
                .accessibilityElement()
                .accessibilityLabel(c.isFinished ? "Average session reached" : "\(Self.clock(c.remaining)) to your average session")
                #if os(macOS)
                .onHover { h in withAnimation(.easeOut(duration: 0.15)) { showTime = h } }
                #else
                .onLongPressGesture(minimumDuration: 0.4) {
                    withAnimation { showTime = true }
                    DispatchQueue.main.asyncAfter(deadline: .now() + 2.5) { withAnimation { showTime = false } }
                }
                #endif
            }
        }
        .allowsHitTesting(show)
        .onChange(of: ring.celebration) { _, _ in celebrate() }
        .onChange(of: c.target) { _, _ in faded = false }
    }

    private func celebrate() {
        #if os(iOS)
        UINotificationFeedbackGenerator().notificationOccurred(.success)
        #endif
        withAnimation(.spring(response: 0.35, dampingFraction: 0.5)) { burst = true }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.9) { withAnimation(.easeOut(duration: 0.3)) { burst = false } }
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.4) { withAnimation(.easeInOut(duration: 2)) { faded = true } }
    }

    static func clock(_ seconds: Double) -> String {
        let s = Int(seconds.rounded())
        return String(format: "%d:%02d", s / 60, s % 60)
    }
}

/// A few small hearts that fly out from the ring and fade, about 0.8 s.
private struct HeartBurst: View {
    @State private var out = false
    var body: some View {
        ZStack {
            ForEach(0..<7, id: \.self) { i in
                let a = Double(i) / 7 * 2 * .pi
                Image(systemName: "heart.fill")
                    .font(.system(size: i % 2 == 0 ? 7 : 5))
                    .foregroundStyle(Theme.accent.opacity(0.85))
                    .offset(x: out ? cos(a) * 22 : 0, y: out ? sin(a) * 22 : 0)
                    .opacity(out ? 0 : 1)
            }
        }
        .onAppear { withAnimation(.easeOut(duration: 0.8)) { out = true } }
        .allowsHitTesting(false)
    }
}
