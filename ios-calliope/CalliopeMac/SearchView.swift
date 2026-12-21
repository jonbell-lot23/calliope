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
