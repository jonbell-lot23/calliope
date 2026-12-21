import SwiftUI

/// A slim strip of chapter ticks on the reader's left edge. Hovering opens it into short chapter titles,
/// with the current chapter marked and a thin line for how far through it you are. Clicking a chapter
/// previews it silently; Read here / Listen here commit, as everywhere else.
struct ChapterRail: View {
    let session: ReaderSession
    @Environment(ReaderUI.self) private var ui
    @State private var open = false

    var body: some View {
        let chapters = ui.chapters(for: session)
        if !chapters.isEmpty, let text = session.text {
            let here = Chapters.locate(ReaderUI.currentWord(session), in: chapters, wordCount: text.words.count)
            ZStack(alignment: .leading) {
                ticks(chapters, here: here, wordCount: text.words.count)
                    .opacity(open ? 0 : 1)
                if open { list(chapters, here: here).transition(.move(edge: .leading).combined(with: .opacity)) }
            }
            .frame(width: open ? 240 : 18, alignment: .leading)
            .frame(maxHeight: .infinity)
            .background(open ? AnyShapeStyle(.regularMaterial) : AnyShapeStyle(Color.clear))
            .contentShape(Rectangle())
            .onHover { h in withAnimation(.easeOut(duration: 0.18)) { open = h } }
            .animation(.easeOut(duration: 0.18), value: open)
        }
    }

    /// One tick per chapter, placed by where it starts in the book; the current one long and coloured.
    private func ticks(_ cs: [Chapter], here: (index: Int, progress: Double)?, wordCount: Int) -> some View {
        GeometryReader { g in
            let h = g.size.height - 80
            ForEach(Array(cs.enumerated()), id: \.offset) { i, c in
                let y = 40 + h * CGFloat(c.firstWord) / CGFloat(max(1, wordCount))
                Capsule()
                    .fill(i == here?.index ? Theme.accent : Color.primary.opacity(0.18))
                    .frame(width: i == here?.index ? 10 : 6, height: 2)
                    .position(x: 9, y: y)
            }
        }
    }

    private func list(_ cs: [Chapter], here: (index: Int, progress: Double)?) -> some View {
        ScrollViewReader { proxy in
            ScrollView {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Chapters").font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                        .padding(.horizontal, 12).padding(.bottom, 6)
                    ForEach(Array(cs.enumerated()), id: \.offset) { i, c in
                        let current = i == here?.index
                        Button {
                            session.preview(word: c.firstWord)
                        } label: {
                            VStack(alignment: .leading, spacing: 3) {
                                Text(c.title).font(.system(.callout, design: .serif).weight(current ? .semibold : .regular))
                                    .foregroundStyle(current ? Theme.accent : .primary)
                                    .lineLimit(2).multilineTextAlignment(.leading)
                                if current, let p = here?.progress {
                                    GeometryReader { g in
                                        ZStack(alignment: .leading) {
                                            Capsule().fill(Color.primary.opacity(0.1))
                                            Capsule().fill(Theme.accent).frame(width: g.size.width * p)
                                        }
                                    }
                                    .frame(height: 2)
                                }
                            }
                            .padding(.horizontal, 12).padding(.vertical, 5)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .background(current ? Theme.accent.opacity(0.08) : .clear, in: RoundedRectangle(cornerRadius: 6))
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .id(i)
                    }
                }
                .padding(.vertical, 56).padding(.horizontal, 6)
            }
            .onAppear { if let i = here?.index { proxy.scrollTo(i, anchor: .center) } }
        }
    }
}
