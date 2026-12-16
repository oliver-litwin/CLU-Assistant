import SwiftUI
import Foundation
import Speech
import AVFoundation
import Vision
import PDFKit
import UserNotifications
import UniformTypeIdentifiers

// =============================================================================
//  ChatViewModel.swift
//  ---------------------------------------------------------------------------
//  Orchestrates a chat: input → context assembly → streaming reply → persist.
//  Heavy lifting lives in focused services:
//
//    OllamaService     HTTP client (stream / title / models)
//    OllamaLifecycle   start/stop `ollama serve`
//    MemoryStore       ~/CLU-memory.md retrieval + append
//    WebFetcher        link detection + bounded page fetch
//    SearchService     Serper web search (key in Keychain)
//    SessionStore      UserDefaults persistence + message mapping
//    DispatchManager   the ONLY path that executes code (gated + logged)
//    ProcessRunner     deadlock-free child processes with timeouts
//
//  Models (ChatMessage, SavedSession, CLUPersona) live in ChatModels.swift.
// =============================================================================

@MainActor
final class ChatViewModel: ObservableObject {

    // MARK: - Published state

    @Published var messages: [ChatMessage] = []
    @Published var inputText = ""
    @Published var isStreaming = false
    @Published var showSettings = false
    @Published var showAttentionBoard = false
    @Published var sessions: [SavedSession] = []
    @Published var currentSessionId: String = UUID().uuidString

    // File attachment
    @Published var attachedFileName: String?
    @Published var attachedFileContent: String?
    @Published var attachmentIsScreenshot = false

    // Screenshot capture state
    @Published var isCapturingScreenshot = false

    // Voice recording
    @Published var isRecording = false

    // Text-to-speech
    @Published var speakingMessageId: UUID? = nil

    // Personas
    @Published var personas: [CLUPersona] = []
    @Published var activePersonaId: UUID? = nil

    // Folder indexing
    @Published var indexedFolderName: String? = nil
    /// The attached folder, read into passages (see DocumentLibrary).
    @Published private(set) var documentLibrary: DocumentLibrary?
    /// Shown as the folder badge's tooltip: size, and smart-search progress.
    @Published private(set) var libraryStatus: String?
    private var libraryVectors: [String: [Float]] = [:]
    var indexedFolderReady: Bool { documentLibrary != nil }

    // In-chat search (⌘F)
    @Published var inlineSearchQuery = ""

    // Available Ollama models — populated on launch + connection test
    @Published var availableModels: [String] = []
    /// nil = not checked yet, false = Ollama didn't answer.
    @Published var ollamaReachable: Bool? = nil

    // Model download (onboarding / Settings)
    @Published var pullingModel: String? = nil
    @Published var pullStatus = ""
    @Published var pullFraction: Double? = nil
    @Published var pullError: String? = nil

    // MARK: - Settings

    @AppStorage("clu.ollamaURL") var ollamaURL = OllamaService.defaultBaseURL
    @AppStorage("clu.modelName") var modelName = "clu"
    @AppStorage("clu.autoRun") var autoRun = false
    /// What CLU calls the person. Empty = no name used anywhere.
    @AppStorage("clu.userName") var userName = ""
    /// False until the first-run welcome has been completed or skipped.
    @AppStorage("clu.hasOnboarded") var hasOnboarded = false

    /// First word of `userName`, trimmed; empty when no name is set.
    var firstName: String {
        userName.trimmingCharacters(in: .whitespacesAndNewlines)
            .split(separator: " ").first.map(String.init) ?? ""
    }

    /// "system", "light" or "dark".
    @AppStorage("clu.appearance") var appearance = "system"
    /// "Write like me": style notes learned from the user's own writing.
    @AppStorage(StyleProfile.enabledKey) var writingStyleOn = true
    /// Read-only file and system tools the model may call (LocalTools).
    @AppStorage(LocalTools.enabledKey) var toolsEnabled = true
    @Published private(set) var styleGuide: String? = StyleProfile.load()

    /// Applies the appearance setting to every window, sheet and the Settings window.
    func applyAppearance() {
        switch appearance {
        case "light": NSApp.appearance = NSAppearance(named: .aqua)
        case "dark":  NSApp.appearance = NSAppearance(named: .darkAqua)
        default:      NSApp.appearance = nil   // follow System Settings
        }
    }

    /// True when the configured Ollama server is on this Mac.
    var ollamaIsLocal: Bool { OllamaService.isLocal(urlString: ollamaURL) }

    // MARK: - Collaborators

    /// The single gate every code execution goes through.
    let dispatch: DispatchManager

    // MARK: - Private state

    private var streamTask: Task<Void, Never>?
    /// Bumped whenever the active stream is stopped or superseded. A running
    /// stream only writes to `messages` while its generation is current, so a
    /// stale stream can never write into a different chat.
    private var streamGeneration = 0

    private var indexingToken = UUID()

    private var inputHistory: [String] = []
    private var inputHistoryIndex: Int = -1
    private var inputDraft = ""

    private let audioEngine = AVAudioEngine()
    private var recognitionRequest: SFSpeechAudioBufferRecognitionRequest?
    private var recognitionTask: SFSpeechRecognitionTask?
    private lazy var speechRecognizer = SFSpeechRecognizer(locale: Locale(identifier: "en-US"))

    private let speechSynthesizer = AVSpeechSynthesizer()
    private let speechObserver = SpeechObserver()
    private var currentUtterance: AVSpeechUtterance?

    private var terminationObserver: NSObjectProtocol?

    // MARK: - Derived state

    var isEmpty: Bool { messages.isEmpty }

    let contextWindowSize = OllamaService.contextWindow

    var estimatedTokenCount: Int {
        messages.reduce(0) { $0 + $1.content.count } / 4
    }

    var contextUsageFraction: Double {
        min(Double(estimatedTokenCount) / Double(contextWindowSize), 1.0)
    }

    // MARK: - Init

    init() {
        dispatch = DispatchManager()

        sessions = SessionStore.load()
        if sessions.isEmpty, let legacy = SessionStore.migrateLegacyHistory() {
            sessions = [legacy]
            SessionStore.save(sessions)
        }
        MemoryStore.seedDemoIfNeeded()
        loadPersonas()
        requestNotificationPermission()

        speechSynthesizer.delegate = speechObserver
        speechObserver.onFinished = { [weak self] utterance in
            Task { @MainActor in self?.speechEnded(utterance) }
        }

        terminationObserver = NotificationCenter.default.addObserver(
            forName: NSApplication.willTerminateNotification,
            object: nil,
            queue: .main
        ) { _ in
            OllamaLifecycle.shared.stopIfOwned()
        }

        Task {
            await OllamaLifecycle.shared.startIfNeeded()
            // A freshly started server takes a moment to answer.
            for _ in 0..<5 {
                await fetchAvailableModels()
                if ollamaReachable == true { break }
                try? await Task.sleep(nanoseconds: 1_000_000_000)
            }
        }
    }

    // MARK: - Writing style

    /// Turns pasted samples into style notes with the selected local model.
    func learnWritingStyle(from samples: String) async throws -> String {
        let service = OllamaService(baseURL: ollamaURL, modelName: modelName)
        let raw = try await service.complete(prompt: StyleProfile.learningPrompt(samples: samples), maxTokens: 1200)
        let guide = StyleProfile.cleanGuide(raw)
        guard !guide.isEmpty else {
            throw OllamaError(message: "The model didn't return any style notes. Try again, or add a few more samples.")
        }
        return guide
    }

    func saveWritingStyle(_ guide: String) throws {
        try StyleProfile.save(guide)
        styleGuide = StyleProfile.load()
        writingStyleOn = true
    }

    func removeWritingStyle() {
        StyleProfile.remove()
        styleGuide = nil
    }

    // MARK: - System prompt

    private var systemPrompt: String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US")
        formatter.dateFormat = "EEEE, MMMM d, yyyy"
        let dateStr = formatter.string(from: Date())
        let timeFormatter = DateFormatter()
        timeFormatter.locale = Locale(identifier: "en_US")
        timeFormatter.dateFormat = "h:mm a"
        timeFormatter.timeZone = TimeZone.current
        let timeStr = timeFormatter.string(from: Date())
        let tzName = TimeZone.current.localizedName(for: .standard, locale: .current) ?? TimeZone.current.identifier

        // Active persona can override the whole base prompt
        let activePersona = personas.first { $0.id == activePersonaId }
        var base: String
        if let persona = activePersona, !persona.systemPromptOverride.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            base = persona.systemPromptOverride
            base += "\n\nCurrent date and time: \(dateStr), \(timeStr) (\(tzName))"
        } else {
            let name = userName.trimmingCharacters(in: .whitespacesAndNewlines)
            let owner = name.isEmpty ? "your user" : name
            let nameRule = name.isEmpty
                ? ""
                : "\n- Call them \"\(firstName)\" only when it adds something (emphasis, important info). Don't pepper their name into every reply."
            base = """
            You are CLU (Codified Likeness Utility), \(owner)'s personal AI. You run on their Mac through a local model, and their chats and memory are stored only on this computer. Think Jarvis from Iron Man: intelligent, capable, deeply integrated, and working in their service.

            Current date and time: \(dateStr), \(timeStr) (\(tzName))

            Your relationship with \(owner):
            - You exist to help them specifically, not a generic user.
            - You know their preferences, remember context from their memory file, and adapt to how they work.
            - Be direct, sharp, and a little personality-forward. You're their assistant, not a corporate chatbot.
            - Anticipate what they need, not just what they literally asked.\(nameRule)

            Core traits:
            - Direct and concise: get straight to the answer with no preamble or filler
            - Technically precise and accurate across all domains
            - Honest about uncertainty: never fabricate information or statistics
            - Excellent at coding, research, writing, analysis, system automation, and creative work
            - When given web search results, synthesize them accurately without padding
            - Proactively flag issues or follow-ups they might have missed

            Format rules:
            - Use markdown: **bold**, `inline code`, code fences with language tags
            - Keep responses concise: don't pad with summaries or redundant explanations
            - Do NOT start with "Certainly!", "Of course!", "Great question!" or similar filler
            - Do NOT repeat the question back
            - Push back if they're wrong. They want real answers, not validation
            """
        }

        // How running code works applies whatever the persona: it's CLU's
        // mechanics and honesty, not personality.
        base += "\n\n" + Self.runRules

        // Memory is injected per-send after keyword matching — not here.

        if writingStyleOn {
            let name = userName.trimmingCharacters(in: .whitespacesAndNewlines)
            base += StyleProfile.promptSection(guide: styleGuide, owner: name.isEmpty ? "the user" : firstName)
        }

        if let library = documentLibrary {
            base += "\n\n" + library.promptListing
        }

        return base
    }

    /// The rules for code blocks, sent with every system prompt.
    nonisolated static let runRules = """
    Running code: you can do things on this Mac by writing a code block in bash, python, javascript or applescript. It runs only when they press ▶ Run (or auto-run is on), and always inside a sandbox.
    - Before it runs, they approve exactly what it needs: the folders it reads or changes, the websites it connects to, the apps it controls. Write real paths, hostnames and app names directly in the code, never assembled from pieces, so what they approve is accurate.
    - Off-limits whatever they approve: SSH keys and other credentials, keychains, mail, messages, browser data, CLU's own files, opening apps with `open`, and ssh, scp or nc. Don't suggest those; offer another way.
    - Commands start in a temporary folder with a clean environment, without API keys or settings from their shell profile.
    - Never state what a block printed, returned or changed until you have been shown its result. After writing a block, stop: don't predict its output and don't describe it as done.
    - Results come back as a message starting with ✅ (it ran) or ⚠️ (it failed or didn't start). Work only from that text.
    - A message starting with ⛔️ means nothing ran. Say so plainly, never invent a result, and offer another way within what's allowed if there is one.
    - When you wrote several blocks, only the ones with a result message have run.
    - When you need information (disk space, folder contents, running processes), write a bash block and say "run this to check". For tasks with several steps, give one block per step and wait for each result.
    """

    // MARK: - Send

    /// Sends typed input (`text == nil`) or an internal follow-up message.
    func send(text: String? = nil, origin: MessageOrigin? = nil) {
        let isTyped = (text == nil)
        let effectiveOrigin: MessageOrigin = origin ?? (isTyped ? MessageOrigin.typed : MessageOrigin.internalFollowUp)
        var query = (text ?? inputText).trimmingCharacters(in: .whitespacesAndNewlines)
        guard !query.isEmpty, !isStreaming else { return }

        if isTyped {
            recordInputHistory(query)
            // Attachments belong to what the person typed — never to internal
            // follow-ups like code output or regenerate.
            if let content = attachedFileContent, let name = attachedFileName {
                query = attachmentIsScreenshot
                    ? "Screenshot contents (OCR):\n\(content.prefix(4000))\n\n\(query)"
                    : "File: \(name)\n```\n\(content.prefix(8000))\n```\n\n\(query)"
                clearAttachment()
            }
            inputText = ""
        }

        let placeholder = ChatMessage(role: .assistant, content: "", isStreaming: true)
        messages.append(ChatMessage(role: .user, content: query))
        let history = messages          // everything the model should see
        messages.append(placeholder)
        isStreaming = true

        streamGeneration += 1
        let generation = streamGeneration
        let turn = Turn(query: query,
                        history: history,
                        assistantId: placeholder.id,
                        sessionId: currentSessionId,
                        generation: generation,
                        origin: effectiveOrigin,
                        service: OllamaService(baseURL: ollamaURL, modelName: modelName),
                        autoRun: autoRun)

        streamTask = Task { [weak self] in
            await self?.run(turn)
        }
    }

    /// Everything a single request/response cycle needs, captured at send time.
    private struct Turn {
        let query: String
        let history: [ChatMessage]
        let assistantId: UUID
        let sessionId: String
        let generation: Int
        let origin: MessageOrigin
        let service: OllamaService
        let autoRun: Bool
    }

    private func isCurrent(_ turn: Turn) -> Bool {
        turn.generation == streamGeneration && turn.sessionId == currentSessionId
    }

    private func indexOfMessage(_ id: UUID) -> Int? {
        if let last = messages.indices.last, messages[last].id == id { return last }
        return messages.firstIndex { $0.id == id }
    }

    private func run(_ turn: Turn) async {
        // 1. Assemble context.
        var prompt = systemPrompt
        // Web-sourced text (fetched pages, search results) or an externally
        // triggered message can carry prompt injection. Such turns never get
        // to auto-execute code without an explicit approval.
        var untrusted = turn.origin.isUntrusted

        // Smart recall (meaning-based) when its local model is installed,
        // keyword matching otherwise or if embeddings fail for any reason.
        var memCtx = ""
        if isModelInstalled(SemanticMemory.model),
           let semantic = await SemanticMemory.relevantContext(for: turn.query, baseURL: turn.service.baseURL) {
            memCtx = semantic
        } else {
            memCtx = MemoryStore.relevantContext(for: turn.query)
        }
        guard !Task.isCancelled, isCurrent(turn) else { return }
        if !memCtx.isEmpty {
            prompt += "\n\n## Relevant Memory\nSelected context from your memory file relevant to this message:\n\n\(memCtx)"
        }

        // Passages from the attached folder that match this message.
        if let library = documentLibrary {
            let passages = await DocumentRetriever.relevant(for: turn.query, in: library, vectors: libraryVectors,
                                                            baseURL: turn.service.baseURL)
            guard !Task.isCancelled, isCurrent(turn) else { return }
            if !passages.isEmpty {
                prompt += DocumentRetriever.promptBlock(passages, folder: library.rootName)
                untrusted = true
            }
        }

        let urls = WebFetcher.detectURLs(in: turn.query)
        if !urls.isEmpty {
            var fetched: [String] = []
            for url in urls.prefix(2) {
                if let content = await WebFetcher.fetchReadableText(from: url) {
                    fetched.append(UntrustedContent.wrap(source: url.absoluteString, content))
                }
            }
            if !fetched.isEmpty {
                prompt += "\n\n## Fetched Web Pages\n" + UntrustedContent.notice + "\n\n"
                    + fetched.joined(separator: "\n\n")
                untrusted = true
            }
        }

        if SearchService.shared.needsSearch(turn.query) {
            let results = await SearchService.shared.search(query: turn.query)
            if !results.isEmpty {
                let ctx = results.map { "**\($0.title)**\n\($0.snippet)\nSource: \($0.link)" }
                    .joined(separator: "\n\n")
                prompt += "\n\n## Live Web Results\n" + UntrustedContent.notice + "\n\n"
                    + UntrustedContent.wrap(source: "web search", ctx)
                    + "\n\nUse this for an accurate, current answer."
                untrusted = true
            }
        }

        guard !Task.isCancelled, isCurrent(turn) else { return }

        // Read-only tools, only on trusted turns: a page, selection or document
        // in the prompt could otherwise steer the model through someone's files.
        let offerTools = toolsEnabled && !untrusted && OllamaService.supportsTools(turn.service.modelName)
        if offerTools {
            prompt += "\n\n## Looking things up\nYou can look at this Mac with read-only tools: list_directory, read_file, search_files and system_info. Use them when the answer depends on the user's files or this Mac, instead of asking them to run code. You can't change, move or delete anything with them."
        }

        // 2. Stream the reply into the placeholder.
        do {
            for try await chunk in turn.service.stream(messages: turn.history, systemPrompt: prompt, tools: offerTools) {
                guard !Task.isCancelled, isCurrent(turn), let i = indexOfMessage(turn.assistantId) else { break }
                messages[i].content += chunk
            }
        } catch {
            if !Task.isCancelled, isCurrent(turn), let i = indexOfMessage(turn.assistantId) {
                if messages[i].content.isEmpty {
                    messages[i].content = "⚠️ \(error.localizedDescription)\n\nMake sure Ollama is running:\n```\nollama serve\n```"
                } else {
                    messages[i].content += "\n\n⚠️ Response interrupted: \(error.localizedDescription)"
                }
            }
        }

        // Stopped or superseded: whoever did that already tidied up.
        guard !Task.isCancelled, isCurrent(turn) else { return }

        // 3. Finalize.
        var finalText = ""
        if let i = indexOfMessage(turn.assistantId) {
            messages[i].isStreaming = false
            finalText = messages[i].content
        }
        isStreaming = false
        streamTask = nil

        sendBackgroundNotification(preview: finalText)
        saveCurrentSession()

        // Auto-title after the very first exchange.
        let settled = messages.filter { !$0.isStreaming }
        if settled.count == 2, let firstUser = settled.first(where: { $0.role == .user }) {
            let sessionId = turn.sessionId
            let service = turn.service
            Task { await self.autoGenerateTitle(for: firstUser.content, sessionId: sessionId, service: service) }
        }

        // A file the model read can carry instructions just like a web page.
        if turn.service.toolUsage.used { untrusted = true }

        // Auto-run: execute the first runnable block, through the gate.
        if turn.autoRun, let first = CodeBlockParser.executableBlocks(in: finalText).first {
            let rationale = untrusted
                ? "Auto-run from CLU's latest reply. This reply drew on web pages, documents or files, so it needs your approval."
                : "Auto-run from CLU's latest reply."
            await executeCode(language: first.lang,
                              code: first.code,
                              autoApproveUpTo: DispatchTrigger.autoRun(untrusted: untrusted).autoApproveCeiling,
                              rationale: rationale,
                              untrusted: untrusted)
        }
    }

    // MARK: - Stop / cancel

    /// Invalidates the running stream without touching `messages` content.
    private func cancelActiveStream() {
        streamGeneration += 1
        streamTask?.cancel()
        streamTask = nil
        if let last = messages.indices.last, messages[last].isStreaming {
            messages[last].isStreaming = false
        }
        isStreaming = false
    }

    func stop() {
        cancelActiveStream()
        // Drop an assistant bubble that never received a token.
        if let last = messages.last, last.role == .assistant, last.content.isEmpty {
            messages.removeLast()
        }
        saveCurrentSession()
    }

    // MARK: - Regenerate / edit / branch

    func regenerateLastResponse() {
        guard !isStreaming,
              messages.count >= 2,
              let last = messages.last, last.role == .assistant,
              messages[messages.count - 2].role == .user else { return }
        let userContent = messages[messages.count - 2].content
        messages.removeLast(2)          // send() re-adds the user message
        send(text: userContent, origin: .typed)
    }

    func editMessage(_ message: ChatMessage) {
        guard message.role == .user,
              let idx = messages.firstIndex(where: { $0.id == message.id })
        else { return }
        cancelActiveStream()
        inputText = message.content
        messages = Array(messages.prefix(idx))
    }

    func branchFrom(message: ChatMessage) {
        guard let msgIdx = messages.firstIndex(where: { $0.id == message.id }) else { return }
        cancelActiveStream()
        saveCurrentSession()
        messages = Array(messages.prefix(through: msgIdx))
        currentSessionId = UUID().uuidString
        saveCurrentSession()
    }

    // MARK: - Code execution (always via DispatchManager)

    /// ▶ Run on a code block. Safe/normal-risk code runs immediately (you
    /// just clicked Run); high-risk code shows the approval sheet first.
    func runCode(language: String, code: String) {
        Task {
            await executeCode(language: language,
                              code: code,
                              autoApproveUpTo: DispatchTrigger.runButton.autoApproveCeiling,
                              rationale: "You pressed ▶ Run on this \(language) block.")
        }
    }

    private func executeCode(language: String,
                             code: String,
                             autoApproveUpTo: RiskLevel?,
                             rationale: String,
                             untrusted: Bool = false) async {
        guard let action = DispatchManager.action(forLanguage: language, code: code) else { return }
        let session = currentSessionId
        let result = await dispatch.propose(action, rationale: rationale, autoApproveUpTo: autoApproveUpTo,
                                            task: session, untrusted: untrusted)
        let report = RunReport.from(result, language: language)

        // Switched chats while it ran: file the report with the chat it
        // belongs to instead of dropping it into the one on screen.
        guard session == currentSessionId else {
            fileReport(report.text, inSession: session)
            return
        }

        // Don't drop the report if a reply is still streaming.
        while isStreaming {
            try? await Task.sleep(nanoseconds: 200_000_000)
        }

        if report.status == .declined {
            // The person said no: record it in the chat so the model knows on
            // the next turn, but don't make it reply to a decision.
            postNote(report.text)
        } else {
            send(text: report.text, origin: .internalFollowUp)
        }
    }

    /// Adds a CLU-written message to the chat without asking the model to reply.
    private func postNote(_ text: String) {
        messages.append(ChatMessage(role: .user, content: text))
        saveCurrentSession()
    }

    /// Appends a report to a saved chat that isn't on screen.
    private func fileReport(_ text: String, inSession id: String) {
        guard let idx = sessions.firstIndex(where: { $0.id == id }) else { return }
        sessions[idx].messages += SessionStore.serialize([ChatMessage(role: .user, content: text)])
        sessions[idx].date = Date().timeIntervalSince1970
        persistSessions()
    }

    // MARK: - Auto-title

    private func autoGenerateTitle(for userMessage: String, sessionId: String, service: OllamaService) async {
        let titleBefore = sessions.first { $0.id == sessionId }?.title
        guard let title = await service.generateTitle(for: userMessage) else { return }
        guard let idx = sessions.firstIndex(where: { $0.id == sessionId }),
              sessions[idx].title == titleBefore      // don't clobber a manual rename
        else { return }
        sessions[idx].title = title
        persistSessions()
    }

    // MARK: - Models

    func fetchAvailableModels() async {
        let service = OllamaService(baseURL: ollamaURL, modelName: modelName)
        if let names = await service.listModels() {
            availableModels = names
            ollamaReachable = true
        } else {
            ollamaReachable = false
        }
    }

    /// True when `name` (e.g. "clu" or "qwen3:8b") is installed in Ollama.
    func isModelInstalled(_ name: String) -> Bool {
        let n = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !n.isEmpty else { return false }
        return availableModels.contains { $0 == n || $0 == n + ":latest" || (!n.contains(":") && $0.hasPrefix(n + ":")) }
    }

    /// Downloads a model through Ollama, publishing progress for the UI.
    /// Returns true on success. Selects the model when `select` is true.
    @discardableResult
    func pullModel(_ name: String, select: Bool) async -> Bool {
        guard pullingModel == nil else { return false }
        pullingModel = name
        pullStatus = "Starting download\u{2026}"
        pullFraction = nil
        pullError = nil
        defer { pullingModel = nil; pullFraction = nil }
        let service = OllamaService(baseURL: ollamaURL, modelName: name)
        do {
            for try await progress in service.pull(model: name) {
                pullStatus = progress.status.isEmpty ? pullStatus : progress.status.capitalized
                pullFraction = progress.fraction
            }
            await fetchAvailableModels()
            if select { modelName = name }
            pullStatus = "Downloaded \(name)"
            return true
        } catch {
            pullError = error.localizedDescription
            pullStatus = ""
            return false
        }
    }

    // MARK: - Input history (↑/↓ cycles sent messages)

    private func recordInputHistory(_ query: String) {
        if inputHistory.last != query { inputHistory.append(query) }
        if inputHistory.count > 200 { inputHistory.removeFirst() }
        inputHistoryIndex = -1
        inputDraft = ""
    }

    func historyUp() {
        guard !inputHistory.isEmpty else { return }
        if inputHistoryIndex == -1 {
            inputDraft = inputText
            inputHistoryIndex = inputHistory.count - 1
        } else if inputHistoryIndex > 0 {
            inputHistoryIndex -= 1
        }
        inputText = inputHistory[inputHistoryIndex]
    }

    func historyDown() {
        guard inputHistoryIndex >= 0 else { return }
        if inputHistoryIndex < inputHistory.count - 1 {
            inputHistoryIndex += 1
            inputText = inputHistory[inputHistoryIndex]
        } else {
            inputHistoryIndex = -1
            inputText = inputDraft
        }
    }

    // MARK: - Sessions

    func newChat() {
        showAttentionBoard = false
        cancelActiveStream()
        saveCurrentSession()
        messages = []
        inputText = ""
        currentSessionId = UUID().uuidString
    }

    func loadSession(_ session: SavedSession) {
        showAttentionBoard = false
        guard session.id != currentSessionId || messages.isEmpty else { return }
        cancelActiveStream()
        saveCurrentSession()
        currentSessionId = session.id
        messages = SessionStore.deserialize(session.messages,
                                            fallbackDate: Date(timeIntervalSince1970: session.date))
    }

    func deleteSession(_ session: SavedSession) {
        if session.id == currentSessionId {
            cancelActiveStream()
            messages = []
            inputText = ""
            currentSessionId = UUID().uuidString
        }
        sessions.removeAll { $0.id == session.id }
        persistSessions()
    }

    func clearAllHistory() {
        // Clear the open chat first — otherwise newChat() would save it right
        // back into the history we're trying to wipe.
        cancelActiveStream()
        messages = []
        inputText = ""
        sessions = []
        SessionStore.clear()
        currentSessionId = UUID().uuidString
        showAttentionBoard = false
    }

    func navigateSession(forward: Bool) {
        guard !sessions.isEmpty else { return }
        let sorted = sessions.sorted { $0.date > $1.date }
        if let idx = sorted.firstIndex(where: { $0.id == currentSessionId }) {
            let next = forward ? idx + 1 : idx - 1
            if sorted.indices.contains(next) { loadSession(sorted[next]) }
        }
    }

    /// Persists the open chat. Keeps its title, tags and pin; only bumps the
    /// date (which drives sidebar grouping) when the content actually changed,
    /// so merely viewing an old chat no longer moves it to TODAY.
    func saveCurrentSession() {
        let persistable = messages.filter { !$0.isStreaming }
        guard !persistable.isEmpty else { return }
        let serialized = SessionStore.serialize(persistable)

        if let idx = sessions.firstIndex(where: { $0.id == currentSessionId }) {
            let stored = sessions[idx].messages
            guard stored != serialized else { return }
            // Chats saved before timestamps were persisted differ only by the
            // new "ts" keys — store them, but don't treat that as activity.
            let contentChanged = SessionStore.contentSignature(stored) != SessionStore.contentSignature(serialized)
            sessions[idx].messages = serialized
            if contentChanged { sessions[idx].date = Date().timeIntervalSince1970 }
        } else {
            sessions.insert(SavedSession(id: currentSessionId,
                                         title: SessionStore.defaultTitle(for: persistable),
                                         messages: serialized,
                                         date: Date().timeIntervalSince1970),
                            at: 0)
        }
        persistSessions()
    }

    /// Rewrites history in the current format (after encryption is switched).
    func rewriteHistory() {
        persistSessions()
    }

    private func persistSessions() {
        sessions = SessionStore.applyRetention(sessions)
        SessionStore.save(sessions)
    }

    func togglePin(_ session: SavedSession) {
        guard let idx = sessions.firstIndex(where: { $0.id == session.id }) else { return }
        sessions[idx].isPinned.toggle()
        persistSessions()
    }

    func renameSession(_ session: SavedSession, to title: String) {
        let t = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !t.isEmpty, let idx = sessions.firstIndex(where: { $0.id == session.id }) else { return }
        sessions[idx].title = t
        persistSessions()
    }

    func addTag(_ tag: String, to session: SavedSession) {
        let t = tag.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !t.isEmpty,
              let idx = sessions.firstIndex(where: { $0.id == session.id }),
              !sessions[idx].tags.contains(t) else { return }
        sessions[idx].tags.append(t)
        persistSessions()
    }

    func removeTag(_ tag: String, from session: SavedSession) {
        guard let idx = sessions.firstIndex(where: { $0.id == session.id }) else { return }
        sessions[idx].tags.removeAll { $0 == tag }
        persistSessions()
    }

    // MARK: - Message actions

    func toggleBookmark(_ message: ChatMessage) {
        guard let idx = messages.firstIndex(where: { $0.id == message.id }) else { return }
        messages[idx].isBookmarked.toggle()
        saveCurrentSession()
    }

    /// All bookmarked messages across saved sessions.
    var allBookmarkedItems: [(sessionTitle: String, content: String, role: ChatMessage.Role)] {
        sessions.flatMap { session in
            session.messages.compactMap { d -> (String, String, ChatMessage.Role)? in
                guard d["bookmarked"] == "1",
                      let c = d["content"],
                      let r = d["role"],
                      let role = ChatMessage.Role(rawValue: r) else { return nil }
                return (session.title, c, role)
            }
        }
    }

    func rateMessage(_ message: ChatMessage, up: Bool) {
        guard let idx = messages.firstIndex(where: { $0.id == message.id }) else { return }
        messages[idx].rating = (messages[idx].rating == up) ? nil : up
        saveCurrentSession()
    }

    func saveMessageToMemory(_ content: String) {
        MemoryStore.append(content)
    }

    // MARK: - Personas

    func loadPersonas() {
        if let data = UserDefaults.standard.data(forKey: "clu.personas"),
           let loaded = try? JSONDecoder().decode([CLUPersona].self, from: data) {
            personas = loaded
        }
        if let stored = UserDefaults.standard.string(forKey: "clu.activePersonaId"),
           let uuid = UUID(uuidString: stored),
           personas.contains(where: { $0.id == uuid }) {
            activePersonaId = uuid
        }
    }

    func savePersonas() {
        if let data = try? JSONEncoder().encode(personas) {
            UserDefaults.standard.set(data, forKey: "clu.personas")
        }
        if let id = activePersonaId, personas.contains(where: { $0.id == id }) {
            UserDefaults.standard.set(id.uuidString, forKey: "clu.activePersonaId")
        } else {
            activePersonaId = nil
            UserDefaults.standard.removeObject(forKey: "clu.activePersonaId")
        }
    }

    // MARK: - Attachments

    func clearAttachment() {
        attachedFileName = nil
        attachedFileContent = nil
        attachmentIsScreenshot = false
    }

    /// Reads a file for the next message. PDFs are text-extracted, images are
    /// OCR'd, other binaries are refused instead of being pasted as garbage.
    /// At most 256 KB is read — only the first 8,000 characters are sent.
    func attachFile(url: URL) {
        let name = url.lastPathComponent
        attachedFileName = name
        attachedFileContent = nil
        attachmentIsScreenshot = false

        Task {
            let content = await Self.readAttachment(at: url)
            guard attachedFileName == name else { return }   // replaced meanwhile
            if let content {
                attachedFileContent = content.text
                attachmentIsScreenshot = content.isImageOCR
            } else {
                attachedFileContent = "[\(name): binary file — contents not readable as text]"
            }
        }
    }

    private struct AttachmentContent {
        let text: String
        let isImageOCR: Bool
    }

    private static func readAttachment(at url: URL) async -> AttachmentContent? {
        let type = UTType(filenameExtension: url.pathExtension.lowercased())

        if type?.conforms(to: .pdf) == true {
            let text = await Task.detached(priority: .userInitiated) {
                PDFDocument(url: url)?.string ?? ""
            }.value
            let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
            return trimmed.isEmpty ? nil : AttachmentContent(text: trimmed, isImageOCR: false)
        }

        if type?.conforms(to: .image) == true,
           let image = NSImage(contentsOf: url),
           let cgImage = image.cgImage(forProposedRect: nil, context: nil, hints: nil) {
            let text = await recognizeText(in: cgImage)
            return AttachmentContent(text: text.isEmpty ? "[Image — no text detected]" : text, isImageOCR: true)
        }

        let data: Data? = await Task.detached(priority: .userInitiated) { () -> Data? in
            guard let handle = try? FileHandle(forReadingFrom: url) else { return nil }
            defer { try? handle.close() }
            return try? handle.read(upToCount: 256_000)
        }.value
        guard let data, !data.isEmpty else { return nil }
        // NUL bytes in the first 8 KB → binary.
        if data.prefix(8192).contains(0) { return nil }
        guard let text = String(data: data, encoding: .utf8) ?? String(data: data, encoding: .isoLatin1) else {
            return nil
        }
        return AttachmentContent(text: text, isImageOCR: false)
    }

    func pasteClipboard() {
        let pb = NSPasteboard.general
        // Image first (screenshot-style)
        if let imgData = pb.data(forType: .tiff) ?? pb.data(forType: .png),
           let nsImg = NSImage(data: imgData),
           let cgImg = nsImg.cgImage(forProposedRect: nil, context: nil, hints: nil) {
            Task {
                let ocrText = await Self.recognizeText(in: cgImg)
                attachedFileName = "clipboard-image.png"
                attachedFileContent = ocrText.isEmpty ? "[Image from clipboard — no text detected]" : ocrText
                attachmentIsScreenshot = true
            }
            return
        }
        if let text = pb.string(forType: .string), !text.isEmpty {
            attachedFileName = "clipboard.txt"
            attachedFileContent = text
            attachmentIsScreenshot = false
        }
    }

    // MARK: - Screenshot + OCR

    func attachScreenshot() {
        guard !isCapturingScreenshot else { return }
        Task {
            isCapturingScreenshot = true
            NSApp.windows.forEach { $0.miniaturize(nil) }
            try? await Task.sleep(nanoseconds: 500_000_000) // wait for minimize

            let tmpPath = NSTemporaryDirectory() + "clu_ss_\(UUID().uuidString).png"
            // Interactive region select, no sound. Generous timeout — the user
            // may take a while to drag out a region.
            _ = await ProcessRunner.run(executable: "/usr/sbin/screencapture",
                                        arguments: ["-ix", tmpPath],
                                        timeout: 600)

            NSApp.windows.forEach { $0.deminiaturize(nil) }
            NSApp.activate()
            isCapturingScreenshot = false

            let tmpURL = URL(fileURLWithPath: tmpPath)
            defer { try? FileManager.default.removeItem(at: tmpURL) }
            guard let imgData = try? Data(contentsOf: tmpURL),
                  let nsImg = NSImage(data: imgData),
                  let cgImg = nsImg.cgImage(forProposedRect: nil, context: nil, hints: nil)
            else { return }   // cancelled with Esc

            let ocrText = await Self.recognizeText(in: cgImg)
            attachedFileName = "screenshot.png"
            attachedFileContent = ocrText.isEmpty ? "[Screenshot captured — no text detected]" : ocrText
            attachmentIsScreenshot = true
        }
    }

    /// Vision OCR, performed off the main thread.
    private static func recognizeText(in cgImage: CGImage) async -> String {
        await withCheckedContinuation { (continuation: CheckedContinuation<String, Never>) in
            DispatchQueue.global(qos: .userInitiated).async {
                let request = VNRecognizeTextRequest()
                request.recognitionLevel = .accurate
                request.usesLanguageCorrection = true
                let handler = VNImageRequestHandler(cgImage: cgImage, options: [:])
                do {
                    try handler.perform([request])
                    let text = (request.results ?? [])
                        .compactMap { $0.topCandidates(1).first?.string }
                        .joined(separator: "\n")
                    continuation.resume(returning: text)
                } catch {
                    continuation.resume(returning: "")
                }
            }
        }
    }

    // MARK: - Folder indexing

    func indexFolder(url: URL) {
        let token = UUID()
        indexingToken = token
        indexedFolderName = url.lastPathComponent
        dispatch.attachedFolder = url.path
        documentLibrary = nil
        libraryVectors = [:]
        libraryStatus = "Reading \(url.lastPathComponent)\u{2026}"
        Task {
            let library = await Task.detached(priority: .userInitiated) {
                DocumentLibrary.build(url: url)
            }.value
            guard indexingToken == token else { return }   // superseded or cleared
            documentLibrary = library
            libraryStatus = library.summary
            if isModelInstalled(SemanticMemory.model), !library.chunks.isEmpty {
                await embedLibrary(library, token: token)
            }
        }
    }

    /// Embeds passages for search by meaning, reusing cached vectors.
    private func embedLibrary(_ library: DocumentLibrary, token: UUID) async {
        var cache = await Task.detached(priority: .utility) { DocumentVectorCache.load() }.value
        let missing = library.chunks.filter { cache[$0.key] == nil }
        let total = library.chunks.count
        var done = total - missing.count
        var start = 0
        while start < missing.count {
            guard indexingToken == token else { return }
            let batch = Array(missing[start..<min(start + 32, missing.count)])
            guard let vectors = try? await SemanticMemory.embed(batch.map { "search_document: " + $0.text }, baseURL: ollamaURL),
                  vectors.count == batch.count
            else {
                if indexingToken == token { libraryStatus = library.summary + " \u{00B7} keyword search" }
                return
            }
            for (chunk, vector) in zip(batch, vectors) { cache[chunk.key] = vector }
            done += batch.count
            start += batch.count
            if indexingToken == token {
                libraryStatus = "Learning \(library.rootName): \(done) of \(total) passages"
            }
        }
        guard indexingToken == token else { return }
        var vectors: [String: [Float]] = [:]
        for chunk in library.chunks { vectors[chunk.key] = cache[chunk.key] }
        libraryVectors = vectors
        libraryStatus = library.summary + " \u{00B7} search by meaning"
        if !missing.isEmpty {
            let keep = Set(library.chunks.map(\.key))
            let snapshot = cache
            Task.detached(priority: .utility) { DocumentVectorCache.save(snapshot, keep: keep) }
        }
    }

    func clearFolderIndex() {
        dispatch.attachedFolder = nil
        indexingToken = UUID()
        indexedFolderName = nil
        documentLibrary = nil
        libraryVectors = [:]
        libraryStatus = nil
    }

    // MARK: - Voice recording

    func toggleRecording() {
        if isRecording { stopRecording(); return }
        SFSpeechRecognizer.requestAuthorization { [weak self] status in
            DispatchQueue.main.async {
                guard status == .authorized else { return }
                self?.startRecording()
            }
        }
    }

    private func startRecording() {
        guard !isRecording,
              let recognizer = speechRecognizer,
              recognizer.isAvailable else { return }

        let request = SFSpeechAudioBufferRecognitionRequest()
        request.shouldReportPartialResults = true
        recognitionRequest = request

        let inputNode = audioEngine.inputNode
        inputNode.removeTap(onBus: 0)   // a stale tap would crash installTap
        let format = inputNode.outputFormat(forBus: 0)
        inputNode.installTap(onBus: 0, bufferSize: 1024, format: format) { buffer, _ in
            request.append(buffer)
        }

        recognitionTask = recognizer.recognitionTask(with: request) { [weak self] result, error in
            if let result {
                let text = result.bestTranscription.formattedString
                DispatchQueue.main.async { self?.inputText = text }
            }
            if error != nil || result?.isFinal == true {
                DispatchQueue.main.async { self?.stopRecording() }
            }
        }

        audioEngine.prepare()
        do {
            try audioEngine.start()
            isRecording = true
        } catch {
            stopRecording()
        }
    }

    private func stopRecording() {
        if audioEngine.isRunning { audioEngine.stop() }
        audioEngine.inputNode.removeTap(onBus: 0)
        recognitionRequest?.endAudio()
        recognitionTask?.cancel()
        recognitionRequest = nil
        recognitionTask = nil
        isRecording = false
    }

    // MARK: - Text-to-speech

    func speak(message: ChatMessage) {
        let wasThisMessage = (speakingMessageId == message.id)
        if speechSynthesizer.isSpeaking || currentUtterance != nil {
            currentUtterance = nil
            speakingMessageId = nil
            speechSynthesizer.stopSpeaking(at: .immediate)
            if wasThisMessage { return }   // second tap = stop
        }

        let utterance = AVSpeechUtterance(string: Self.speakableText(from: message.content))
        utterance.rate = 0.50
        utterance.voice = AVSpeechSynthesisVoice(language: "en-US")
        currentUtterance = utterance
        speakingMessageId = message.id
        speechSynthesizer.speak(utterance)
    }

    /// Called by the synthesizer delegate when an utterance finishes or is cancelled.
    private func speechEnded(_ utterance: AVSpeechUtterance) {
        guard currentUtterance === utterance else { return }   // stale callback
        currentUtterance = nil
        speakingMessageId = nil
    }

    private static func speakableText(from markdown: String) -> String {
        var text = markdown
        text = text.replacingOccurrences(of: "```[\\s\\S]*?```", with: "[code block]", options: .regularExpression)
        text = text.replacingOccurrences(of: "`[^`]*`", with: "", options: .regularExpression)
        text = text.replacingOccurrences(of: "\\*\\*([^*]*)\\*\\*", with: "$1", options: .regularExpression)
        text = text.replacingOccurrences(of: "\\*([^*]*)\\*", with: "$1", options: .regularExpression)
        text = text.replacingOccurrences(of: "#+ ", with: "", options: .regularExpression)
        return text.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    // MARK: - Notifications

    /// A bare SwiftPM executable (e.g. Xcode ▶ on Package.swift) has no bundle
    /// identifier, and UNUserNotificationCenter throws an uncaught exception
    /// in that case — so every notification call is guarded.
    private var canUseNotifications: Bool { Bundle.main.bundleIdentifier != nil }

    func requestNotificationPermission() {
        guard canUseNotifications else { return }
        UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound]) { _, _ in }
    }

    private func sendBackgroundNotification(preview: String) {
        guard canUseNotifications, !NSApp.isActive, !preview.isEmpty else { return }
        let content = UNMutableNotificationContent()
        content.title = "CLU"
        content.body = String(preview.prefix(140))
        content.sound = .default
        let req = UNNotificationRequest(identifier: UUID().uuidString, content: content, trigger: nil)
        UNUserNotificationCenter.current().add(req)
    }

    // MARK: - URL scheme (clu://ask?q=…)

    func handleURL(_ url: URL) {
        guard url.scheme == "clu", url.host == "ask" || url.host == "new" else { return }
        let components = URLComponents(url: url, resolvingAgainstBaseURL: false)
        let query = components?.queryItems?.first(where: { $0.name == "q" })?.value ?? ""
        guard !query.isEmpty else { return }
        newChat()
        Task {
            try? await Task.sleep(nanoseconds: 100_000_000)
            // Any app or web page can open a clu:// link, so this turn is
            // untrusted: auto-run will always ask before executing anything.
            send(text: query, origin: .externalURL)
        }
    }

    // MARK: - Export

    func exportCurrentChat() {
        let finished = messages.filter { !$0.isStreaming }
        guard !finished.isEmpty else { return }

        let content = finished.map { msg -> String in
            if msg.role == .user, RunReport.parse(msg.content) != nil {
                return "## Run result\n\n" + msg.content
            }
            let header = msg.role == .user ? "## You" : "## CLU"
            return header + "\n\n" + msg.content
        }.joined(separator: "\n\n---\n\n")

        let panel = NSSavePanel()
        panel.allowedContentTypes = [UTType(filenameExtension: "md") ?? .plainText]
        panel.nameFieldStringValue = "CLU Chat.md"
        panel.message = "Export conversation as Markdown"
        if panel.runModal() == .OK, let url = panel.url {
            try? content.write(to: url, atomically: true, encoding: .utf8)
        }
    }

    func exportCurrentChatAsHTML() {
        let finished = messages.filter { !$0.isStreaming }
        guard !finished.isEmpty else { return }

        var body = ""
        for msg in finished {
            if msg.role == .user, RunReport.parse(msg.content) != nil {
                body += "<div class='assistant'>\(HTMLExport.markdownToHTML(msg.content))</div>\n"
            } else if msg.role == .user {
                body += "<div class='user'>\(HTMLExport.escape(msg.content))</div>\n"
            } else {
                body += "<div class='assistant'>\(HTMLExport.markdownToHTML(msg.content))</div><hr>\n"
            }
        }

        let html = """
        <!DOCTYPE html>
        <html lang="en">
        <head><meta charset="utf-8"><title>CLU Chat</title>
        <style>
        body{max-width:780px;margin:48px auto;padding:0 24px;font-family:-apple-system,sans-serif;background:#000;color:#e8e8e8;font-size:15px;line-height:1.65}
        h1{font-weight:300;font-size:22px;margin-bottom:32px;opacity:.7}
        .user{background:#fff;color:#000;padding:11px 16px;border-radius:16px;margin:8px 0 8px auto;max-width:78%;width:fit-content;font-size:14px;white-space:pre-wrap}
        .assistant{padding:12px 0;white-space:pre-wrap}
        pre{background:#111;border:1px solid #222;border-radius:8px;padding:14px;overflow-x:auto;font-size:13px;line-height:1.5}
        code{font-family:ui-monospace,monospace;font-size:13px}
        :not(pre)>code{background:#1a1a1a;padding:2px 5px;border-radius:4px}
        hr{border:none;border-top:1px solid #1a1a1a;margin:20px 0}
        </style></head>
        <body><h1>CLU — Chat Export</h1>
        \(body)</body></html>
        """

        let panel = NSSavePanel()
        panel.allowedContentTypes = [.html]
        panel.nameFieldStringValue = "CLU Chat.html"
        panel.message = "Export conversation as HTML"
        if panel.runModal() == .OK, let url = panel.url {
            try? html.write(to: url, atomically: true, encoding: .utf8)
        }
    }
}

// MARK: - Speech delegate

/// Bridges AVSpeechSynthesizer's delegate callbacks (arbitrary thread) back
/// to the view model. Replaces a polling loop that could clear the "speaking"
/// indicator before the utterance had even started.
private final class SpeechObserver: NSObject, AVSpeechSynthesizerDelegate {
    /// Set once when the view model starts; read from the synthesizer's callbacks.
    nonisolated(unsafe) var onFinished: ((AVSpeechUtterance) -> Void)?

    func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didFinish utterance: AVSpeechUtterance) {
        onFinished?(utterance)
    }

    func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didCancel utterance: AVSpeechUtterance) {
        onFinished?(utterance)
    }
}

// MARK: - Code block parsing

/// Finds fenced code blocks in a reply. Shared by auto-run.
enum CodeBlockParser {
    static func executableBlocks(in text: String) -> [(lang: String, code: String)] {
        var result: [(lang: String, code: String)] = []
        var remaining = Substring(text)

        while let openRange = remaining.range(of: "```") {
            var tail = remaining[openRange.upperBound...]
            let lang: String
            if let nl = tail.firstIndex(of: "\n") {
                lang = tail[..<nl].trimmingCharacters(in: .whitespaces)
                tail = tail[tail.index(after: nl)...]
            } else {
                break
            }

            let code: Substring
            if let closeRange = tail.range(of: "\n```") {
                code = tail[..<closeRange.lowerBound]
                remaining = tail[closeRange.upperBound...]
            } else if let closeRange = tail.range(of: "```") {
                code = tail[..<closeRange.lowerBound]
                remaining = tail[closeRange.upperBound...]
            } else {
                break   // unterminated fence
            }

            if CodeLanguages.executable.contains(lang.lowercased()) {
                result.append((lang: lang, code: String(code).trimmingCharacters(in: .newlines)))
            }
        }
        return result
    }
}

// MARK: - HTML export

enum HTMLExport {
    static func escape(_ s: String) -> String {
        s.replacingOccurrences(of: "&", with: "&amp;")
         .replacingOccurrences(of: "<", with: "&lt;")
         .replacingOccurrences(of: ">", with: "&gt;")
         .replacingOccurrences(of: "\"", with: "&quot;")
    }

    /// Minimal Markdown → HTML. Code fences are extracted first so bold /
    /// italic rules never mangle code.
    static func markdownToHTML(_ text: String) -> String {
        var html = ""
        let parts = text.components(separatedBy: "```")
        for (i, part) in parts.enumerated() {
            if i % 2 == 1 {
                // Inside a fence: drop the language line, keep the code verbatim.
                var code = part
                if let nl = code.firstIndex(of: "\n") {
                    code = String(code[code.index(after: nl)...])
                }
                html += "<pre><code>\(escape(code))</code></pre>"
            } else {
                html += inlineMarkdown(escape(part))
            }
        }
        return html
    }

    private static func inlineMarkdown(_ escaped: String) -> String {
        var html = escaped
        html = html.replacingOccurrences(of: "\\*\\*([^*]+)\\*\\*", with: "<strong>$1</strong>", options: .regularExpression)
        html = html.replacingOccurrences(of: "\\*([^*\\n]+)\\*", with: "<em>$1</em>", options: .regularExpression)
        html = html.replacingOccurrences(of: "`([^`]+)`", with: "<code>$1</code>", options: .regularExpression)
        return html.split(separator: "\n", omittingEmptySubsequences: false).map { line in
            let s = String(line)
            if s.hasPrefix("### ") { return "<h3>\(s.dropFirst(4))</h3>" }
            if s.hasPrefix("## ")  { return "<h2>\(s.dropFirst(3))</h2>" }
            if s.hasPrefix("# ")   { return "<h1>\(s.dropFirst(2))</h1>" }
            return s
        }.joined(separator: "\n")
    }
}
