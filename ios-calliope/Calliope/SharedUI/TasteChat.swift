import Foundation
import FoundationModels
import Observation
import SwiftUI

/// A conversation with Apple's model about Jon's taste, grounded in his reading record (`TasteProfile`).
/// Private Cloud Compute when this build is entitled to it and Apple can serve it; the on-device model when
/// not, with the shorter profile it has room for. Nothing is kept once the page closes.
@MainActor @Observable
final class TasteChat {
    struct Message: Identifiable, Equatable {
        enum Role { case me, calliope }
        var id = UUID()
        var role: Role
        var text: String
        var failed = false
    }

    enum Engine: Equatable {
        case cloud, device
        case unavailable(String)

        var label: String {
            switch self {
            case .cloud: "Private Cloud Compute"
            case .device: "On-device model"
            case .unavailable: "No model"
            }
        }
    }

    private(set) var messages: [Message] = []
    private(set) var busy = false
    private(set) var engine: Engine = .unavailable("Loading…")
    private(set) var profile = TasteProfile()
    private(set) var loaded = false
    /// What it remembers from earlier conversations, and anything said in this one.
    private(set) var memory = TasteMemory()
    @ObservationIgnored private var memoryURL: URL?
    /// Notes the model saved during the answer in progress.
    @ObservationIgnored private var savedThisTurn = 0
    @ObservationIgnored private var session: Any?
    @ObservationIgnored private var task: Task<Void, Never>?

    static let starters = [
        "What do the books I love have in common?",
        "Here's what I look for in a book…",
        "What should I read next, and why?",
        "Which of my unread books fits me best?",
        "How has my reading changed lately?",
    ]

    /// What the profile covers, in a line: "Grounded in 47 books read, 9 to read and 12 in Calliope."
    var groundingLine: String {
        var parts: [String] = []
        let read = profile.collection.filter(\.read).count, toRead = profile.collection.count - read
        if read > 0 { parts.append("\(read) \(read == 1 ? "book" : "books") read") }
        if toRead > 0 { parts.append("\(toRead) to read") }
        if !profile.library.isEmpty { parts.append("\(profile.library.count) in Calliope") }
        if profile.plan != nil { parts.append("your reading plan") }
        guard !parts.isEmpty else { return "Nothing to go on yet: read something, or add your book collection." }
        let list = parts.count == 1 ? parts[0] : parts.dropLast().joined(separator: ", ") + " and " + parts.last!
        return "Grounded in \(list)."
    }

    func load(_ profile: TasteProfile, memoryURL: URL? = nil) {
        self.memoryURL = memoryURL
        if let memoryURL { memory = TasteMemory.load(from: memoryURL) }
        var p = profile
        p.notes = memory.current.map(\.text)
        self.profile = p
        loaded = true
        engine = Self.bestEngine()
        session = nil
    }

    func reset() {
        task?.cancel()
        messages = []
        busy = false
        session = nil
        profile.notes = memory.current.map(\.text)
        engine = Self.bestEngine()
    }

    /// Keeps a note for every conversation from now on (and on the other device). This conversation already
    /// knows it, so the session isn't restarted.
    func remember(_ text: String) {
        guard memory.remember(text) else { return }
        savedThisTurn += 1
        persist()
    }

    func forget(_ id: TasteMemory.Note.ID) {
        memory.forget(id)
        profile.notes = memory.current.map(\.text)
        persist()
        // The model was told it at the start; start over so it isn't relied on any more.
        if !busy { session = nil }
    }

    private func persist() {
        guard let memoryURL else { return }
        let m = memory
        Task.detached(priority: .utility) { m.save(to: memoryURL) }
    }

    func send(_ raw: String) {
        let text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty, !busy else { return }
        messages.append(Message(role: .me, text: text))
        messages.append(Message(role: .calliope, text: ""))
        busy = true
        savedThisTurn = 0
        task = Task {
            await answer(text)
            // When the model didn't keep anything but Jon said something about himself, keep his words.
            if savedThisTurn == 0, !TasteChat.starters.contains(text), TasteMemory.worthKeeping(text) { remember(text) }
        }
    }

    // MARK: talking to the model

    private static func bestEngine() -> Engine {
        if #available(iOS 27.0, macOS 27.0, *), Entitlements.has(Entitlements.privateCloudCompute) {
            let cloud = PrivateCloudComputeLanguageModel()
            if case .available = cloud.availability, !cloud.quotaUsage.isLimitReached { return .cloud }
        }
        if #available(iOS 26.0, macOS 26.0, *) {
            switch SystemLanguageModel.default.availability {
            case .available: return .device
            case .unavailable(.appleIntelligenceNotEnabled): return .unavailable("Turn on Apple Intelligence in Settings to talk about your taste.")
            case .unavailable(.modelNotReady): return .unavailable("Apple's model is still downloading. Try again in a little while.")
            case .unavailable: return .unavailable("This device can't run Apple's model.")
            }
        }
        return .unavailable("Talking about your taste needs iOS 26 or macOS 26 or later.")
    }

    @available(iOS 26.0, macOS 26.0, *)
    private func makeSession(_ engine: Engine) -> LanguageModelSession? {
        let instructions: (TasteProfile.Detail) -> String = { [profile] d in
            TasteProfile.instructions + "\n\nJON'S READING RECORD\n\n" + profile.text(d)
        }
        let tools: [any Tool] = [RememberTool { [weak self] note in await self?.remember(note) }]
        switch engine {
        case .cloud:
            if #available(iOS 27.0, macOS 27.0, *) {
                return LanguageModelSession(model: PrivateCloudComputeLanguageModel(), tools: tools, instructions: instructions(.full))
            }
            return nil
        case .device:
            return LanguageModelSession(tools: tools, instructions: instructions(.compact))
        case .unavailable:
            return nil
        }
    }

    private func answer(_ prompt: String) async {
        defer { busy = false }
        guard #available(iOS 26.0, macOS 26.0, *) else { return fail(engineMessage) }
        if session == nil { session = makeSession(engine) }
        guard let s = session as? LanguageModelSession else { return fail(engineMessage) }
        do {
            try await stream(s, prompt)
        } catch is CancellationError {
        } catch {
            // The cloud can be unreachable or out of quota mid-conversation: carry on with the on-device model,
            // which starts afresh with the shorter profile.
            if engine == .cloud, case .available = SystemLanguageModel.default.availability,
               let local = makeSession(.device) {
                engine = .device
                session = local
                do { try await stream(local, prompt); return } catch {}
            }
            fail(Self.describe(error))
        }
    }

    @available(iOS 26.0, macOS 26.0, *)
    private func stream(_ s: LanguageModelSession, _ prompt: String) async throws {
        for try await snapshot in s.streamResponse(to: prompt) {
            try Task.checkCancellation()
            if let i = messages.indices.last { messages[i].text = snapshot.content }
        }
    }

    private var engineMessage: String {
        if case .unavailable(let why) = engine { return why }
        return "The model couldn't be reached."
    }

    private func fail(_ why: String) {
        guard let i = messages.indices.last, messages[i].role == .calliope else { return }
        messages[i].text = why
        messages[i].failed = true
    }

    private static func describe(_ error: Error) -> String {
        if #available(iOS 26.0, macOS 26.0, *), let e = error as? LanguageModelSession.GenerationError {
            switch e {
            case .exceededContextWindowSize: return "This conversation is longer than the model can hold. Start a new one."
            case .guardrailViolation, .refusal: return "The model wouldn't answer that one. Try putting it another way."
            case .rateLimited: return "Too many questions at once. Try again in a moment."
            default: break
            }
        }
        return "The model couldn't answer: \(error.localizedDescription)"
    }

    // MARK: what the profile is made of

    /// Calliope's library, activity and plan, plus the book collection the platform can reach.
    static func profile(model: AppModel, activity: ActivityStore, collection: [CollectionBook], now: Date = .now,
                        calendar: Calendar = .current) -> TasteProfile {
        var p = TasteProfile()
        p.asOf = now
        p.collection = collection
        p.plan = model.readingPlan
        let summary = activity.summary
        p.library = model.store.books.map { b in
            let a = summary.books[b.id.uuidString]
            let state = model.store.states[b.id]
            let finished = state?.finish?.finished == true ? (state?.finish?.finishedOn ?? a.flatMap { $0.finishedOn }.flatMap { Streaks.date($0, calendar: calendar) }) : nil
            let t = a?.totals
            return .init(title: b.title, author: b.author, finishedOn: finished,
                         progress: state.map { PlaceSync.fraction($0, book: b) } ?? 0,
                         minutes: t?.minutes ?? 0, lastRead: a?.lastRead ?? state?.updatedAt,
                         listenShare: (t?.seconds ?? 0) > 0 ? (t!.listenSeconds / t!.seconds) : nil)
        }
        let since = Streaks.key(calendar.date(byAdding: .day, value: -29, to: now) ?? now, calendar: calendar)
        let recent = summary.days.filter { $0.key >= since }
        p.minutesLast30 = recent.values.reduce(0) { $0 + $1.seconds } / 60
        p.daysLast30 = recent.values.filter { $0.seconds >= 60 }.count
        p.streak = Streaks.current(activity.log, today: now, calendar: calendar)
        let year = "\(calendar.component(.year, from: now))-"
        p.finishedThisYear = summary.books.values.filter { $0.finishedOn?.hasPrefix(year) == true }.count
        if summary.overall.seconds >= 600 { p.listenShare = summary.overall.listenSeconds / summary.overall.seconds }
        return p
    }
}

/// Lets the model keep what Jon says about his taste.
@available(iOS 26.0, macOS 26.0, *)
struct RememberTool: Tool {
    let name = "remember"
    let description = "Save something lasting Jon has told you about his reading taste, so you know it in every later conversation."
    let save: @Sendable (String) async -> Void

    @Generable
    struct Arguments {
        @Guide(description: "One short sentence in Jon's terms, e.g. \"Loves voice-driven memoirs; can't stand slow literary fantasy.\"")
        var note: String
    }

    func call(arguments: Arguments) async throws -> String {
        await save(arguments.note)
        return "Saved."
    }
}

// MARK: - The page

/// Talk about your taste: the conversation at the reading measure, starters when it's empty, the question
/// field at the foot. The platform wraps it in its own page (grid, title, close).
struct TasteChatView: View {
    @Bindable var chat: TasteChat
    /// The width text is set to; nil fills the space.
    var measure: CGFloat?
    var gutter: CGFloat = 20
    @State private var draft = ""
    @FocusState private var focused: Bool

    var body: some View {
        VStack(spacing: 0) {
            ScrollViewReader { proxy in
                ScrollView {
                    VStack(alignment: .leading, spacing: gutter) {
                        header
                        if chat.messages.isEmpty { starters }
                        ForEach(chat.messages) { MessageRow(message: $0, busy: chat.busy && $0.id == chat.messages.last?.id) }
                        Color.clear.frame(height: 1).id("end")
                    }
                    .frame(maxWidth: measure ?? .infinity, alignment: .leading)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, gutter)
                }
                .onChange(of: chat.messages.last?.text) { _, _ in proxy.scrollTo("end", anchor: .bottom) }
                .onChange(of: chat.messages.count) { _, _ in withAnimation(.easeOut(duration: 0.2)) { proxy.scrollTo("end", anchor: .bottom) } }
            }
            composer
                .frame(maxWidth: measure ?? .infinity)
                .frame(maxWidth: .infinity)
                .padding(.vertical, 12)
        }
        .tint(Theme.accent)
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(chat.groundingLine).font(.callout).foregroundStyle(.secondary)
            remembered
            HStack(spacing: 6) {
                Circle().fill(dot).frame(width: 6, height: 6)
                Text(engineLine).font(.caption).foregroundStyle(.secondary)
            }
        }
        .padding(.bottom, 4)
    }

    @State private var showingNotes = false

    /// "Remembers 6 things you've told it", which opens to the notes, each one forgettable.
    @ViewBuilder private var remembered: some View {
        let notes = chat.memory.current
        if notes.isEmpty {
            Text("Tell it what you love, what you can't stand, what you're in the mood for. It remembers.")
                .font(.callout).foregroundStyle(.secondary)
        } else {
            VStack(alignment: .leading, spacing: 8) {
                Button { withAnimation(.easeOut(duration: 0.2)) { showingNotes.toggle() } } label: {
                    HStack(spacing: 4) {
                        Text("Remembers \(notes.count) \(notes.count == 1 ? "thing" : "things") you've told it")
                        Image(systemName: "chevron.right").font(.caption2.weight(.semibold))
                            .rotationEffect(.degrees(showingNotes ? 90 : 0))
                    }
                    .font(.callout)
                }
                .buttonStyle(.plain).foregroundStyle(Theme.accent)
                if showingNotes {
                    VStack(alignment: .leading, spacing: 6) {
                        ForEach(notes) { n in
                            HStack(alignment: .firstTextBaseline, spacing: 8) {
                                Text("•").foregroundStyle(.secondary)
                                Text(n.text).font(.system(.callout, design: .serif)).frame(maxWidth: .infinity, alignment: .leading)
                                Button { chat.forget(n.id) } label: { Image(systemName: "xmark").font(.caption2.weight(.semibold)) }
                                    .buttonStyle(.plain).foregroundStyle(.secondary)
                                    .accessibilityLabel("Forget this")
                            }
                        }
                    }
                    .padding(.leading, 2)
                }
            }
        }
    }

    private var dot: Color {
        switch chat.engine { case .cloud: Theme.accent; case .device: .secondary; case .unavailable: .red.opacity(0.7) }
    }

    private var engineLine: String {
        switch chat.engine {
        case .cloud: "Private Cloud Compute · only what it remembers is kept"
        case .device: "On-device model · only what it remembers is kept"
        case .unavailable(let why): why
        }
    }

    private var starters: some View {
        VStack(alignment: .leading, spacing: 10) {
            ForEach(TasteChat.starters, id: \.self) { s in
                Button {
                    // "Here's what I look for…" is the start of something to say, not a question.
                    if s.hasSuffix("…") { draft = String(s.dropLast()) + " "; focused = true } else { chat.send(s) }
                } label: {
                    Text(s).font(.system(.body, design: .serif)).multilineTextAlignment(.leading)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.vertical, 10).padding(.horizontal, 14)
                        .background(Theme.card, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                }
                .buttonStyle(.plain)
                .disabled(!usable)
            }
        }
    }

    private var usable: Bool {
        if case .unavailable = chat.engine { return false }
        return true
    }

    private var composer: some View {
        HStack(alignment: .bottom, spacing: 10) {
            TextField("Ask about your taste", text: $draft, axis: .vertical)
                .textFieldStyle(.plain)
                .font(.system(.body, design: .serif))
                .lineLimit(1...5)
                .focused($focused)
                .onSubmit(send)
                .padding(.vertical, 10).padding(.horizontal, 14)
                .background(Theme.card, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                .disabled(!usable)
            Button(action: send) {
                Image(systemName: "arrow.up").font(.body.weight(.semibold))
                    .frame(width: 34, height: 34)
                    .background(canSend ? Theme.accent : Color.secondary.opacity(0.25), in: Circle())
                    .foregroundStyle(.white)
            }
            .buttonStyle(.plain)
            .disabled(!canSend)
            .keyboardShortcut(.return, modifiers: .command)
            .accessibilityLabel("Send")
        }
        .onAppear { focused = true }
    }

    private var canSend: Bool { usable && !chat.busy && !draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }

    private func send() {
        guard canSend else { return }
        chat.send(draft)
        draft = ""
    }
}

private struct MessageRow: View {
    let message: TasteChat.Message
    let busy: Bool

    var body: some View {
        switch message.role {
        case .me:
            Text(message.text)
                .font(.system(.body, design: .serif).italic())
                .foregroundStyle(.secondary)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.leading, 14)
                .overlay(alignment: .leading) { Rectangle().fill(Theme.accent.opacity(0.6)).frame(width: 2) }
                .textSelection(.enabled)
        case .calliope:
            if message.text.isEmpty && busy {
                ProgressView().controlSize(.small).frame(maxWidth: .infinity, alignment: .leading)
            } else {
                Text(Self.rendered(message.text))
                    .font(.system(.body, design: .serif))
                    .lineSpacing(4)
                    .foregroundStyle(message.failed ? .secondary : .primary)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .textSelection(.enabled)
            }
        }
    }

    /// Bold and italics from the model's markdown; lists stay as the lines it wrote.
    static func rendered(_ s: String) -> AttributedString {
        (try? AttributedString(markdown: s, options: .init(interpretedSyntax: .inlineOnlyPreservingWhitespace))) ?? AttributedString(s)
    }
}
