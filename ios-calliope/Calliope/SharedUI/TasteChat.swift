import Foundation
import FoundationModels
import Observation
import SwiftUI

/// A conversation with Apple's model about the reader's taste, grounded in their reading record (`TasteProfile`).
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
    /// Text to put in the message box (a question asked elsewhere while the model wasn't ready).
    var prefill: String?

    /// A question asked from outside the chat: sent now if the model can answer, else waiting in the box.
    func ask(_ question: String) {
        if case .unavailable = engine { prefill = question } else { send(question) }
    }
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

    #if DEBUG
    /// For snapshots: a conversation without a model.
    func showForPreview(_ m: [Message], engine: Engine = .cloud) { messages = m; self.engine = engine; loaded = true }
    #endif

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
            // When the model didn't keep anything but the reader said something about themselves, keep their words.
            if savedThisTurn == 0, !TasteChat.starters.contains(text), TasteMemory.worthKeeping(text) { remember(text) }
        }
    }

    // MARK: talking to the model

    static let downloading = "Apple Intelligence is still downloading on this device. Taste can answer once it's finished (Settings › Apple Intelligence & Siri shows the progress)."

    /// Looks again when nothing could answer, e.g. once Apple Intelligence has finished downloading.
    func recheck() {
        guard case .unavailable = engine, !busy else { return }
        engine = Self.bestEngine()
    }

    private static func bestEngine() -> Engine {
        if #available(iOS 27.0, macOS 27.0, *), Entitlements.has(Entitlements.privateCloudCompute) {
            let cloud = PrivateCloudComputeLanguageModel()
            if case .available = cloud.availability, !cloud.quotaUsage.isLimitReached {
                // Private Cloud Compute still checks every request with Apple Intelligence's on-device safety
                // model; until that has downloaded, every request fails (LanguageModelError -1).
                switch SystemLanguageModel.default.availability {
                case .unavailable(.modelNotReady): return .unavailable(downloading)
                case .unavailable(.appleIntelligenceNotEnabled): return .unavailable("Turn on Apple Intelligence in Settings to talk about your taste.")
                default: return .cloud
                }
            }
        }
        if #available(iOS 26.0, macOS 26.0, *) {
            switch SystemLanguageModel.default.availability {
            case .available: return .device
            case .unavailable(.appleIntelligenceNotEnabled): return .unavailable("Turn on Apple Intelligence in Settings to talk about your taste.")
            case .unavailable(.modelNotReady): return .unavailable(downloading)
            case .unavailable: return .unavailable("This device can't run Apple's model.")
            }
        }
        return .unavailable("Talking about your taste needs iOS 26 or macOS 26 or later.")
    }

    @available(iOS 26.0, macOS 26.0, *)
    private func makeSession(_ engine: Engine) -> LanguageModelSession? {
        let instructions: (TasteProfile.Detail) -> String = { [profile] d in
            TasteProfile.instructions + "\n\nTHE READER'S READING RECORD\n\n" + profile.text(d)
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
        if needsLocalModel(error) { return downloading }
        let ns = error as NSError
        if ns.domain.contains("LanguageModelError") || ns.domain.contains("PrivateCloudCompute") {
            return "Apple's model couldn't answer just now. Try again in a moment, or start a new conversation."
        }
        return "Apple's model couldn't answer just now (\(error.localizedDescription)). Try again in a moment."
    }

    /// The failure underneath is the on-device safety model not being there yet.
    private static func needsLocalModel(_ error: Error) -> Bool {
        var stack: [NSError] = [error as NSError]
        var seen = 0
        while let e = stack.popLast(), seen < 20 {
            seen += 1
            let text = e.localizedDescription + " " + ((e.userInfo[NSDebugDescriptionErrorKey] as? String) ?? "")
            if text.contains("required resources are unavailable") || text.contains("does not contain metadata") { return true }
            if let u = e.userInfo[NSUnderlyingErrorKey] as? NSError { stack.append(u) }
            if let many = e.userInfo[NSMultipleUnderlyingErrorsKey] as? [NSError] { stack.append(contentsOf: many) }
        }
        if #available(iOS 26.0, macOS 26.0, *), case .unavailable(.modelNotReady) = SystemLanguageModel.default.availability {
            return true
        }
        return false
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
        let since = ReadingDay.key(calendar.date(byAdding: .day, value: -29, to: now) ?? now, calendar: calendar)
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

/// Lets the model keep what the reader says about their taste.
@available(iOS 26.0, macOS 26.0, *)
struct RememberTool: Tool {
    let name = "remember"
    let description = "Save something lasting the reader has told you about their reading taste, so you know it in every later conversation."
    let save: @Sendable (String) async -> Void

    @Generable
    struct Arguments {
        @Guide(description: "One short sentence in the reader's terms, e.g. \"Loves voice-driven memoirs; can't stand slow literary fantasy.\"")
        var note: String
    }

    func call(arguments: Arguments) async throws -> String {
        await save(arguments.note)
        return "Saved."
    }
}

// MARK: - The page

/// A plain chat: big bubbles, your messages on the right, a few suggestions when it's empty, the field at the
/// foot. Everything else (what it remembers) is one button away. The platform adds its title and close.
struct TasteChatView: View {
    @Bindable var chat: TasteChat
    /// The width the conversation is set to; nil fills the space.
    var measure: CGFloat?
    var gutter: CGFloat = 20
    @State private var draft = ""
    @FocusState private var focused: Bool

    #if os(macOS)
    private let textSize: CGFloat = 17
    #else
    private let textSize: CGFloat = 18
    #endif

    var body: some View {
        VStack(spacing: 0) {
            ScrollViewReader { proxy in
                ScrollView {
                    VStack(alignment: .leading, spacing: 14) {
                        if chat.messages.isEmpty { empty }
                        ForEach(chat.messages) { m in
                            TasteBubble(message: m, busy: chat.busy && m.id == chat.messages.last?.id, size: textSize)
                        }
                        Color.clear.frame(height: 1).id("end")
                    }
                    .frame(maxWidth: measure ?? .infinity)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, gutter)
                }
                .scrollDismissesKeyboard(.interactively)
                .onChange(of: chat.messages.last?.text) { _, _ in proxy.scrollTo("end", anchor: .bottom) }
                .onChange(of: chat.messages.count) { _, _ in withAnimation(.easeOut(duration: 0.2)) { proxy.scrollTo("end", anchor: .bottom) } }
            }
            VStack(spacing: 8) {
                if case .unavailable(let why) = chat.engine {
                    Text(why).font(.footnote).foregroundStyle(.secondary).multilineTextAlignment(.center)
                }
                composer
            }
            .frame(maxWidth: measure ?? .infinity)
            .frame(maxWidth: .infinity)
            .padding(.vertical, 12)
        }
        .tint(Theme.accent)
        .task {
            // While nothing can answer (Apple Intelligence downloading), look again now and then.
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(20))
                chat.recheck()
            }
        }
    }

    private var empty: some View {
        VStack(alignment: .leading, spacing: 18) {
            Text("What are you in the mood to read?")
                .font(.system(size: textSize + 9, weight: .semibold, design: .serif))
                .padding(.top, gutter * 2)
            VStack(alignment: .leading, spacing: 10) {
                ForEach(TasteChat.starters, id: \.self) { s in
                    Button {
                        // "Here's what I look for…" starts something to say, not a question.
                        if s.hasSuffix("…") { draft = String(s.dropLast()) + " "; focused = true } else { chat.send(s) }
                    } label: {
                        Text(s).font(.system(size: textSize - 1)).multilineTextAlignment(.leading)
                            .padding(.vertical, 10).padding(.horizontal, 16)
                            .background(Theme.card, in: Capsule())
                            .overlay(Capsule().strokeBorder(.primary.opacity(0.08)))
                    }
                    .buttonStyle(.plain)
                    .disabled(!usable)
                }
            }
        }
    }

    private var usable: Bool {
        if case .unavailable = chat.engine { return false }
        return true
    }

    private var composer: some View {
        HStack(alignment: .bottom, spacing: 8) {
            TextField("Message", text: $draft, axis: .vertical)
                .textFieldStyle(.plain)
                .font(.system(size: textSize))
                .lineLimit(1...6)
                .focused($focused)
                .onSubmit(send)
                .padding(.vertical, 6)
                .disabled(!usable)
            Button(action: send) {
                Image(systemName: "arrow.up").font(.system(size: 15, weight: .bold))
                    .frame(width: 32, height: 32)
                    .background(canSend ? Theme.accent : Color.secondary.opacity(0.25), in: Circle())
                    .foregroundStyle(.white)
            }
            .buttonStyle(.plain)
            .disabled(!canSend)
            .keyboardShortcut(.return, modifiers: .command)
            .accessibilityLabel("Send")
        }
        .padding(.leading, 18).padding(.trailing, 7).padding(.vertical, 7)
        .background(Theme.card, in: RoundedRectangle(cornerRadius: 24, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 24, style: .continuous).strokeBorder(.primary.opacity(0.1)))
        // The Mac puts you straight in the field; on the phone the keyboard waits for a tap, since the Taste
        // tab is always there and shouldn't throw a keyboard over the page whenever it shows.
        .onAppear {
            #if os(macOS)
            focused = true
            #endif
            takePrefill()
        }
        .onChange(of: chat.prefill) { _, _ in takePrefill() }
    }

    private var canSend: Bool { usable && !chat.busy && !draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }

    private func takePrefill() {
        if let p = chat.prefill { draft = p; chat.prefill = nil; focused = true }
    }

    private func send() {
        guard canSend else { return }
        chat.send(draft)
        draft = ""
    }
}

/// What it remembers, one button away: a list with a way to forget each.
struct TasteMemoryButton: View {
    @Bindable var chat: TasteChat
    @State private var showing = false

    var body: some View {
        Button { showing = true } label: { Label("Memory", systemImage: "brain") }
            .help("What it remembers about your taste")
            .popover(isPresented: $showing) {
                VStack(alignment: .leading, spacing: 12) {
                    Text("What it remembers").font(.headline)
                    let notes = chat.memory.current
                    if notes.isEmpty {
                        Text("Nothing yet. Tell it what you love, or what you can't stand.")
                            .foregroundStyle(.secondary)
                    } else {
                        ScrollView {
                            VStack(alignment: .leading, spacing: 10) {
                                ForEach(notes) { n in
                                    HStack(alignment: .firstTextBaseline, spacing: 10) {
                                        Text(n.text).frame(maxWidth: .infinity, alignment: .leading)
                                        Button { chat.forget(n.id) } label: { Image(systemName: "xmark.circle.fill") }
                                            .buttonStyle(.plain).foregroundStyle(.secondary)
                                            .accessibilityLabel("Forget")
                                    }
                                }
                            }
                        }
                        .frame(maxHeight: 320)
                    }
                }
                .padding(18)
                .frame(width: 340)
                .presentationCompactAdaptation(.sheet)
            }
    }
}

struct TasteBubble: View {
    let message: TasteChat.Message
    let busy: Bool
    let size: CGFloat

    var body: some View {
        switch message.role {
        case .me:
            HStack {
                Spacer(minLength: 60)
                Text(message.text)
                    .font(.system(size: size))
                    .foregroundStyle(.white)
                    .padding(.vertical, 11).padding(.horizontal, 16)
                    .background(Theme.accent, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
                    .textSelection(.enabled)
            }
        case .calliope:
            HStack {
                Group {
                    if message.text.isEmpty && busy {
                        ProgressView().controlSize(.small).padding(.vertical, 4)
                    } else {
                        Text(Self.rendered(message.text))
                            .font(.system(size: size, design: .serif))
                            .lineSpacing(4)
                            .foregroundStyle(message.failed ? .secondary : .primary)
                            .textSelection(.enabled)
                    }
                }
                .padding(.vertical, 12).padding(.horizontal, 16)
                .background(Theme.card, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
                Spacer(minLength: 40)
            }
        }
    }

    /// Bold and italics from the model's markdown; lists stay as the lines it wrote.
    static func rendered(_ s: String) -> AttributedString {
        (try? AttributedString(markdown: s, options: .init(interpretedSyntax: .inlineOnlyPreservingWhitespace))) ?? AttributedString(s)
    }
}
