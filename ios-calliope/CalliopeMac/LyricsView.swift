import SwiftUI

/// Listen's text, like Apple Music's lyrics: large lines, the one being spoken bright and filling in word by
/// word, the ones gone by dimmed as they rise, the ones to come dimmer still. It springs to keep the current
/// line at about 40% of the height. Clicking a line plays from there.
struct LyricsView: View {
    let session: ReaderSession
    let height: CGFloat
    @Environment(ReaderUI.self) private var ui

    static let font = Font.system(size: 30, weight: .semibold)

    var body: some View {
        let starts = ui.lyricLines(for: session)
        let word = session.narratorWord ?? session.text.map { $0.resolve(session.state.reading) } ?? 0
        let cur = Lyrics.line(of: word, in: starts)
        let lo = max(0, cur - 12), hi = min(starts.count - 1, cur + 24)
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 26) {
                    if hi >= lo {
                        ForEach(lo...hi, id: \.self) { i in
                            line(i, starts: starts, current: cur, word: word)
                                .id(i)
                                .onTapGesture { play(from: starts[i]) }
                        }
                    }
                }
                .padding(.vertical, height * 0.4)
            }
            .scrollIndicators(.never)
            .mask(LinearGradient(stops: [.init(color: .clear, location: 0), .init(color: .black, location: 0.16),
                                         .init(color: .black, location: 0.8), .init(color: .clear, location: 1)],
                                 startPoint: .top, endPoint: .bottom))
            // After layout, and again whenever the column changes size.
            .task(id: height) {
                try? await Task.sleep(for: .milliseconds(30))
                proxy.scrollTo(cur, anchor: UnitPoint(x: 0, y: 0.4))
            }
            .onChange(of: cur) { _, c in
                withAnimation(.spring(response: 0.6, dampingFraction: 0.9)) { proxy.scrollTo(c, anchor: UnitPoint(x: 0, y: 0.4)) }
            }
        }
    }

    private func line(_ i: Int, starts: [Int], current: Int, word: Int) -> some View {
        let a = starts[i], b = (i + 1 < starts.count ? starts[i + 1] : session.text?.words.count ?? a + 1) - 1
        let text: Text
        if i == current {
            let said = words(a, min(word, b)), rest = word < b ? words(word + 1, b) : ""
            text = Text(said).foregroundColor(.primary) + Text(rest.isEmpty ? "" : " " + rest).foregroundColor(.primary.opacity(0.45))
        } else {
            text = Text(words(a, b)).foregroundColor(.primary.opacity(i < current ? 0.3 : 0.2))
        }
        return text
            .font(Self.font)
            .lineSpacing(4)
            .frame(maxWidth: .infinity, alignment: .leading)
            .fixedSize(horizontal: false, vertical: true)
            .contentShape(Rectangle())
            .animation(.easeOut(duration: 0.25), value: i == current)
    }

    /// The words a…b as the reflowed text has them (punctuation glued, line breaks as spaces).
    private func words(_ a: Int, _ b: Int) -> String {
        guard b >= a else { return "" }
        if let flow = session.flow, let ra = flow.range(ofWord: a) {
            var end = NSMaxRange(ra)
            var k = b
            while k > a { if let rb = flow.range(ofWord: k) { end = NSMaxRange(rb); break }; k -= 1 }
            let r = NSRange(location: ra.location, length: max(0, end - ra.location))
            return (flow.string as NSString).substring(with: r).replacingOccurrences(of: "\n", with: " ")
        }
        guard let text = session.text else { return "" }
        return (a...b).map { text.text(of: $0) }.joined(separator: " ")
    }

    private func play(from w: Int) {
        guard let t = session.time(forWord: w) else { return }
        session.seek(to: t)
    }
}
