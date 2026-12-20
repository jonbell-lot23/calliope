import SwiftUI

struct SearchView: View {
    let session: ReaderSession
    @Environment(\.dismiss) private var dismiss
    @State private var query = ""
    @State private var hits: [BookText.Hit] = []
    @State private var selection: Int?

    var body: some View {
        VStack(spacing: 0) {
            TextField("Search this book", text: $query)
                .textFieldStyle(.roundedBorder)
                .font(.title3)
                .padding(14)
                .onSubmit { open(selection ?? hits.first?.word) }
            List(hits, selection: $selection) { h in
                VStack(alignment: .leading, spacing: 2) {
                    Text(h.snippet).font(.system(.body, design: .serif)).lineLimit(2)
                    Text("Page \(h.page + 1)").font(.caption).foregroundStyle(.secondary)
                }
                .tag(h.word)
                .contentShape(Rectangle())
                .onTapGesture(count: 2) { open(h.word) }
            }
            .overlay {
                if hits.isEmpty && query.count >= 2 { Text("No matches").foregroundStyle(.secondary) }
            }
            HStack {
                Text("Opening a result previews it silently.").font(.caption).foregroundStyle(.secondary)
                Spacer()
                Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
                Button("Open") { open(selection) }.keyboardShortcut(.defaultAction).disabled(selection == nil)
            }
            .padding(12)
        }
        .frame(width: 560, height: 460)
        .task(id: query) {
            let q = query.trimmingCharacters(in: .whitespaces)
            guard q.count >= 2, let text = session.text else { hits = []; return }
            try? await Task.sleep(for: .milliseconds(150))
            guard !Task.isCancelled else { return }
            hits = await Task.detached { text.search(q) }.value
            selection = hits.first?.word
        }
    }

    private func open(_ w: Int?) {
        guard let w else { return }
        if session.state.mode == .listen { session.send(.selectMode(.both)) }
        session.preview(word: w)
        dismiss()
    }
}

struct SessionSummaryView: View {
    let summary: ReaderUI.Summary
    @Environment(\.dismiss) private var dismiss
    @Environment(ReaderUI.self) private var ui
    @Environment(AppModel.self) private var model

    var body: some View {
        VStack(spacing: 16) {
            Image(systemName: "checkmark.seal").font(.system(size: 40)).foregroundStyle(Theme.accent)
            Text("Session done").font(.system(.title, design: .serif).weight(.semibold))
            Text(detail).multilineTextAlignment(.center).foregroundStyle(.secondary).frame(maxWidth: 340)
            HStack {
                Button("Done") { ui.setFocus(false); dismiss() }.keyboardShortcut(.cancelAction)
                Button("Another \(summary.plannedMinutes) minutes") {
                    dismiss()
                    ui.startSession(minutes: summary.plannedMinutes, reader: model.session)
                    model.session?.send(.play)
                }
                .keyboardShortcut(.defaultAction)
                .disabled(model.session == nil)
            }
        }
        .padding(32)
        .frame(width: 420)
    }

    private var detail: String {
        var parts = ["\(summary.minutes) minute\(summary.minutes == 1 ? "" : "s") of focus"]
        if summary.words > 0 {
            let pages = max(1, summary.words / 300)
            parts.append("about \(summary.words.formatted()) words (≈ \(pages) page\(pages == 1 ? "" : "s"))")
        }
        if summary.listened >= 60 { parts.append("\(Int(summary.listened / 60)) minutes of narration") }
        return parts.joined(separator: ", ") + "."
    }
}
