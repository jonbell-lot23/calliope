import SwiftUI

/// The now-playing controls, Apple Music style, set under the cover in Listen: a thin scrubber with elapsed
/// and remaining time, one quiet line of minutes left, the transport, then speed, sleep and what to show.
struct PlayerPanel: View {
    let session: ReaderSession
    var showTitle = false
    @Environment(ReaderUI.self) private var ui

    static let metaFont = Font.system(size: 11).monospacedDigit()

    var body: some View {
        VStack(spacing: 14) {
            if showTitle {
                VStack(spacing: 4) {
                    Text(session.book.title).font(.system(size: 22, weight: .semibold, design: .serif)).lineLimit(2)
                    if !session.book.author.isEmpty { Text(session.book.author).font(Self.metaFont).foregroundStyle(.secondary) }
                }
                .multilineTextAlignment(.center)
                .padding(.bottom, 6)
            }
            PlayerTimes(session: session)
            HStack(spacing: 30) {
                Button { session.skip(-15) } label: { Image(systemName: "gobackward.15").font(.system(size: 20)) }
                    .help("Back 15 seconds (←)")
                Button { session.send(.togglePlay) } label: {
                    Image(systemName: session.state.wantsPlay ? "pause.fill" : "play.fill")
                        .font(.system(size: 30)).frame(width: 40, height: 36)
                }
                .help("Play or pause (Space)")
                Button { session.skip(15) } label: { Image(systemName: "goforward.15").font(.system(size: 20)) }
                    .help("Forward 15 seconds (→)")
            }
            .buttonStyle(.plain)
            .foregroundStyle(.primary)
            HStack(spacing: 16) {
                HStack(spacing: 0) {
                    stepButton("minus", up: false)
                    Text(Self.rateLabel(session.speed)).font(Self.metaFont.weight(.medium)).frame(width: 40)
                    stepButton("plus", up: true)
                }
                Spacer(minLength: 0)
                Menu {
                    ForEach([15, 30, 45, 60], id: \.self) { m in Button("\(m) minutes") { session.setSleep(minutes: m) } }
                    if session.sleepDeadline != nil { Divider(); Button("Off") { session.setSleep(minutes: nil) } }
                } label: {
                    Image(systemName: session.sleepDeadline == nil ? "moon" : "moon.fill")
                }
                .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
                .help(sleepLabel)
                if session.flow != nil {
                    toggle(icon: "text.alignleft", on: !ui.hideListenText, help: "Show the text (T)") { ui.toggleListenText() }
                }
                toggle(icon: "book.closed", on: !ui.hideListenCover, help: "Show the cover (C)") { ui.toggleListenCover() }
            }
            .foregroundStyle(.secondary)
            if let e = session.player.error ?? session.syncMessage {
                Text(e).font(Self.metaFont).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                    .onTapGesture { session.syncMessage = nil }
            }
        }
    }

    private func toggle(icon: String, on: Bool, help: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: icon).font(.system(size: 13))
                .foregroundStyle(on ? Color.primary : Color.secondary.opacity(0.5))
                .frame(width: 24, height: 22).contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(help)
    }

    private var sleepLabel: String {
        guard let d = session.sleepDeadline else { return "Sleep timer" }
        return "Sleeping in \(max(1, Int((d.timeIntervalSinceNow / 60).rounded(.up)))) min"
    }

    private func stepButton(_ icon: String, up: Bool) -> some View {
        Button { session.setSpeed(Self.nextRate(after: session.speed, up: up)) } label: {
            Image(systemName: icon).font(.system(size: 10, weight: .semibold)).frame(width: 22, height: 22).contentShape(Rectangle())
        }
        .buttonStyle(.plain)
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
        VStack(spacing: 6) {
            Slider(value: Binding(get: { dragging ?? p.time }, set: { dragging = $0 }), in: 0...d) { editing in
                if !editing, let v = dragging { session.seek(to: v); dragging = nil }
            }
            .controlSize(.mini)
            .tint(.secondary)
            HStack {
                Text(formatTime(t))
                Spacer()
                Text("-" + formatTime(max(0, d - t) / max(session.speed, 0.1)))
            }
            .font(PlayerPanel.metaFont).foregroundStyle(.secondary)
            Text(left(at: t, duration: d))
                .font(PlayerPanel.metaFont).foregroundStyle(.tertiary)
        }
    }

    /// "13 min left in chapter · 23 min left in book", at the current speed.
    private func left(at t: Double, duration d: Double) -> String {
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
        return out.joined(separator: " · ")
    }

    static func short(_ s: Double) -> String {
        let m = Int((s / 60).rounded())
        if m < 1 { return "under a minute" }
        return m >= 90 ? String(format: "%.1f h", Double(m) / 60) : "\(m) min"
    }
}
