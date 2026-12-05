import SwiftUI

struct TransportBar: View {
    let session: ReaderSession
    @State private var scrubbing: Double?

    private var compact: Bool { session.state.mode == .read }

    var body: some View {
        VStack(spacing: compact ? 0 : 8) {
            if !compact {
                ScrubberRow(session: session, scrubbing: $scrubbing)
            }
            HStack(spacing: 0) {
                if compact {
                    CompactRow(session: session)
                } else {
                    SpeedMenu(session: session)
                    Spacer()
                    Button { session.skip(-15) } label: { Image(systemName: "gobackward.15").font(.title2).frame(width: 52, height: 52) }
                        .accessibilityLabel("Back 15 seconds")
                    PlayButton(session: session, size: 34).padding(.horizontal, 8)
                    Button { session.skip(15) } label: { Image(systemName: "goforward.15").font(.title2).frame(width: 52, height: 52) }
                        .accessibilityLabel("Forward 15 seconds")
                    Spacer()
                    sleepMenu
                }
            }
        }
        .padding(.horizontal, 16)
        .padding(.top, compact ? 6 : 10)
        .padding(.bottom, compact ? 6 : 4)
        .background(.bar)
        .buttonStyle(.plain)
        .foregroundStyle(.primary)
    }

    private var sleepMenu: some View {
        Menu {
            Button("Off") { session.setSleep(minutes: nil) }
            ForEach([15, 30, 45, 60], id: \.self) { m in Button("\(m) minutes") { session.setSleep(minutes: m) } }
        } label: {
            Image(systemName: session.sleepDeadline == nil ? "moon" : "moon.fill").font(.title3).frame(width: 52, height: 44)
        }
        .accessibilityLabel(session.sleepDeadline == nil ? "Sleep timer, off" : "Sleep timer, on")
    }

}

/// Its own view, reading nothing but `session.speed`, so playback never redraws it: a Menu that is
/// redrawn while you tap it can drop the tap, which made speed look locked until you paused.
private struct SpeedMenu: View {
    let session: ReaderSession

    var body: some View {
        Menu {
            Picker("Speed", selection: Binding(get: { session.speed }, set: { session.setSpeed($0) })) {
                ForEach(availablePlaybackRates, id: \.self) { s in Text(Self.label(s)).tag(s) }
            }
        } label: {
            Text(Self.label(session.speed)).font(.subheadline.weight(.semibold).monospacedDigit()).frame(minWidth: 52, minHeight: 44)
        }
        .accessibilityLabel("Speed \(Self.label(session.speed))")
    }

    static func label(_ s: Double) -> String {
        (s == s.rounded() ? String(format: "%.0f", s) : String(format: "%g", s)) + "×"
    }
}

private struct PlayButton: View {
    let session: ReaderSession
    let size: CGFloat
    private var playing: Bool { session.state.wantsPlay }

    var body: some View {
        Button { session.send(.togglePlay) } label: {
            Image(systemName: playing ? "pause.circle.fill" : "play.circle.fill")
                .font(.system(size: size)).foregroundStyle(Theme.accent)
                .frame(width: max(44, size + 12), height: max(44, size + 12))
                .contentTransition(.symbolEffect(.replace))
        }
        .accessibilityLabel(playing ? "Pause" : "Play")
        .keyboardShortcut(.space, modifiers: [])
    }
}

/// `player.time` ticks ten times a second while playing. Isolated here, in its own body, so that
/// churn doesn't force the whole TransportBar (and the speed Menu's tap gesture) to re-render too —
/// a Menu can silently drop its opening tap if its enclosing view is redrawn that often.
private struct ScrubberRow: View {
    let session: ReaderSession
    @Binding var scrubbing: Double?
    private var player: PlaybackController { session.player }

    var body: some View {
        VStack(spacing: 8) {
            Slider(value: Binding(get: { scrubbing ?? player.time }, set: { scrubbing = $0 }),
                   in: 0...max(1, player.duration)) { editing in
                if !editing, let s = scrubbing { session.seek(to: s); scrubbing = nil }
            }
            .accessibilityLabel("Narrator position")
            .accessibilityValue("\(Clock.format(player.time)) of \(Clock.format(player.duration))")
            HStack {
                Text(Clock.format(scrubbing ?? player.time))
                Spacer()
                if let d = session.sleepDeadline {
                    Label { Text(d, style: .timer) } icon: { Image(systemName: "moon.zzz") }
                        .accessibilityLabel("Sleep timer")
                }
                Spacer()
                Text("−" + Clock.format(player.duration - (scrubbing ?? player.time)))
            }
            .font(.caption.monospacedDigit()).foregroundStyle(.secondary)
        }
    }
}

private struct CompactRow: View {
    let session: ReaderSession
    private var player: PlaybackController { session.player }

    var body: some View {
        Text(Clock.format(player.time)).font(.caption.monospacedDigit()).foregroundStyle(.secondary)
        Spacer()
        PlayButton(session: session, size: 22)
        Text("Listen").font(.subheadline)
        Spacer()
        Text("−" + Clock.format(player.duration - player.time)).font(.caption.monospacedDigit()).foregroundStyle(.secondary)
    }
}

/// Results are silent: choosing one opens a preview; only its buttons move a place.
struct SearchView: View {
    let session: ReaderSession
    @Environment(\.dismiss) private var dismiss
    @State private var query = ""
    @State private var hits: [BookText.Hit] = []
    @State private var searching = false

    var body: some View {
        NavigationStack {
            List {
                if let t = Clock.parse(query), query.contains(where: { $0.isNumber }), session.book.hasAudio, t <= session.player.duration,
                   query.contains(":") || query.contains("h") || query.contains("m") {
                    Section {
                        Button { session.goToTime(t); dismiss() } label: {
                            Label("Move the narrator to \(Clock.format(t))", systemImage: "clock.arrow.circlepath")
                        }
                    }
                }
                Section {
                    ForEach(hits) { h in
                        Button { dismiss(); session.preview(word: h.word) } label: {
                            VStack(alignment: .leading, spacing: 4) {
                                Text(h.snippet).font(.system(.callout, design: .serif)).lineLimit(3)
                                HStack {
                                    Text("Page \(h.page + 1)")
                                    if session.quality.isMapped, let t = session.time(forWord: h.word) { Text("· \(Clock.format(t))") }
                                }
                                .font(.caption).foregroundStyle(.secondary)
                            }
                        }
                        .buttonStyle(.plain)
                    }
                } header: {
                    if !query.isEmpty { Text(searching ? "Searching…" : "\(hits.count == 200 ? "200+" : "\(hits.count)") in this book’s text") }
                }
            }
            .overlay { if query.count >= 2, hits.isEmpty, !searching, Clock.parse(query) == nil { ContentUnavailableView.search(text: query) } }
            .scrollContentBackground(.hidden)
            .background(Theme.paper)
            .searchable(text: $query, placement: .navigationBarDrawer(displayMode: .always), prompt: "Words, or a time like 1:15:00")
            .navigationTitle("Search")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Done") { dismiss() } } }
            .task(id: query) {
                guard let text = session.text else { return }
                try? await Task.sleep(for: .milliseconds(200))
                guard !Task.isCancelled else { return }
                searching = true
                let q = query
                let found = await Task.detached(priority: .userInitiated) { text.search(q) }.value
                guard !Task.isCancelled else { return }
                hits = found
                searching = false
            }
        }
    }
}
