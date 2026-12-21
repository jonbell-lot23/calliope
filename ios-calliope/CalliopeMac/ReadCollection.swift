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
            VStack(alignment: .leading, spacing: 18) {
                HStack(alignment: .firstTextBaseline) {
                    Text("Read").font(.system(.title2, design: .serif).weight(.semibold))
                    Text("\(books.count + finished.count)").foregroundStyle(.secondary)
                }
                if !finished.isEmpty {
                    VStack(alignment: .leading, spacing: 10) {
                        Text("FINISHED IN CALLIOPE").font(.caption.weight(.semibold)).tracking(1).foregroundStyle(.secondary)
                        LazyVGrid(columns: Array(repeating: GridItem(.fixed(grid.column), spacing: grid.gutter, alignment: .top), count: grid.columns), alignment: .leading, spacing: grid.gutter) {
                            ForEach(finished) { FinishedCover(book: $0) }
                        }
                    }
                }
                ForEach(groups, id: \.0) { name, list in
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

    private var groups: [(String, [ReadBook])] {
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
                if let image { Image(nsImage: image).resizable().aspectRatio(contentMode: .fill) }
                else {
                    ZStack {
                        Color.primary.opacity(0.08)
                        Text(book.title).font(.system(size: 10, design: .serif).weight(.semibold))
                            .multilineTextAlignment(.center).padding(5).foregroundStyle(.secondary)
                    }
                }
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
            if let image { Image(nsImage: image).resizable().aspectRatio(contentMode: .fill) }
            else {
                ZStack {
                    Theme.card
                    VStack(spacing: 6) {
                        Text(title).font(.system(size: max(8, size.width / 9), weight: .semibold, design: .serif))
                        Text(author).font(.system(size: max(7, size.width / 13), design: .serif)).foregroundStyle(.secondary)
                    }
                    .multilineTextAlignment(.center).padding(size.width / 10)
                }
            }
        }
        .frame(width: size.width, height: size.height)
        .clipShape(RoundedRectangle(cornerRadius: 3, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 3, style: .continuous).strokeBorder(.white.opacity(0.12)))
        .task(id: title) {
            if let b = book, let img = CoverStore.cachedCover(for: b.id) { image = img; return }
            let t = title, a = author
            image = await Task.detached { ReadCollection.coverURL(title: t, author: a).flatMap { NSImage(contentsOf: $0) }.map(trimmedCover) }.value
        }
    }
}

/// Shares the Read shelf with the phone: Sync/shelf/read.json and 300-pixel covers, rewriting only what changed.
enum ShelfExport {
    static func publish(root: URL) async {
        await Task.detached(priority: .utility) {
            let books = ReadCollection.load()
            guard !books.isEmpty else { return }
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
                entries.append(.init(title: b.title, author: b.author, group: SharedShelf.group(rating: b.rating), cover: name))
            }
            let shelf = SharedShelf(books: entries)
            let url = root.appendingPathComponent("shelf/read.json")
            if let old = try? Data(contentsOf: url), let o = try? JSONDecoder().decode(SharedShelf.self, from: old), o == shelf { return }
            try? JSONEncoder().encode(shelf).write(to: url, options: .atomic)
        }.value
    }

    /// A cover 300 pixels wide, as JPEG, edge lines trimmed.
    private static func small(_ img: NSImage) -> Data? {
        guard let cg = img.cgImage(forProposedRect: nil, context: nil, hints: nil) else { return nil }
        let t = CoverTrim.trim(cg)
        let w = 300, h = Int(Double(t.height) * 300 / Double(max(t.width, 1)))
        guard let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0,
                                  space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { return nil }
        ctx.interpolationQuality = .high
        ctx.draw(t, in: CGRect(x: 0, y: 0, width: w, height: h))
        guard let out = ctx.makeImage() else { return nil }
        return NSBitmapImageRep(cgImage: out).representation(using: .jpeg, properties: [.compressionFactor: 0.8])
    }
}
