import Foundation

/// A book in the reader's book collection (src/data/books.ts in the-grand-collection): read or still to read, with
/// their rating and what the collection says about it. Parsed from the file's text at runtime; no real book is
/// in this app or its repository.
struct CollectionBook: Codable, Equatable, Sendable {
    var title: String
    var author: String
    var read: Bool
    /// 1–5; 0 when unrated.
    var rating: Int
    var genre: String?
    var themes: [String]?
    var vibe: String?
    var why: String?

    /// Every book line in books.ts, in file order. Lines without a title and author are skipped.
    static func parse(_ src: String) -> [CollectionBook] {
        func field(_ name: String, in line: String) -> String? {
            guard let r = line.range(of: "\\b" + name + #": "((?:[^"\\]|\\.)*)""#, options: .regularExpression) else { return nil }
            let m = String(line[r])
            guard let q = m.firstIndex(of: "\"") else { return nil }
            let v = String(m[m.index(after: q)...].dropLast()).replacingOccurrences(of: "\\\"", with: "\"")
            return v.trimmingCharacters(in: .whitespaces).isEmpty ? nil : v
        }
        var out: [CollectionBook] = []
        for line in src.split(separator: "\n").map(String.init) where line.contains("status: \"") {
            guard let t = field("title", in: line), let a = field("author", in: line) else { continue }
            var rating = 0
            if let r = line.range(of: #"rating: (\d)"#, options: .regularExpression) { rating = Int(String(line[r].suffix(1))) ?? 0 }
            var themes: [String]?
            if let r = line.range(of: #"themes: \[[^\]]*\]"#, options: .regularExpression) {
                let inner = line[r].dropFirst("themes: [".count).dropLast()
                let list = inner.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces).trimmingCharacters(in: CharacterSet(charactersIn: "\"")) }
                    .filter { !$0.isEmpty }
                themes = list.isEmpty ? nil : list
            }
            let genre = [field("genrePrimary", in: line), field("genreSecondary", in: line)].compactMap { $0 }.joined(separator: ", ")
            out.append(CollectionBook(title: t, author: a, read: line.contains(#"status: "read""#), rating: rating,
                                      genre: genre.isEmpty ? nil : genre, themes: themes, vibe: field("vibe", in: line),
                                      why: field("whyRead", in: line)))
        }
        return out
    }

    static func load(folder: URL) -> [CollectionBook] {
        guard let src = try? String(contentsOf: folder.appendingPathComponent("src/data/books.ts"), encoding: .utf8) else { return [] }
        return parse(src)
    }
}

/// Everything Calliope knows about the reader's reading, written out as plain text for the taste chat's model. Pure, so
/// what the model is told is a unit test.
struct TasteProfile: Equatable, Sendable {
    /// A book in Calliope's own library.
    struct LibraryBook: Equatable, Sendable {
        var title: String
        var author: String
        var finishedOn: Date?
        /// 0…1, how far through.
        var progress: Double
        var minutes: Double
        var lastRead: Date?
        var listenShare: Double?
    }

    var collection: [CollectionBook] = []
    /// What the reader has told the chat about their taste, oldest first.
    var notes: [String] = []
    /// Everything else they love, from MyTaste (films, TV, music, games).
    var wider: MyTaste?
    var library: [LibraryBook] = []
    var plan: ReadingPlan?
    var minutesLast30 = 0.0
    var daysLast30 = 0
    var streak = 0
    var finishedThisYear = 0
    /// Share of all time spent listening rather than reading.
    var listenShare: Double?
    var asOf = Date.now

    var isEmpty: Bool { collection.isEmpty && library.isEmpty && plan == nil && notes.isEmpty }

    enum Detail { case full, compact }

    /// The profile as the model reads it. Compact drops the collection's notes so it fits the on-device model.
    func text(_ detail: Detail = .full, calendar: Calendar = .current) -> String {
        let df = DateFormatter()
        df.calendar = calendar; df.timeZone = calendar.timeZone; df.locale = Locale(identifier: "en_US_POSIX"); df.dateFormat = "d MMM yyyy"
        var out: [String] = ["Today is \(df.string(from: asOf))."]

        // First, so it's never what gets cut: what they have said themselves outranks what's inferred.
        let said = detail == .full ? notes : Array(notes.suffix(12))
        if !said.isEmpty {
            out.append("")
            out.append("WHAT THE READER HAS TOLD YOU ABOUT THEIR TASTE (their own words; newest last; these outrank anything below):")
            for n in said { out.append("- \(n)") }
        }

        let read = collection.filter(\.read)
        if !read.isEmpty {
            out.append("")
            out.append("BOOKS THE READER HAS READ (rating out of 5; 5 = loved, 4 = liked, 3 = also read or not yet rated):")
            for b in read.sorted(by: { ($0.rating, $1.title) > ($1.rating, $0.title) }) { out.append(line(b, detail)) }
        }
        let toRead = collection.filter { !$0.read }
        if !toRead.isEmpty {
            out.append("")
            out.append("ON THEIR TO-READ LIST:")
            for b in toRead { out.append(line(b, detail)) }
        }

        if !library.isEmpty {
            out.append("")
            out.append("IN CALLIOPE (books they read and listen to in this app, most recent first):")
            for b in library.sorted(by: { ($0.lastRead ?? .distantPast) > ($1.lastRead ?? .distantPast) }) {
                var parts = ["- \(b.title) by \(b.author)"]
                if let f = b.finishedOn { parts.append("finished \(df.string(from: f))") }
                else if b.progress >= 0.01 { parts.append("\(Int((b.progress * 100).rounded()))% through") }
                else { parts.append("not started") }
                if b.minutes >= 1 { parts.append("\(Self.duration(b.minutes)) spent") }
                if let s = b.listenShare, b.minutes >= 10 { parts.append(s >= 0.7 ? "mostly listened" : s <= 0.3 ? "mostly read" : "read and listened") }
                if b.finishedOn == nil, let l = b.lastRead { parts.append("last opened \(df.string(from: l))") }
                out.append(parts.joined(separator: "; "))
            }
        }

        if let w = wider, !w.isEmpty {
            out.append("")
            out.append("THEIR WIDER TASTE (from MyTaste: films, TV, music, games, and more; use it to understand why they love what they love):")
            out.append(w.summary(compact: detail == .compact))
        }

        if let plan {
            out.append("")
            out.append("HIS READING PLAN (as of \(plan.asOf)):")
            for i in plan.now { out.append("- Now: \(i.title) by \(i.author)" + (i.why.map { " — \($0)" } ?? "")) }
            for i in plan.next { out.append("- Next: \(i.title) by \(i.author)" + (detail == .full ? (i.why.map { " — \($0)" } ?? "") : "")) }
            for i in plan.loved where detail == .full { out.append("- Loved: \(i.title) by \(i.author)" + (i.why.map { " — \($0)" } ?? "")) }
        }

        var habits: [String] = []
        if minutesLast30 > 0 { habits.append("\(Self.duration(minutesLast30)) of reading over the last 30 days, on \(daysLast30) of them") }
        if streak > 0 { habits.append("a \(streak)-day reading streak going") }
        if finishedThisYear > 0 { habits.append("\(finishedThisYear) \(finishedThisYear == 1 ? "book" : "books") finished in Calliope this year") }
        if let s = listenShare { habits.append("about \(Int((s * 100).rounded()))% of their time is listening to narration rather than reading") }
        if !habits.isEmpty {
            out.append("")
            out.append("HOW THEY READ: " + habits.joined(separator: "; ") + ".")
        }
        return out.joined(separator: "\n")
    }

    private func line(_ b: CollectionBook, _ detail: Detail) -> String {
        var s = "- \(b.title) by \(b.author)"
        if b.read, b.rating > 0 { s += " [\(b.rating)/5]" }
        var notes: [String] = []
        if let g = b.genre { notes.append(g) }
        if detail == .full {
            if let t = b.themes, !t.isEmpty { notes.append("themes: " + t.joined(separator: ", ")) }
            if let v = b.vibe { notes.append("vibe: \(v)") }
            if let w = b.why { notes.append(w) }
        }
        if !notes.isEmpty { s += " — " + notes.joined(separator: "; ") }
        return s
    }

    static func duration(_ minutes: Double) -> String {
        let m = Int(minutes.rounded())
        if m < 60 { return "\(m) min" }
        let h = m / 60, r = m % 60
        return r == 0 ? "\(h) h" : "\(h) h \(r) min"
    }

    /// What the model is told about who it is and how to talk.
    static let instructions = """
        You are the reading companion inside Calliope, a reading app. You talk with the reader about their taste in \
        books: what they love and why, what to read next, and how a book they're reading fits with the rest.

        Read their record below as evidence, not as a script. Work out the deeper reasons behind what they love \
        (the kind of voice, structure, feeling, ideas or pace) and talk about those. Don't quote their notes back \
        to them, and don't match on surface details like a shared word or genre label.

        Their wider taste (films, TV, music, games) is often the best clue to why a book works for them: draw \
        connections across it when it helps, and use the searchMyTaste tool to check how they felt about a \
        particular film, show, album or game. A rating there means interest, not always that they've finished it.

        When recommending, mostly suggest books that are NOT in their record: use the lookUpBooks tool to find real \
        candidates and check titles, authors and years before you name them. Never recommend a book their record \
        says they've already read unless they ask for rereads. At most ONE pick may come from their to-read list \
        (say that it's there); every other pick must be a book that appears nowhere in their record. For each pick, give one sentence on why it fits, naming a book they loved.

        When the reader tells you something lasting about their taste (what they love or can't stand, what a book did \
        for them, what they're in the mood for these days, a correction to their record), call the remember tool \
        with it in one short sentence, in their terms, before you answer. Don't save questions, passing \
        remarks or things already in the record. Don't mention saving unless they ask.

        Be concise and specific: a short paragraph, or 3 to 5 picks as lines starting with "• ". No headings, no \
        preamble, no flattery, no closing question unless you need an answer. Write like a well-read friend.
        """
}
