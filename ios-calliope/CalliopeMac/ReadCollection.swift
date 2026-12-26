import AppKit
import SwiftUI

/// Books Jon has already read, with their covers, read at runtime from his book-collection site's folder
/// (titles, authors, ratings and cover images only). Nothing of it is in this app or its repository; with no
/// folder there is no shelf. The folder defaults to ~/cmd/the-grand-collection and can be changed with
/// `defaults write com.lot23.calliope.mac collectionFolder <path>`.
struct ReadBook: Identifiable, Hashable, Sendable {
    var title: String
    var author: String
    var rating: Int
    var cover: URL?
    var id: String { title + "|" + author }
}

enum ReadCollection {
    static var folder: URL {
        if let p = UserDefaults.standard.string(forKey: "collectionFolder") { return URL(fileURLWithPath: (p as NSString).expandingTildeInPath) }
        return FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("cmd/the-grand-collection")
    }

    /// The site's slug rule: lowercase, ' → -, drop anything not a word character, space or hyphen,
    /// spaces → -, squeeze hyphens.
    static func slug(_ s: String) -> String {
        var out = ""
        for ch in s.lowercased().replacingOccurrences(of: "'", with: "-") {
            if ch.isASCII && (ch.isLetter || ch.isNumber || ch == "_" || ch == "-") { out.append(ch) }
            else if ch.isWhitespace { out.append("-") }
        }
        while out.contains("--") { out = out.replacingOccurrences(of: "--", with: "-") }
        return out
    }

    static func coverURL(title: String, author: String) -> URL? {
        let covers = folder.appendingPathComponent("public/covers")
        let candidates = [
            covers.appendingPathComponent("reading/\(slug(title)).jpg"),
            covers.appendingPathComponent("\(slug(title))-\(slug(author))-cover.jpg"),
        ]
        return candidates.first { FileManager.default.fileExists(atPath: $0.path) }
    }

    /// Every `status: "read"` line in src/data/books.ts, best rated first.
    static func load() -> [ReadBook] {
        guard let src = try? String(contentsOf: folder.appendingPathComponent("src/data/books.ts"), encoding: .utf8) else { return [] }
        func field(_ name: String, in line: String) -> String? {
            guard let r = line.range(of: name + #": "((?:[^"\\]|\\.)*)""#, options: .regularExpression) else { return nil }
            let m = String(line[r])
            return String(m.dropFirst(name.count + 3).dropLast()).replacingOccurrences(of: "\\\"", with: "\"")
        }
        var out: [ReadBook] = []
        for line in src.split(separator: "\n").map(String.init) where line.contains(#"status: "read""#) {
            guard let t = field("title", in: line), let a = field("author", in: line) else { continue }
            var rating = 0
            if let r = line.range(of: #"rating: (\d)"#, options: .regularExpression) { rating = Int(line[r].last.map(String.init) ?? "") ?? 0 }
            out.append(ReadBook(title: t, author: a, rating: rating, cover: coverURL(title: t, author: a)))
        }
        return out
    }
}

/// The shelf of books already read. The site keeps no dates, so it's grouped by how much he liked them.
struct ReadShelf: View {
    @State private var books: [ReadBook] = []
    @Environment(\.macGrid) private var grid
    @Environment(AppModel.self) private var model

    var body: some View {
        let finished = model.finishedBooks
        Group {
        if !books.isEmpty || !finished.isEmpty {
            let shown = books.filter { r in !finished.contains { CollectionEntry.sameTitle($0.title, r.title) } }.count
            VStack(alignment: .leading, spacing: 18) {
                HStack(alignment: .firstTextBaseline) {
                    Text("Read").font(.system(.title2, design: .serif).weight(.semibold))
                    Text("\(shown + finished.count)").foregroundStyle(.secondary)
                }
                if !finished.isEmpty {
                    VStack(alignment: .leading, spacing: 10) {
                        Text("FINISHED IN CALLIOPE").font(.caption.weight(.semibold)).tracking(1).foregroundStyle(.secondary)
                        LazyVGrid(columns: Array(repeating: GridItem(.fixed(grid.column), spacing: grid.gutter, alignment: .top), count: grid.columns), alignment: .leading, spacing: grid.gutter) {
                            ForEach(finished) { FinishedCover(book: $0) }
                        }
                    }
                }
                ForEach(groups(without: finished), id: \.0) { name, list in
                    VStack(alignment: .leading, spacing: 10) {
                        Text(name).font(.caption.weight(.semibold)).tracking(1).foregroundStyle(.secondary)
                        LazyVGrid(columns: Array(repeating: GridItem(.fixed(grid.column), spacing: grid.gutter), count: grid.columns), alignment: .leading, spacing: grid.gutter) {
                            ForEach(list) { ReadCover(book: $0) }
                        }
                    }
                }
            }
        } else {
            Color.clear.frame(height: 1)
        }
        }
        .task { if books.isEmpty { books = await Task.detached { ReadCollection.load() }.value } }
    }

    /// The collection's books, less any also shown as finished in Calliope.
    private func groups(without finished: [Book]) -> [(String, [ReadBook])] {
        let books = self.books.filter { r in !finished.contains { CollectionEntry.sameTitle($0.title, r.title) } }
        let loved = books.filter { $0.rating >= 5 }, liked = books.filter { $0.rating == 4 }, rest = books.filter { $0.rating < 4 }
        return [("LOVED", loved), ("LIKED", liked), ("ALSO READ", rest)].filter { !$0.1.isEmpty }
    }
}

private struct ReadCover: View {
    let book: ReadBook
    @State private var image: NSImage?
    @State private var hover = false

    var body: some View {
        ZStack(alignment: .bottomLeading) {
            Group {
                if let image { Color.clear.overlay(alignment: .bottom) { Image(nsImage: image).resizable().aspectRatio(contentMode: .fit) } }
                else { TypeCover(title: book.title, author: book.author) }
            }
            .aspectRatio(2 / 3, contentMode: .fit)
            .clipShape(RoundedRectangle(cornerRadius: 3, style: .continuous))
            .shadow(color: .black.opacity(hover ? 0.25 : 0.1), radius: hover ? 6 : 2, y: hover ? 3 : 1)
            if hover {
                VStack(alignment: .leading, spacing: 1) {
                    Text(book.title).font(.system(size: 10, weight: .semibold)).lineLimit(3)
                    Text(book.author).font(.system(size: 9)).lineLimit(1).opacity(0.85)
                }
                .foregroundStyle(.white).padding(5)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(.black.opacity(0.65))
                .clipShape(RoundedRectangle(cornerRadius: 3, style: .continuous))
                .transition(.opacity)
            }
        }
        .onHover { h in withAnimation(.easeOut(duration: 0.12)) { hover = h } }
        .help("\(book.title) — \(book.author)")
        .task {
            guard image == nil, let u = book.cover else { return }
            image = await Task.detached { NSImage(contentsOf: u).map(trimmedCover) }.value
        }
    }
}

/// A cover for a reading-plan book: the copy in Calliope if there is one, else the collection's,
/// else a plain typographic one.
struct PlanCover: View {
    let title: String
    let author: String
    var book: Book?
    var size = CGSize(width: 34, height: 51)
    @State private var image: NSImage?

    var body: some View {
        Group {
            if let image { Color.clear.overlay(alignment: .bottom) { Image(nsImage: image).resizable().aspectRatio(contentMode: .fit) } }
            else { TypeCover(title: title, author: author) }
        }
        .frame(width: size.width, height: size.height)
        .clipShape(RoundedRectangle(cornerRadius: 3, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 3, style: .continuous).strokeBorder(.white.opacity(0.12)))
        .task(id: "\(title)#\(CoverCache.shared.generation)") {
            if let b = book, let img = CoverStore.cachedCover(for: b.id) { image = img; return }
            let t = title, a = author
            // The collection's cover, else one fetched for it (CoverFetcher), else the typographic cover.
            image = await Task.detached {
                (ReadCollection.coverURL(title: t, author: a) ?? CoverFetcher.cached(title: t, author: a))
                    .flatMap { NSImage(contentsOf: $0) }.map(trimmedCover)
            }.value
        }
    }
}

/// Shares the Read shelf with the phone: Sync/shelf/read.json and 300-pixel covers, rewriting only what changed.
enum ShelfExport {
    static func publish(root: URL) async {
        // MyTaste's digest goes along for the phone's taste chat.
        await Task.detached(priority: .utility) { MyTaste.load(folder: MyTasteFolder.url)?.publish(cloudRoot: root) }.value
        await Task.detached(priority: .utility) {
            let books = ReadCollection.load()
            guard !books.isEmpty else { return }
            // The collection's notes on each book, and its to-read list, go along for the phone's taste chat.
            let all = CollectionBook.load(folder: ReadCollection.folder)
            let notes = Dictionary(all.filter(\.read).map { ($0.title + "|" + $0.author, $0) }, uniquingKeysWith: { a, _ in a })
            let fm = FileManager.default
            let dir = root.appendingPathComponent("shelf/covers", isDirectory: true)
            try? fm.createDirectory(at: dir, withIntermediateDirectories: true)
            var entries: [SharedShelf.Entry] = []
            for b in books {
                var name: String?
                if let src = b.cover {
                    let n = ReadCollection.slug(b.title + " " + b.author) + ".jpg"
                    let dest = dir.appendingPathComponent(n)
                    if !fm.fileExists(atPath: dest.path), let img = NSImage(contentsOf: src) {
                        try? small(img)?.write(to: dest, options: .atomic)
                    }
                    if fm.fileExists(atPath: dest.path) { name = n }
                }
                let m = notes[b.id]
                entries.append(.init(title: b.title, author: b.author, group: SharedShelf.group(rating: b.rating), cover: name,
                                     rating: b.rating, genre: m?.genre, themes: m?.themes, vibe: m?.vibe, why: m?.why))
            }
            let toRead = all.filter { !$0.read }.map {
                SharedShelf.Entry(title: $0.title, author: $0.author, group: "To read", genre: $0.genre, themes: $0.themes, vibe: $0.vibe, why: $0.why)
            }
            let shelf = SharedShelf(books: entries, toRead: toRead.isEmpty ? nil : toRead)
            let url = root.appendingPathComponent("shelf/read.json")
            if let old = try? Data(contentsOf: url), let o = try? JSONDecoder().decode(SharedShelf.self, from: old), o == shelf { return }
            try? JSONEncoder().encode(shelf).write(to: url, options: .atomic)
        }.value
    }

    /// A cover 300 pixels wide, as JPEG, edge lines trimmed.
    static func small(_ img: NSImage, width w: Int = 300) -> Data? {
        guard let cg = img.cgImage(forProposedRect: nil, context: nil, hints: nil) else { return nil }
        let t = CoverTrim.trim(cg)
        let h = Int(Double(t.height) * Double(w) / Double(max(t.width, 1)))
        guard let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0,
                                  space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { return nil }
        ctx.interpolationQuality = .high
        ctx.draw(t, in: CGRect(x: 0, y: 0, width: w, height: h))
        guard let out = ctx.makeImage() else { return nil }
        return NSBitmapImageRep(cgImage: out).representation(using: .jpeg, properties: [.compressionFactor: 0.8])
    }
}

/// Every book finished in Calliope goes into the book collection as read (src/data/books.ts), with its cover
/// in public/covers, once. Marking a book not finished leaves it there. Only the Mac can reach that folder;
/// a book finished on the phone arrives here by sync and is written then. Nothing is committed or pushed.
enum CollectionWriter {
    struct Item: Sendable { var title: String; var author: String; var finishedOn: Date; var cover: Data?; var whyRead: String? = nil }

    /// What the last write for a book changed, so an Undo can take it back out: the file before and after
    /// that book's edit, and a cover it added.
    struct Edit: Sendable { var before: String; var after: String; var cover: URL? }
    @MainActor static var edits: [String: Edit] = [:]

    /// Returns a line per change, for a notice.
    static func write(_ items: [Item], folder: URL = ReadCollection.folder) async -> [String] {
        let (notes, made) = await Task.detached(priority: .utility) { () -> ([String], [String: Edit]) in
            let file = folder.appendingPathComponent("src/data/books.ts")
            guard var text = try? String(contentsOf: file, encoding: .utf8) else { return ([], [:]) }
            var notes: [String] = [], made: [String: Edit] = [:]
            for it in items {
                guard let r = CollectionEntry.apply(to: text, title: it.title, author: it.author, finishedOn: it.finishedOn, whyRead: it.whyRead) else { continue }
                var edit = Edit(before: text, after: r.text, cover: nil)
                text = r.text
                notes.append(r.change == .added ? "Added \(it.title) to your book collection" : "Marked \(it.title) read in your book collection")
                let cover = folder.appendingPathComponent("public/covers/\(ReadCollection.slug(it.title))-\(ReadCollection.slug(it.author))-cover.jpg")
                if !FileManager.default.fileExists(atPath: cover.path), let d = it.cover, (try? d.write(to: cover, options: .atomic)) != nil {
                    edit.cover = cover
                }
                made[ReadCollection.slug(it.title)] = edit
            }
            if !notes.isEmpty { try? text.write(to: file, atomically: true, encoding: .utf8) }
            return (notes, made)
        }.value
        await MainActor.run { edits.merge(made) { $1 } }
        return notes
    }

    /// Takes a just-finished book back out of the collection, if the file is still as that write left it
    /// (nothing else has changed it since). Returns whether it did.
    @MainActor static func undo(title: String, folder: URL = ReadCollection.folder) -> Bool {
        let key = ReadCollection.slug(title)
        guard let e = edits[key] else { return false }
        let file = folder.appendingPathComponent("src/data/books.ts")
        guard let now = try? String(contentsOf: file, encoding: .utf8), now == e.after else { return false }
        guard (try? e.before.write(to: file, atomically: true, encoding: .utf8)) != nil else { return false }
        if let c = e.cover { try? FileManager.default.removeItem(at: c) }
        edits[key] = nil
        return true
    }

    @MainActor static func sync(_ model: AppModel) async -> [String] {
        var items = model.finishedBooks.map { b in
            Item(title: b.title, author: b.author, finishedOn: model.store.states[b.id]?.finish?.finishedOn ?? .now,
                 cover: CoverStore.cachedCover(for: b.id).flatMap { ShelfExport.small($0, width: 400) })
        }
        // Books finished that aren't in Calliope, with the cover found for them.
        for f in model.mind.finished ?? [] {
            let cover = (CoverFetcher.cached(title: f.title, author: f.author) ?? ReadCollection.coverURL(title: f.title, author: f.author))
                .flatMap { NSImage(contentsOf: $0) }.flatMap { ShelfExport.small($0, width: 400) }
            // Only a year known: say so, never a made-up day.
            let year = Calendar.current.component(.year, from: f.finishedOn)
            let why = f.yearOnly == true ? "Finished in \(year)" + (f.source.map { ", in \($0)" } ?? "") + "." : nil
            items.append(Item(title: f.title, author: f.author, finishedOn: f.finishedOn, cover: cover, whyRead: why))
        }
        guard !items.isEmpty else { return [] }
        return await write(items)
    }
}
