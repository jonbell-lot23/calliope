import SwiftUI

struct TransportBar: View {
    let session: ReaderSession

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
                ForEach([15, 30, 45, 60], id: \.self) { m in Button("\(m) minutes") { session.setSleep(minutes: m) } }
                if session.sleepDeadline != nil { Divider(); Button("Off") { session.setSleep(minutes: nil) } }
            } label: {
                Image(systemName: session.sleepDeadline == nil ? "moon.zzz" : "moon.zzz.fill")
            }
            .menuStyle(.borderlessButton)
            .fixedSize()
            .help("Sleep timer")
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
