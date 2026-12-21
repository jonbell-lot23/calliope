import SwiftUI

/// The narrator's controls as a slim column on the right edge, in Listen and Both. It never covers the text:
/// the text keeps clear of it. Quiet type in the rail's system: one serif size, one small system size.
struct PlayerColumn: View {
    let session: ReaderSession
    @Environment(AppModel.self) private var model
    @Environment(ReaderUI.self) private var ui

    static let width: CGFloat = 200
    static let metaFont = Font.system(size: 11).monospacedDigit()

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            HStack(spacing: 16) {
                Button { session.skip(-15) } label: { Image(systemName: "gobackward.15").font(.system(size: 17)) }
                    .help("Back 15 seconds (←)")
                Button { session.send(.togglePlay) } label: {
                    Image(systemName: session.state.wantsPlay ? "pause.circle.fill" : "play.circle.fill")
                        .font(.system(size: 44)).foregroundStyle(Theme.accent)
                }
                .help("Play or pause (Space)")
                Button { session.skip(15) } label: { Image(systemName: "goforward.15").font(.system(size: 17)) }
                    .help("Forward 15 seconds (→)")
            }
            .buttonStyle(.plain)
            .foregroundStyle(.secondary)

            PlayerTimes(session: session)

            VStack(alignment: .leading, spacing: 6) {
                Text("Speed").font(Self.metaFont).foregroundStyle(.tertiary)
                HStack(spacing: 0) {
                    stepButton("minus", up: false)
                    Text(Self.rateLabel(session.speed)).font(Self.metaFont.weight(.medium)).frame(width: 48)
                    stepButton("plus", up: true)
                }
                .padding(3)
                .background(Color.primary.opacity(0.05), in: Capsule())
            }

            VStack(alignment: .leading, spacing: 10) {
                Menu {
                    ForEach([15, 30, 45, 60], id: \.self) { m in Button("\(m) minutes") { session.setSleep(minutes: m) } }
                    if session.sleepDeadline != nil { Divider(); Button("Off") { session.setSleep(minutes: nil) } }
                } label: {
                    Label(sleepLabel, systemImage: session.sleepDeadline == nil ? "moon.zzz" : "moon.zzz.fill")
                        .font(Self.metaFont)
                }
                .menuStyle(.borderlessButton).fixedSize()

                if session.state.mode == .listen, session.flow != nil {
                    Button { ui.toggleListenText() } label: {
                        Label(ui.hideListenText ? "Show text" : "Hide text", systemImage: ui.hideListenText ? "text.alignleft" : "eye.slash")
                            .font(Self.metaFont)
                    }
                    .buttonStyle(.plain).foregroundStyle(.secondary)
                    .help("Hide or show the text (T)")
                }

                if session.state.mode == .both, !session.state.follow, ui.movedAway, session.narratorWord != nil {
                    Button { ui.movedAway = false; session.send(.returnToNarration) } label: {
                        Label("Back to narrator", systemImage: "arrow.uturn.backward").font(Self.metaFont.weight(.medium))
                    }
                    .buttonStyle(.plain).foregroundStyle(Theme.accent)
                    .help("Back to narrator (B)")
                    .transition(.opacity)
                }
            }
            if let e = session.player.error ?? session.syncMessage {
                Text(e).font(Self.metaFont).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                    .onTapGesture { session.syncMessage = nil }
            }
        }
        .frame(width: Self.width, alignment: .leading)
        .animation(.easeInOut(duration: 0.2), value: session.state.follow)
    }

    private var sleepLabel: String {
        guard let d = session.sleepDeadline else { return "Sleep timer" }
        let m = max(1, Int((d.timeIntervalSinceNow / 60).rounded(.up)))
        return "Sleep in \(m) min"
    }

    private func stepButton(_ icon: String, up: Bool) -> some View {
        Button { session.setSpeed(Self.nextRate(after: session.speed, up: up)) } label: {
            Image(systemName: icon).font(.system(size: 10, weight: .semibold)).frame(width: 26, height: 22).contentShape(Rectangle())
        }
        .buttonStyle(.plain).foregroundStyle(.secondary)
        .help(up ? "Faster (⌘])" : "Slower (⌘[)")
    }

    static func rateLabel(_ r: Double) -> String {
        r == r.rounded() ? "\(Int(r))×" : "\(String(format: "%g", r))×"
    }

    static func nextRate(after r: Double, up: Bool) -> Double {
        let rates = availablePlaybackRates
        let i = rates.firstIndex { abs($0 - r) < 0.001 } ?? rates.firstIndex(of: 1) ?? 0
        return rates[min(rates.count - 1, max(0, i + (up ? 1 : -1)))]
    }
}

/// Its own view so the ten-a-second time updates redraw only this.
private struct PlayerTimes: View {
    let session: ReaderSession
    @Environment(ReaderUI.self) private var ui
    @State private var dragging: Double?

    var body: some View {
        let p = session.player
        let d = max(p.duration, 1)
        let t = dragging ?? p.time
        VStack(alignment: .leading, spacing: 6) {
            Slider(value: Binding(get: { dragging ?? p.time }, set: { dragging = $0 }), in: 0...d) { editing in
                if !editing, let v = dragging { session.seek(to: v); dragging = nil }
            }
            .controlSize(.mini)
            .tint(Theme.accent)
            Text(lines(at: t, duration: d).joined(separator: "\n"))
                .font(PlayerColumn.metaFont).foregroundStyle(.secondary)
                .lineSpacing(3)
        }
    }

    /// "9 min left in chapter", "21 min in book", at the current speed.
    private func lines(at t: Double, duration d: Double) -> [String] {
        let speed = max(session.speed, 0.1)
        var out: [String] = []
        if let text = session.text, let w = session.word(atTime: t) {
            let chapters = ui.chapters(for: session)
            if let (i, _) = Chapters.locate(w, in: chapters, wordCount: text.words.count) {
                let end = i + 1 < chapters.count ? session.time(forWord: chapters[i + 1].firstWord) : d
                if let end { out.append(Self.short(max(0, end - t) / speed) + " left in chapter") }
            }
        }
        out.append(Self.short(max(0, d - t) / speed) + " left in book")
        return out
    }

    static func short(_ s: Double) -> String {
        let m = Int((s / 60).rounded())
        if m < 1 { return "Under a minute" }
        return m >= 90 ? String(format: "%.1f h", Double(m) / 60) : "\(m) min"
    }
}
