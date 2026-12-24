import SwiftUI

/// The book's contents on the reader's left edge: a slim strip of ticks that opens on hover into chapter
/// titles, like a table of contents. The chapter you're in is set in full ink with a hairline for how far
/// through it you are; your furthest place is marked and one click takes you back. Clicking a chapter
/// previews it silently; Read here / Listen here commit, as everywhere else.
struct ChapterRail: View {
    let session: ReaderSession
    let grid: MacGrid
    @Environment(AppModel.self) private var model
    @Environment(ReaderUI.self) private var ui
    @State private var hovering = false

    static let titleFont = Font.system(size: 14, design: .serif)
    static let metaFont = Font.system(size: 11).monospacedDigit()
    /// Open, the rail spans the margin and columns 1–3, up to the text's first column.
    private var openWidth: CGFloat { grid.x(grid.textFirst) - grid.gutter }

    private var open: Bool { hovering || UserDefaults.standard.bool(forKey: "railOpen") }

    var body: some View {
        let chapters = ui.chapters(for: session)
        if !chapters.isEmpty, let text = session.text {
            let count = text.words.count
            let here = Chapters.locate(ReaderUI.currentWord(session), in: chapters, wordCount: count)
            let furthest = furthestWord
            ZStack(alignment: .leading) {
                ticks(chapters, here: here, furthest: furthest, count: count)
                    .opacity(open ? 0 : 1)
                if open {
                    list(chapters, here: here, furthest: furthest, count: count)
                        .transition(.opacity.combined(with: .offset(x: -16)))
                }
            }
            .frame(width: open ? openWidth : grid.margin, alignment: .leading)
            .frame(maxHeight: .infinity)
            .background {
                if open {
                    Theme.paper
                        .overlay(alignment: .trailing) { Rectangle().fill(Color.primary.opacity(0.08)).frame(width: 1) }
                        .shadow(color: .black.opacity(0.06), radius: 12, x: 4)
                        .transition(.opacity)
                }
            }
            .contentShape(Rectangle())
            .onHover { h in withAnimation(.easeInOut(duration: 0.22)) { hovering = h } }
        }
    }

    // MARK: furthest place

    private var saved: ReadingState { model.store.state(for: session.book.id) }

    /// The furthest word ever reached, by reading or by the narrator.
    private var furthestWord: Int? {
        guard let f = saved.furthest, let text = session.text else { return nil }
        let byReading = f.reading.word > 0 ? text.resolve(f.reading) : 0
        let byNarrator = f.narratorTime > 0 ? (session.word(atTime: f.narratorTime) ?? 0) : 0
        let w = max(byReading, byNarrator)
        return w > 0 ? w : nil
    }

    private var furthestLabel: String {
        let b = session.book
        guard b.hasAudio, let f = saved.furthest, b.totalDuration > 0 else { return "Furthest" }
        let left = max(0, b.totalDuration - f.narratorTime) / max(session.speed, 0.5)
        return "Furthest · \(HomePlace.minutes(left).replacingOccurrences(of: " minutes", with: " min")) left"
    }

    /// Back to the furthest place: that paragraph when reading, that narrator time when listening.
    private func goToFurthest(_ w: Int) {
        ui.movedAway = false
        if session.state.mode == .read || !session.book.hasAudio {
            session.preview(word: w)
            session.send(.readHere)
        } else if let t = saved.furthest?.narratorTime {
            session.seek(to: t)
            session.send(.returnToNarration)
        }
    }

    // MARK: collapsed

    private func ticks(_ cs: [Chapter], here: (index: Int, progress: Double)?, furthest: Int?, count: Int) -> some View {
        GeometryReader { g in
            let h = g.size.height - 120
            let y = { (w: Int) in 60 + h * CGFloat(w) / CGFloat(max(1, count)) }
            ForEach(Array(cs.enumerated()), id: \.offset) { i, c in
                Capsule()
                    .fill(i == here?.index ? Color.primary.opacity(0.75) : Color.primary.opacity(0.16))
                    .frame(width: i == here?.index ? 10 : 6, height: 1.5)
                    .position(x: grid.margin / 2, y: y(c.firstWord))
            }
            if let f = furthest {
                Circle().fill(Theme.accent).frame(width: 5, height: 5).position(x: grid.margin / 2, y: y(f))
            }
        }
    }

    // MARK: open

    /// Where this book was last read on another device, found in this copy by its words.
    private var elsewhere: (word: Int, label: String)? {
        guard let o = model.remotePlaces[session.book.id], let text = session.text,
              PlaceSync.hasRealProgress(o.state) else { return nil }
        let w = text.resolve(o.state.reading)
        let t = o.state.updatedAt.formatted(Calendar.current.isDateInToday(o.state.updatedAt)
                                              ? .dateTime.hour().minute() : .dateTime.day().month(.abbreviated).hour().minute())
        let device = o.source.lowercased().contains("iphone") ? "iPhone" : o.source
        return (w, "Last read on \(device) · \(t)")
    }

    private func goToElsewhere(_ w: Int) {
        session.preview(word: w)
    }

    private func list(_ cs: [Chapter], here: (index: Int, progress: Double)?, furthest: Int?, count: Int) -> some View {
        let furthestChapter = furthest.flatMap { Chapters.locate($0, in: cs, wordCount: count)?.index }
        let other = elsewhere
        let otherChapter = other.flatMap { Chapters.locate($0.word, in: cs, wordCount: count)?.index }
        let away = other.map { abs(ReaderUI.currentWord(session) - $0.word) > 200 } ?? false
        let behind = furthest.map { ReaderUI.currentWord(session) + 200 < $0 } ?? false
        return VStack(alignment: .leading, spacing: 0) {
            Text("Contents")
                .font(Self.metaFont.weight(.medium)).foregroundStyle(.secondary)
                .padding(.horizontal, grid.margin).padding(.top, 64 + 44).padding(.bottom, 10)
            ScrollViewReader { proxy in
                ScrollView {
                    VStack(alignment: .leading, spacing: 2) {
                        ForEach(Array(cs.enumerated()), id: \.offset) { i, c in
                            row(i, c, current: i == here?.index, progress: i == here?.index ? here?.progress : nil,
                                furthest: i == furthestChapter ? furthest : nil,
                                elsewhere: i == otherChapter ? other : nil)
                                .id(i)
                        }
                    }
                    .padding(.leading, grid.margin - 12).padding(.trailing, 8).padding(.bottom, 24)
                }
                .scrollIndicators(.never)
                .onAppear { if let i = here?.index { proxy.scrollTo(i, anchor: .center) } }
            }
            if away, let o = other {
                Divider().opacity(0.5)
                Button { goToElsewhere(o.word) } label: {
                    Label("Go to where I was on iPhone", systemImage: "iphone")
                        .font(Self.metaFont.weight(.medium))
                }
                .buttonStyle(.plain)
                .foregroundStyle(Theme.accent)
                .padding(.horizontal, grid.margin).padding(.vertical, 14)
            }
            if behind, let f = furthest {
                Divider().opacity(0.5)
                Button { goToFurthest(f) } label: {
                    Label("Back to furthest", systemImage: "arrow.uturn.forward")
                        .font(Self.metaFont.weight(.medium))
                }
                .buttonStyle(.plain)
                .foregroundStyle(Theme.accent)
                .padding(.horizontal, grid.margin).padding(.vertical, 14)
            }
        }
        .frame(width: openWidth, alignment: .leading)
    }

    private func row(_ i: Int, _ c: Chapter, current: Bool, progress: Double?, furthest: Int?,
                     elsewhere: (word: Int, label: String)? = nil) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Button { session.preview(word: c.firstWord) } label: {
                HStack(alignment: .firstTextBaseline, spacing: 10) {
                    Text("\(i + 1)")
                        .font(Self.metaFont)
                        .foregroundStyle(.tertiary)
                        .frame(width: 18, alignment: .trailing)
                    Text(ChapterTitle.clean(c.title))
                        .font(Self.titleFont.weight(current ? .semibold : .regular))
                        .foregroundStyle(current ? Color.primary : Color.primary.opacity(0.62))
                        .lineLimit(2)
                        .multilineTextAlignment(.leading)
                        .fixedSize(horizontal: false, vertical: true)
                    Spacer(minLength: 0)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            if let p = progress {
                GeometryReader { g in
                    ZStack(alignment: .leading) {
                        Rectangle().fill(Color.primary.opacity(0.08))
                        Rectangle().fill(Color.primary.opacity(0.55)).frame(width: g.size.width * p)
                    }
                }
                .frame(height: 1)
                .padding(.leading, 28)
            }
            if let f = furthest {
                Button { goToFurthest(f) } label: {
                    HStack(spacing: 6) {
                        Circle().fill(Theme.accent).frame(width: 5, height: 5)
                        Text(furthestLabel).font(Self.metaFont)
                    }
                }
                .buttonStyle(.plain)
                .foregroundStyle(.secondary)
                .padding(.leading, 28)
                .help("Go to your furthest place")
            }
            if let e = elsewhere {
                Button { goToElsewhere(e.word) } label: {
                    HStack(spacing: 6) {
                        Image(systemName: "iphone").font(.system(size: 9))
                        Text(e.label).font(Self.metaFont)
                    }
                }
                .buttonStyle(.plain)
                .foregroundStyle(.secondary)
                .padding(.leading, 28)
                .help("Go to where you were reading on the other device")
            }
        }
        .padding(.horizontal, 12).padding(.vertical, 7)
    }
}
