import SwiftUI

/// Home's facts, set as type: a small-caps chapter label over a thin progress line, one big figure (time left
/// in the chapter), and the rest small. Stacked beside the cover on the phone; in one line on the Mac.
struct HomeFactsBlock: View {
    let facts: HomeFacts
    var inline = false

    var body: some View {
        if inline { line } else { stack }
    }

    private var chapterLabel: String? {
        guard let c = facts.chapter, let n = facts.chapters else { return nil }
        return "CHAPTER \(c) OF \(n)"
    }

    private var stack: some View {
        VStack(alignment: .leading, spacing: 8) {
            if let label = chapterLabel {
                Text(label).font(.caption2.weight(.semibold)).tracking(1.1).foregroundStyle(.secondary)
                    .lineLimit(1).minimumScaleFactor(0.8)
                if let p = facts.chapterProgress { ProgressLine(progress: p).frame(maxWidth: 160) }
            }
            if let left = facts.chapterLeft {
                VStack(alignment: .leading, spacing: 0) {
                    Text(HomeFacts.duration(left)).font(.system(.largeTitle, design: .serif).weight(.semibold))
                        .monospacedDigit().lineLimit(1).minimumScaleFactor(0.9)
                    Text("left in chapter").font(.footnote).foregroundStyle(.secondary)
                }
            }
            VStack(alignment: .leading, spacing: 3) {
                if let b = facts.bookLeft { detail(HomeFacts.duration(b), "left in book") }
                if let a = facts.averageSitting { detail(HomeFacts.sitting(a), "avg session") }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        // Past this the big figure and the small lines lose their difference; the reader itself still grows.
        .dynamicTypeSize(...DynamicTypeSize.accessibility2)
        .accessibilityElement(children: .combine)
    }

    private func detail(_ value: String, _ label: String) -> some View {
        (Text(value).foregroundStyle(.primary).fontWeight(.semibold) + Text("  " + label).foregroundStyle(.secondary))
            .font(.subheadline).monospacedDigit()
            .lineLimit(2).fixedSize(horizontal: false, vertical: true)
    }

    private var line: some View {
        HStack(alignment: .firstTextBaseline, spacing: 14) {
            if let label = chapterLabel {
                Text(label).font(.caption2.weight(.semibold)).tracking(1.1).foregroundStyle(.secondary)
            }
            if let left = facts.chapterLeft { pair(HomeFacts.duration(left), "left in chapter") }
            if let b = facts.bookLeft { pair(HomeFacts.duration(b), "left in book") }
            if let a = facts.averageSitting { pair(HomeFacts.sitting(a), "avg session") }
        }
        .lineLimit(1)
        .accessibilityElement(children: .combine)
    }

    private func pair(_ value: String, _ label: String) -> some View {
        (Text(value).foregroundStyle(.primary).fontWeight(.semibold) + Text(" " + label).foregroundStyle(.secondary))
            .monospacedDigit()
    }
}

/// A thin line that fills with how far through the chapter you are.
private struct ProgressLine: View {
    let progress: Double
    var body: some View {
        GeometryReader { g in
            ZStack(alignment: .leading) {
                Capsule().fill(Color.primary.opacity(0.1))
                Capsule().fill(Theme.accent).frame(width: max(3, g.size.width * min(1, max(0, progress))))
            }
        }
        .frame(height: 3)
    }
}
