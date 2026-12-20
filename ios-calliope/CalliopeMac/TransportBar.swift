import SwiftUI

struct TransportBar: View {
    let session: ReaderSession
    @Environment(ReaderUI.self) private var ui

    var body: some View {
        HStack(spacing: 14) {
            Button { session.skip(-15) } label: { Image(systemName: "gobackward.15") }
                .help("Back 15 seconds (←)")
            Button { session.send(.togglePlay) } label: {
                Image(systemName: session.state.wantsPlay ? "pause.fill" : "play.fill").font(.title2).frame(width: 28)
            }
            .help("Play or pause (Space)")
            Button { session.skip(15) } label: { Image(systemName: "goforward.15") }
                .help("Forward 15 seconds (→)")
            Scrubber(session: session)
            Menu {
                Picker("Speed", selection: Binding(get: { session.speed }, set: { session.setSpeed($0) })) {
                    ForEach(availablePlaybackRates, id: \.self) { Text(Self.rateLabel($0)).tag($0) }
                }
                .pickerStyle(.inline)
            } label: {
                Text(Self.rateLabel(session.speed)).monospacedDigit()
            }
            .menuStyle(.borderlessButton)
            .fixedSize()
            .help("Speed (⌘[ and ⌘])")
            Menu {
                if ui.sessionActive {
                    Button("End focus session") { ui.finishSession(reader: session, early: true) }
                    Divider()
                }
                ForEach(ReaderUI.sessionLengths, id: \.self) { m in
                    Button("\(m)-minute focus session") { ui.startSession(minutes: m, reader: session) }
                }
                Divider()
                Menu("Sleep timer") {
                    ForEach([15, 30, 45, 60], id: \.self) { m in Button("\(m) minutes") { session.setSleep(minutes: m) } }
                    if session.sleepDeadline != nil { Divider(); Button("Off") { session.setSleep(minutes: nil) } }
                }
            } label: {
                Image(systemName: ui.sessionActive ? "timer.circle.fill" : "timer")
            }
            .menuStyle(.borderlessButton)
            .fixedSize()
            .help("Focus session and sleep timer")
            if !ui.focusMode {
                Button { ui.setFocus(true) } label: { Image(systemName: "arrow.up.left.and.arrow.down.right") }
                    .help("Focus mode (⇧⌘F)")
            } else {
                Button { ui.setFocus(false) } label: { Image(systemName: "arrow.down.right.and.arrow.up.left") }
                    .help("Leave focus mode (Esc)")
            }
        }
        .buttonStyle(.borderless)
        .font(.title3)
        .padding(.horizontal, 18)
        .padding(.vertical, 10)
        .frame(maxWidth: 760)
        .background(.regularMaterial, in: Capsule())
        .shadow(color: .black.opacity(0.08), radius: 6, y: 2)
        .overlay(alignment: .top) {
            if let e = session.player.error ?? session.syncMessage {
                Text(e).font(.caption).padding(6).background(.thickMaterial, in: Capsule()).offset(y: -34)
                    .onTapGesture { session.syncMessage = nil }
            }
        }
    }

    static func rateLabel(_ r: Double) -> String {
        r == r.rounded() ? "\(Int(r))×" : "\(String(format: "%g", r))×"
    }
}

/// Its own view so ten-a-second time updates redraw only this, not the menus beside it.
struct Scrubber: View {
    let session: ReaderSession
    @State private var dragging: Double?

    var body: some View {
        let p = session.player
        let d = max(p.duration, 1)
        HStack(spacing: 8) {
            Text(formatTime(dragging ?? p.time)).font(.caption.monospacedDigit()).foregroundStyle(.secondary)
            Slider(value: Binding(get: { dragging ?? p.time }, set: { dragging = $0 }), in: 0...d) { editing in
                if !editing, let t = dragging { session.seek(to: t); dragging = nil }
            }
            .controlSize(.small)
            Text("-" + formatTime(max(0, d - (dragging ?? p.time)) / max(session.speed, 0.1)))
                .font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                .help("Time left at this speed")
        }
    }
}

/// In focus mode for a book with no audio: just the way out and the timer.
struct FocusStrip: View {
    let session: ReaderSession
    @Environment(ReaderUI.self) private var ui

    var body: some View {
        HStack(spacing: 14) {
            Menu {
                ForEach(ReaderUI.sessionLengths, id: \.self) { m in
                    Button("\(m)-minute focus session") { ui.startSession(minutes: m, reader: session) }
                }
            } label: { Image(systemName: "timer") }
            .menuStyle(.borderlessButton).fixedSize()
            Button { ui.setFocus(false) } label: { Image(systemName: "arrow.down.right.and.arrow.up.left") }
                .buttonStyle(.borderless)
        }
        .padding(.horizontal, 16).padding(.vertical, 8)
        .background(.regularMaterial, in: Capsule())
    }
}

/// The only thing on screen in focus mode besides the text: a quiet countdown in the corner.
struct FocusHUD: View {
    let session: ReaderSession
    @Environment(ReaderUI.self) private var ui

    var body: some View {
        VStack {
            HStack {
                Spacer()
                if let end = ui.sessionEnd {
                    TimelineView(.periodic(from: .now, by: 1)) { ctx in
                        let left = max(0, end.timeIntervalSince(ctx.date))
                        Text(left >= 60 ? "\(Int((left / 60).rounded(.up))) min" : "\(Int(left)) s")
                            .font(.caption.monospacedDigit())
                            .foregroundStyle(.secondary)
                            .padding(.horizontal, 10).padding(.vertical, 4)
                            .background(.thinMaterial, in: Capsule())
                    }
                    .opacity(ui.chromeVisible ? 1 : 0.35)
                    .help("Focus session time left")
                }
            }
            Spacer()
        }
        .padding(16)
        .allowsHitTesting(false)
    }
}
