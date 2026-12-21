import AppKit
import SwiftUI

/// What opening Calliope shows: a greeting, the book you were reading with where you were in it, one big
/// "Keep reading", and your streak. Everything administrative is one quiet link away.
struct HomeView: View {
    @Environment(AppModel.self) private var model
    @Environment(ReaderUI.self) private var ui
    @Environment(ActivityStore.self) private var activity
    /// Chosen once per visit, so pre-opening the book can't reshuffle the page.
    @State private var heroID: UUID?
    @State private var lastRead: Date?

    var body: some View {
        ZStack {
            Theme.paper.ignoresSafeArea()
            ScrollView {
                VStack(alignment: .leading, spacing: 34) {
                    Spacer(minLength: 40)
                    Text(Self.greeting()).font(.system(size: 34, weight: .semibold, design: .serif))
                    if let book = hero {
                        HeroCard(book: book, lastRead: lastRead)
                        StreakBlock(book: book)
                    } else {
                        empty
                    }
                    Spacer(minLength: 24)
                    HStack {
                        Button { ui.showingLibrary = true } label: { Text("Other books") }
                            .buttonStyle(.link).keyboardShortcut("l")
                        Text("⌘L").font(.caption).foregroundStyle(.tertiary)
                        Spacer()
                        if let n = ui.notice { Text(n).font(.caption).foregroundStyle(.secondary).lineLimit(2) }
                    }
                }
                .frame(maxWidth: 640, alignment: .leading)
                .padding(.horizontal, 48)
                .padding(.bottom, 28)
                .frame(maxWidth: .infinity)
            }
        }
        .navigationTitle("")
        .onAppear(perform: choose)
        .onChange(of: model.store.books.count) { _, _ in if heroID == nil { choose() } }
    }

    private var hero: Book? { heroID.flatMap { model.store.book($0) } }

    private var empty: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Let’s find you something to read.").font(.system(.title3, design: .serif)).foregroundStyle(.secondary)
            HStack(spacing: 12) {
                Button("Add a Book…") { NotificationCenter.default.post(name: .calliopeImport, object: nil) }
                    .buttonStyle(.borderedProminent).controlSize(.large)
                Button("Import a Folder of Books…") { NotificationCenter.default.post(name: .calliopeImportFolders, object: nil) }
                    .controlSize(.large)
            }
        }
    }

    /// The book last actually read (counted time) on this Mac; failing that, the plan's first "Now" book;
    /// failing that, the book with the newest saved place, or any book.
    private func choose() {
        let store = model.store
        var book: Book?
        var newest = Date.distantPast
        for b in store.books {
            let d = [activity.lastRead(b.id), ui.elsewhere[b.id]?.date].compactMap { $0 }.max()
            if let d, d > newest { newest = d; book = b }
        }
        if book == nil, let plan = model.readingPlan {
            book = plan.now.lazy.compactMap { ReadingPlan.book(for: $0, in: store) }.first
        }
        if book == nil {
            for b in store.books { if let s = store.states[b.id], s.updatedAt > newest { newest = s.updatedAt; book = b } }
        }
        if book == nil { book = store.books.first }
        heroID = book?.id
        lastRead = book.flatMap { activity.lastRead($0.id) }
        // Open it quietly now, so its chapter and place can show and Keep reading is instant.
        if let id = book?.id, model.session?.book.id != id { model.selectedBook = id }
    }

    static func greeting(now: Date = .now) -> String {
        let name = NSFullUserName().split(separator: " ").first.map(String.init) ?? ""
        let h = Calendar.current.component(.hour, from: now)
        let hello = h < 5 ? "Welcome back" : h < 12 ? "Good morning" : h < 18 ? "Good afternoon" : "Good evening"
        return name.isEmpty ? "\(hello)." : "\(hello), \(name)."
    }
}

/// Where you are in the hero book. Uses the pre-opened session for the chapter and passage once its text
/// has loaded; until then, what the saved place alone can say.
private struct HeroCard: View {
    let book: Book
    let lastRead: Date?
    @Environment(AppModel.self) private var model
    @Environment(ReaderUI.self) private var ui

    var body: some View {
        let session = model.session?.book.id == book.id ? model.session : nil
        let place = HeroPlace(book: book, state: model.store.state(for: book.id), session: session, ui: ui)
        HStack(alignment: .top, spacing: 28) {
            CoverView(book: book, image: session?.cover ?? CoverStore.cachedCover(for: book.id))
                .frame(width: 150, height: 225)
            VStack(alignment: .leading, spacing: 10) {
                Text(lastReadLine).font(.callout).foregroundStyle(.secondary)
                VStack(alignment: .leading, spacing: 3) {
                    Text(book.title).font(.system(size: 26, weight: .semibold, design: .serif)).lineLimit(2)
                    if !book.author.isEmpty { Text(book.author).font(.title3).foregroundStyle(.secondary) }
                }
                if let ch = place.chapterLine {
                    Text(ch).font(.callout.weight(.medium)).lineLimit(1)
                }
                if let f = place.fraction, f > 0.001 {
                    ProgressView(value: f).progressViewStyle(.linear).tint(Theme.accent).frame(maxWidth: 320)
                }
                if let p = place.progressLine { Text(p).font(.callout).monospacedDigit().foregroundStyle(.secondary) }
                if let q = place.passage {
                    Text("“…\(q)…”")
                        .font(.system(size: 15, design: .serif)).italic()
                        .foregroundStyle(.secondary).lineLimit(3).lineSpacing(3)
                        .padding(.top, 4)
                        .transition(.opacity)
                } else if session?.isLoading == true {
                    Text("Finding your place…").font(.caption).foregroundStyle(.tertiary)
                }
                Spacer(minLength: 6)
                HStack(spacing: 10) {
                    Button { ui.open(book.id, model: model) } label: {
                        Text(place.started ? "Keep reading" : "Start reading").font(.title3.weight(.semibold)).padding(.horizontal, 14).padding(.vertical, 4)
                    }
                    .buttonStyle(.borderedProminent).controlSize(.extraLarge)
                    .keyboardShortcut(.defaultAction)
                    if book.hasAudio {
                        Button("Listen instead") { ui.open(book.id, model: model, start: .listen) }.controlSize(.large)
                    }
                    Button("Start a 25-minute session") { ui.open(book.id, model: model, start: .session(25)) }.controlSize(.large)
                }
                if let p = ui.pickUp[book.id] {
                    Button {
                        PlaceSyncer.adopt(p, model: model)
                        ui.pickUp[book.id] = nil
                    } label: {
                        Label("Pick up at \(Int((p.fraction * 100).rounded()))%, where you were on \(p.source)", systemImage: "iphone.and.arrow.forward")
                    }
                    .buttonStyle(.link)
                }
            }
        }
        .animation(.easeInOut(duration: 0.3), value: place.passage)
    }

    private var lastReadLine: String {
        let f = RelativeDateTimeFormatter()
        f.unitsStyle = .full
        if let e = ui.elsewhere[book.id], e.date > (lastRead ?? .distantPast) {
            return "You last read this on \(e.source) \(f.localizedString(for: e.date, relativeTo: .now))."
        }
        guard let d = lastRead else {
            let s = model.store.states[book.id]
            let begun = (s?.narratorTime ?? 0) > 30 || (s?.reading.word ?? 0) > 50
            return begun ? "Pick up where you left off." : "Ready when you are. You haven’t started this one on this Mac."
        }
        if Date().timeIntervalSince(d) < 90 { return "You were reading this just now." }
        return "You last read this \(f.localizedString(for: d, relativeTo: .now))."
    }
}

/// Everything the Home screen says about a place in a book, worked out from the saved state and,
/// when it has loaded, the open session.
@MainActor
struct HeroPlace {
    var fraction: Double?
    var progressLine: String?
    var chapterLine: String?
    var passage: String?
    var timeLeft: Double?
    var started = false

    init(book: Book, state: ReadingState, session: ReaderSession?, ui: ReaderUI) {
        let audioPlace = book.hasAudio && state.mode != .read
        started = state.narratorTime > 30 || state.reading.word > 50
        let total = book.totalDuration
        if audioPlace, total > 0 { fraction = min(1, state.narratorTime / total) }
        if let s = session, !s.isLoading, let text = s.text, !text.isEmpty {
            let word = audioPlace ? (s.narratorWord ?? text.resolve(state.reading)) : text.resolve(state.reading)
            if !audioPlace { fraction = Double(word) / Double(max(1, text.words.count)) }
            let chapters = ui.chapters(for: s)
            if let (i, _) = Chapters.locate(word, in: chapters, wordCount: text.words.count) {
                let t = chapters[i].title
                chapterLine = t.lowercased().hasPrefix("chapter") || t.first?.isNumber == true ? t : "Chapter \(i + 1): \(t)"
            }
            if started { passage = text.passage(around: word, before: 14, after: 26) }
            if !book.hasAudio { timeLeft = Double(text.words.count - word) / 250 * 60 }
        }
        if book.hasAudio, let f = fraction { timeLeft = (1 - f) * total / max(state.speed, 0.5) }
        if let f = fraction {
            var line = "\(Int((f * 100).rounded()))% through"
            if let t = timeLeft {
                line += " · about \(Self.duration(t)) left"
                if book.hasAudio { line += " at \(String(format: "%g", state.speed))×" }
            }
            progressLine = line
        } else if let pages = book.pdf?.pageCount, pages > 0 {
            progressLine = "\(pages) pages"
        }
    }

    static func duration(_ s: Double) -> String {
        let m = Int((max(0, s) / 60).rounded())
        return m >= 60 ? "\(m / 60)h \(m % 60)m" : "\(m)m"
    }
}

/// The streak: proud of the run so far, and something to look forward to.
private struct StreakBlock: View {
    let book: Book
    @Environment(ActivityStore.self) private var activity
    @Environment(AppModel.self) private var model
    @Environment(ReaderUI.self) private var ui

    var body: some View {
        let log = activity.log
        let streak = Streaks.current(log)
        let today = Streaks.todayCounts(log)
        let longest = Streaks.longest(log)
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .firstTextBaseline, spacing: 14) {
                Text(streak > 0 ? "🔥 \(streak)-day streak" : "No streak yet")
                    .font(.system(size: 20, weight: .semibold, design: .serif))
                WeekDots(log: log)
            }
            Text(Streaks.todayLine(streak: streak, todayCounts: today)).font(.callout)
            VStack(alignment: .leading, spacing: 4) {
                if let g = Streaks.nextGoal(streak: streak, longest: longest) {
                    Label(g, systemImage: "flag").font(.callout).foregroundStyle(.secondary)
                }
                if longest > 0 {
                    Label("Longest streak so far: \(longest) day\(longest == 1 ? "" : "s")", systemImage: "trophy").font(.callout).foregroundStyle(.secondary)
                }
                if let f = finishLine {
                    Label(f, systemImage: "calendar").font(.callout).foregroundStyle(.secondary)
                }
            }
            if longest == 0, log.startedOn == Streaks.key(.now) {
                Text("Streaks start counting today on this Mac: 5 minutes of reading or listening makes a day.")
                    .font(.caption).foregroundStyle(.tertiary)
            }
        }
        .padding(20)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Theme.card, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
    }

    /// "At 30 minutes a day you'll finish Reality Is Broken on Friday."
    private var finishLine: String? {
        let session = model.session?.book.id == book.id ? model.session : nil
        let place = HeroPlace(book: book, state: model.store.state(for: book.id), session: session, ui: ui)
        guard let left = place.timeLeft, left > 60 else { return nil }
        let days = Int((left / 1800).rounded(.up))
        let cal = Calendar.current
        guard let end = cal.date(byAdding: .day, value: days - 1, to: .now) else { return nil }
        let when: String
        if days <= 1 { when = "today" }
        else if days == 2 { when = "tomorrow" }
        else if days <= 6 { when = "on " + end.formatted(.dateTime.weekday(.wide)) }
        else { when = "by " + end.formatted(.dateTime.day().month(.wide)) }
        return "At 30 minutes a day you’ll finish \(book.title) \(when)."
    }
}

/// This week as seven dots: filled on days that counted, today outlined until it does.
private struct WeekDots: View {
    let log: ActivityLog

    var body: some View {
        let cal = Calendar.current
        let today = cal.startOfDay(for: .now)
        let start = cal.dateInterval(of: .weekOfYear, for: today)?.start ?? today
        HStack(spacing: 7) {
            ForEach(0..<7, id: \.self) { i in
                let d = cal.date(byAdding: .day, value: i, to: start) ?? today
                let counted = Streaks.qualifies(log.days[Streaks.key(d)])
                let isToday = cal.isDate(d, inSameDayAs: today)
                VStack(spacing: 3) {
                    ZStack {
                        Circle().fill(counted ? Theme.accent : Color.primary.opacity(d > today ? 0.04 : 0.1))
                        if isToday && !counted { Circle().strokeBorder(Theme.accent, lineWidth: 1.5) }
                    }
                    .frame(width: 14, height: 14)
                    Text(d.formatted(.dateTime.weekday(.narrow))).font(.system(size: 9)).foregroundStyle(isToday ? Theme.accent : .secondary)
                }
                .help(d.formatted(date: .abbreviated, time: .omitted))
            }
        }
    }
}
