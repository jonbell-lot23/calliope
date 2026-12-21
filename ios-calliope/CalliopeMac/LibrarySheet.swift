import AppKit
import SwiftUI

/// Everything that isn't reading: your books as covers, the reading plan, hosted books to download,
/// and adding more. Opened from Home with ⌘L.
struct LibrarySheet: View {
    @Environment(AppModel.self) private var model
    @Environment(ReaderUI.self) private var ui
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        HStack(spacing: 0) {
            ScrollView {
                VStack(alignment: .leading, spacing: 30) {
                    shelf
                    ReadShelf()
                }
                .padding(28)
            }
            .frame(maxWidth: .infinity)
            .background(Theme.paper)
            Divider()
            List {
                if let plan = model.readingPlan { MacReadingPlanSection(plan: plan) }
                if !model.downloadableBooks.isEmpty {
                    Section("Your hosted books") { ForEach(model.downloadableBooks) { CatalogRow(book: $0) } }
                }
            }
            .listStyle(.sidebar)
            .frame(width: 300)
        }
        .frame(minWidth: 940, idealWidth: 1080, minHeight: 620, idealHeight: 720)
        .toolbar {
            ToolbarItem(placement: .cancellationAction) { Button("Done") { dismiss() } }
            ToolbarItemGroup(placement: .primaryAction) {
                Button("Add Book…") { NotificationCenter.default.post(name: .calliopeImport, object: nil) }
                Button("Import Folder…") { NotificationCenter.default.post(name: .calliopeImportFolders, object: nil) }
            }
        }
    }

    private var books: [Book] {
        model.store.books.sorted {
            let a = model.store.states[$0.id]?.updatedAt ?? $0.lastOpenedAt ?? $0.createdAt
            let b = model.store.states[$1.id]?.updatedAt ?? $1.lastOpenedAt ?? $1.createdAt
            return a > b
        }
    }

    private var shelf: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .firstTextBaseline) {
                Text("In Calliope").font(.system(.title2, design: .serif).weight(.semibold))
                Text("\(books.count)").foregroundStyle(.secondary)
                Spacer()
                if let n = ui.notice { Text(n).font(.caption).foregroundStyle(.secondary).lineLimit(2) }
            }
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 128, maximum: 150), spacing: 22, alignment: .top)], alignment: .leading, spacing: 26) {
                ForEach(books) { b in LibraryCover(book: b) }
            }
        }
    }
}

/// A large cover with how far you are, which opens the book.
private struct LibraryCover: View {
    let book: Book
    @Environment(AppModel.self) private var model
    @Environment(ReaderUI.self) private var ui
    @State private var hover = false

    var body: some View {
        let s = model.store.states[book.id]
        let p: Double? = {
            guard let s else { return nil }
            if book.hasAudio, book.totalDuration > 0, s.narratorTime > 1 { return min(1, s.narratorTime / book.totalDuration) }
            if let pages = book.pdf?.pageCount, pages > 0, s.reading.page > 0 { return min(1, Double(s.reading.page) / Double(pages)) }
            return nil
        }()
        Button { ui.open(book.id, model: model) } label: {
            VStack(alignment: .leading, spacing: 7) {
                CoverView(book: book, image: CoverStore.cachedCover(for: book.id))
                    .aspectRatio(2 / 3, contentMode: .fit)
                    .shadow(color: .black.opacity(hover ? 0.25 : 0.12), radius: hover ? 10 : 4, y: hover ? 6 : 2)
                    .scaleEffect(hover ? 1.03 : 1)
                if let p {
                    ProgressView(value: p).progressViewStyle(.linear).controlSize(.mini).tint(Theme.accent)
                    Text("\(Int((p * 100).rounded()))%").font(.caption2).monospacedDigit().foregroundStyle(.secondary)
                } else {
                    Text("Not started").font(.caption2).foregroundStyle(.tertiary)
                }
                Text(book.title).font(.system(.callout, design: .serif).weight(.semibold)).lineLimit(2)
                if !book.author.isEmpty { Text(book.author).font(.caption).foregroundStyle(.secondary).lineLimit(1) }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { h in withAnimation(.easeOut(duration: 0.15)) { hover = h } }
        .contextMenu {
            Button("Show Files in Finder") { NSWorkspace.shared.activateFileViewerSelecting([model.store.paths.folder(for: book.id)]) }
            Divider()
            Button("Remove from Library", role: .destructive) { model.remove(book.id) }
        }
    }
}
