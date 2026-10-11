import SwiftUI

struct ImportReviewView: View {
    @State var draft: ImportDraft
    let commit: (ImportDraft) -> Void
    let cancel: () -> Void
    @State private var sameEdition = false
    @Environment(AppModel.self) private var model

    private var canImport: Bool { draft.isUsable && (!draft.needsEditionConfirmation || sameEdition) }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("Title", text: $draft.title).font(.system(.body, design: .serif))
                    TextField("Author", text: $draft.author)
                }
                if let dup = draft.duplicateOf, let b = model.store.book(dup) {
                    Section {
                        Label("You already have “\(b.title)” with the same file.", systemImage: "doc.on.doc")
                        Button("Open existing book") { cancel(); model.selectedBook = dup }
                    } footer: { Text("Or import another copy below. Nothing is overwritten.") }
                }
                Section("Text") {
                    if let p = draft.pdf {
                        fileRow(p.originalFilename, detail: "\(p.pageCount ?? 0) page\((p.pageCount ?? 0) == 1 ? "" : "s") · \(size(p.byteCount))", icon: "doc.richtext")
                    } else {
                        Text("No PDF — this will be a listening-only book.").foregroundStyle(.secondary)
                    }
                }
                Section {
                    if draft.audio.isEmpty {
                        Text("No audio — this will be a reading-only book.").foregroundStyle(.secondary)
                    } else {
                        ForEach(draft.audio) { a in
                            fileRow(a.originalFilename, detail: "\(Clock.format(a.duration ?? 0)) · \(size(a.byteCount))", icon: "waveform")
                        }
                        .onMove { draft.audio.move(fromOffsets: $0, toOffset: $1) }
                    }
                } header: {
                    HStack {
                        Text("Audio\(draft.audio.count > 1 ? " · \(draft.audio.count) tracks, \(Clock.format(draft.totalDuration))" : "")")
                        Spacer()
                        if draft.audio.count > 1 { EditButton().font(.caption) }
                    }
                } footer: { if draft.audio.count > 1 { Text("Tracks play in this order. Tap Edit to reorder them.") } }
                Section("Alignment") {
                    if let a = draft.alignment {
                        fileRow(a.originalFilename, detail: draft.alignmentSummary ?? "", icon: "text.word.spacing")
                    } else {
                        Text(draft.audio.isEmpty || draft.pdf == nil ? "Not needed." : "None. The text will follow the narrator by estimate; you can fix it while listening, or add a .words.json later.")
                            .foregroundStyle(.secondary)
                    }
                }
                if !draft.warnings.isEmpty || !draft.errors.isEmpty {
                    Section("Check before importing") {
                        ForEach(draft.errors, id: \.self) { Label($0, systemImage: "xmark.octagon").foregroundStyle(.red) }
                        ForEach(draft.warnings, id: \.self) { Label($0, systemImage: "exclamationmark.triangle") }
                    }
                }
                if draft.needsEditionConfirmation {
                    Section {
                        Toggle("The PDF and the narration are the same edition", isOn: $sameEdition)
                    } footer: { Text("Calliope pairs files only when you say they belong together.") }
                }
                Section {
                    Text("Calliope keeps its own copy (\(size(draft.totalBytes))) on this device, so the book still opens offline or if you delete the original.")
                        .font(.footnote).foregroundStyle(.secondary)
                }
            }
            .scrollContentBackground(.hidden)
            .background(Theme.paper)
            .navigationTitle("Review import")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel", action: cancel) }
                ToolbarItem(placement: .confirmationAction) { Button("Import") { commit(draft) }.disabled(!canImport) }
            }
        }
    }

    private func fileRow(_ name: String, detail: String, icon: String) -> some View {
        Label {
            VStack(alignment: .leading) {
                Text(name).lineLimit(2)
                Text(detail).font(.caption).foregroundStyle(.secondary)
            }
        } icon: { Image(systemName: icon) }
    }

    private func size(_ n: Int64) -> String { ByteCountFormatter.string(fromByteCount: n, countStyle: .file) }
}

struct BookDetailsView: View {
    let book: Book
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            List {
                Section {
                    LabeledContent("Title", value: book.title)
                    if !book.author.isEmpty { LabeledContent("Author", value: book.author) }
                    LabeledContent("Added", value: book.createdAt.formatted(date: .abbreviated, time: .omitted))
                }
                Section("Files on this device") {
                    ForEach(book.allAssets) { a in
                        VStack(alignment: .leading, spacing: 2) {
                            Text(a.originalFilename).lineLimit(2)
                            Text(detail(a)).font(.caption).foregroundStyle(.secondary)
                        }
                    }
                }
                if let s = model.store.states[book.id] {
                    Section("Your places") {
                        LabeledContent("Reading", value: "Page \(s.reading.page + 1)")
                        if book.hasAudio { LabeledContent("Narrator", value: Clock.format(s.narratorTime)) }
                        if s.correction.offset != 0 { LabeledContent("Sync correction", value: String(format: "%+.1f s", s.correction.offset)) }
                    }
                }
            }
            .scrollContentBackground(.hidden)
            .background(Theme.paper)
            .navigationTitle("Details")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
        }
    }

    private func detail(_ a: Asset) -> String {
        let ok = FileManager.default.fileExists(atPath: model.store.paths.url(for: a, in: book.id).path)
        var parts = [a.role.rawValue.capitalized, ByteCountFormatter.string(fromByteCount: a.byteCount, countStyle: .file)]
        if let d = a.duration { parts.append(Clock.format(d)) }
        if let p = a.pageCount { parts.append("\(p) pages") }
        if !ok { parts.append("MISSING") }
        return parts.joined(separator: " · ")
    }
}
