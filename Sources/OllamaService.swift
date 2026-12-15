import Foundation

// =============================================================================
//  OllamaService.swift
//  ---------------------------------------------------------------------------
//  Thin, stateless client for the local Ollama HTTP API:
//    • stream(...)        — /api/chat, streamed token by token
//    • generateTitle(...) — /api/generate, one-shot short title
//    • listModels()       — /api/tags
//
//  Model types (ChatMessage etc.) live in ChatModels.swift.
// =============================================================================

struct OllamaError: LocalizedError {
    let message: String
    var errorDescription: String? { message }
}

/// Immutable (base URL, model name, a thread-safe usage log), so it can be
/// handed to background work freely.
final class OllamaService: Sendable {
    static let defaultBaseURL = "http://127.0.0.1:11434"
    /// Tokens the model can see at once. Macs with 16 GB+ get a larger window
    /// so long chats keep more history. The UI's context meter reads this.
    static let contextWindow: Int = ProcessInfo.processInfo.physicalMemory >= 16 * 1_073_741_824 ? 16384 : 8192
    /// Tokens kept free for the reply (`num_predict`).
    static let replyReserve = 2048

    let baseURL: String
    let modelName: String

    init(baseURL: String, modelName: String) {
        var trimmed = baseURL.trimmingCharacters(in: .whitespacesAndNewlines)
        while trimmed.hasSuffix("/") { trimmed.removeLast() }
        self.baseURL = trimmed.isEmpty ? Self.defaultBaseURL : trimmed
        self.modelName = modelName.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    // MARK: - Streaming chat

    /// Streams the assistant reply. Cancelling the consuming task (or simply
    /// breaking out of the `for try await` loop) tears down the HTTP request,
    /// so Ollama actually stops generating instead of burning GPU in the
    /// background.
    /// Records whether a reply used local tools, so the caller can treat the
    /// turn as untrusted (a file the model read may contain instructions).
    final class ToolUsage: @unchecked Sendable {
        private let lock = NSLock()
        private var activities: [String] = []
        func record(_ activity: String) { lock.withLock { activities.append(activity) } }
        var used: Bool { lock.withLock { !activities.isEmpty } }
    }

    let toolUsage = ToolUsage()

    private static let toolSupportLock = NSLock()
    nonisolated(unsafe) private static var modelsWithoutTools: Set<String> = []

    static func supportsTools(_ model: String) -> Bool {
        toolSupportLock.withLock { !modelsWithoutTools.contains(model) }
    }

    private static func markNoTools(_ model: String) {
        toolSupportLock.withLock { _ = modelsWithoutTools.insert(model) }
    }

    /// Streams the assistant reply. With `tools`, the model may call the
    /// read-only LocalTools; each call shows up in the reply as a short
    /// quoted line ("Read ~/notes.md") and its result goes back to the model.
    func stream(messages: [ChatMessage], systemPrompt: String, tools: Bool = false) -> AsyncThrowingStream<String, Error> {
        let baseURL = self.baseURL
        let modelName = self.modelName
        let usage = self.toolUsage

        return AsyncThrowingStream { continuation in
            let task = Task {
                do {
                    guard let url = URL(string: "\(baseURL)/api/chat") else {
                        throw OllamaError(message: "Invalid Ollama URL: \(baseURL)")
                    }

                    // Keep the newest messages that fit, so the system prompt
                    // (instructions, memory) is never the part that gets cut.
                    let fitted = ContextBudget.fit(messages,
                                                   systemPrompt: systemPrompt,
                                                   window: OllamaService.contextWindow,
                                                   reserve: OllamaService.replyReserve)
                    var system = systemPrompt
                    if fitted.dropped > 0 {
                        system += "\n\n(Note: the \(fitted.dropped) oldest message\(fitted.dropped == 1 ? "" : "s") of this chat were left out to fit your context window.)"
                    }
                    var apiMessages: [[String: Any]] = [
                        ["role": "system", "content": system]
                    ]
                    apiMessages += fitted.messages.map { ["role": $0.role.rawValue, "content": $0.content] }

                    var offerTools = tools && Self.supportsTools(modelName)
                    var toolChars = 0
                    var round = 0
                    var endsWithBreak = true

                    func emit(_ text: String) {
                        guard !text.isEmpty else { return }
                        continuation.yield(text)
                        endsWithBreak = text.hasSuffix("\n\n")
                    }

                    while true {
                        round += 1
                        let useTools = offerTools && round <= LocalTools.maxRounds

                        var req = URLRequest(url: url)
                        req.httpMethod = "POST"
                        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
                        // Idle timeout between packets — generous because the first
                        // token can take a while when Ollama is cold-loading a model.
                        req.timeoutInterval = 300
                        var body: [String: Any] = [
                            "model": modelName,
                            "messages": apiMessages,
                            "stream": true,
                            "options": [
                                "temperature": 0.15,
                                "num_predict": OllamaService.replyReserve,
                                "num_ctx": OllamaService.contextWindow,
                                "top_p": 0.9,
                                "repeat_penalty": 1.1
                            ]
                        ]
                        if useTools { body["tools"] = LocalTools.schemas }
                        req.httpBody = try JSONSerialization.data(withJSONObject: body)

                        let (bytes, response) = try await URLSession.shared.bytes(for: req)
                        guard let http = response as? HTTPURLResponse else {
                            throw OllamaError(message: "No response from Ollama at \(baseURL).")
                        }
                        guard http.statusCode == 200 else {
                            var errorBody = ""
                            for try await line in bytes.lines {
                                errorBody += line
                                if errorBody.count > 1000 { break }
                            }
                            // Models without tool support: remember, and ask again without tools.
                            if useTools, http.statusCode == 400, errorBody.lowercased().contains("tool") {
                                Self.markNoTools(modelName)
                                offerTools = false
                                round -= 1
                                continue
                            }
                            throw Self.httpError(status: http.statusCode, body: errorBody, model: modelName)
                        }

                        var content = ""
                        var calls: [[String: Any]] = []
                        for try await line in bytes.lines {
                            try Task.checkCancellation()
                            guard !line.isEmpty,
                                  let data = line.data(using: .utf8),
                                  let json = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
                            else { continue }

                            // Ollama reports mid-stream failures as {"error": "..."}.
                            if let err = json["error"] as? String {
                                throw OllamaError(message: "Ollama error: \(err)")
                            }
                            if let msg = json["message"] as? [String: Any] {
                                if let chunk = msg["content"] as? String, !chunk.isEmpty {
                                    content += chunk
                                    emit(chunk)
                                }
                                if let toolCalls = msg["tool_calls"] as? [[String: Any]] {
                                    calls += toolCalls
                                }
                            }
                            if let done = json["done"] as? Bool, done { break }
                        }

                        guard useTools, !calls.isEmpty else { break }

                        // Run the calls and hand the results back for another round.
                        apiMessages.append(["role": "assistant", "content": content, "tool_calls": calls])
                        for call in calls.prefix(4) {
                            try Task.checkCancellation()
                            let function = call["function"] as? [String: Any] ?? [:]
                            let name = function["name"] as? String ?? ""
                            var arguments = function["arguments"] as? [String: Any] ?? [:]
                            if arguments.isEmpty, let text = function["arguments"] as? String,
                               let data = text.data(using: .utf8),
                               let object = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] {
                                arguments = object
                            }
                            let result: LocalTools.Result
                            if toolChars >= LocalTools.maxTotalChars {
                                result = LocalTools.Result(activity: "Stopped looking (enough for one message)",
                                                           output: "Tool limit reached for this message. Answer with what you have.")
                            } else {
                                result = await LocalTools.run(name: name, arguments: arguments)
                            }
                            toolChars += result.output.count
                            usage.record(result.activity)
                            emit((endsWithBreak ? "" : "\n\n") + "> " + result.activity + "\n\n")
                            apiMessages.append(["role": "tool", "content": result.output, "tool_name": name])
                        }
                    }
                    continuation.finish()
                } catch is CancellationError {
                    continuation.finish()
                } catch {
                    if Task.isCancelled {
                        continuation.finish()
                    } else {
                        continuation.finish(throwing: error)
                    }
                }
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }

    private static func httpError(status: Int, body: String, model: String) -> OllamaError {
        let detail = ((try? JSONSerialization.jsonObject(with: Data(body.utf8))) as? [String: Any])?["error"] as? String
        if status == 404 {
            return OllamaError(message: "Model '\(model)' isn't available in Ollama\(detail.map { " (\($0))" } ?? ""). "
                               + "Pull it with `ollama pull \(model)` or pick another model in Settings.")
        }
        return OllamaError(message: "Ollama returned HTTP \(status)\(detail.map { ": \($0)" } ?? ".")")
    }

    // MARK: - One-shot completion

    /// Non-streaming completion for background jobs (style notes and the
    /// like). Asks the model not to think first; models that don't know the
    /// option get the request again without it.
    func complete(prompt: String, maxTokens: Int = 800, temperature: Double = 0.3,
                  contextTokens: Int = 8192, timeout: TimeInterval = 180) async throws -> String {
        do {
            return try await completeOnce(prompt: prompt, maxTokens: maxTokens, temperature: temperature,
                                          contextTokens: contextTokens, timeout: timeout, disableThinking: true)
        } catch let error as OllamaError where error.message.lowercased().contains("think") {
            return try await completeOnce(prompt: prompt, maxTokens: maxTokens, temperature: temperature,
                                          contextTokens: contextTokens, timeout: timeout, disableThinking: false)
        }
    }

    private func completeOnce(prompt: String, maxTokens: Int, temperature: Double,
                              contextTokens: Int, timeout: TimeInterval, disableThinking: Bool) async throws -> String {
        guard let url = URL(string: "\(baseURL)/api/generate") else {
            throw OllamaError(message: "The Ollama address in Settings isn't a valid URL.")
        }
        var req = URLRequest(url: url)
        req.httpMethod = "POST"
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.timeoutInterval = timeout
        var body: [String: Any] = [
            "model": modelName,
            "prompt": prompt,
            "stream": false,
            "options": ["temperature": temperature, "num_predict": maxTokens, "num_ctx": contextTokens]
        ]
        if disableThinking { body["think"] = false }
        req.httpBody = try JSONSerialization.data(withJSONObject: body)

        let (data, response) = try await URLSession.shared.data(for: req)
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        guard status == 200 else {
            throw Self.httpError(status: status, body: String(decoding: data, as: UTF8.self), model: modelName)
        }
        guard let json = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
              let text = json["response"] as? String else {
            throw OllamaError(message: "Ollama sent a reply C.L.U. couldn't read.")
        }
        return Self.removingThinking(text)
    }

    /// Drops `<think>…</think>` blocks some models emit before the answer.
    static func removingThinking(_ text: String) -> String {
        text.replacingOccurrences(of: "<think>[\\s\\S]*?</think>", with: "", options: .regularExpression)
            .replacingOccurrences(of: "^[\\s\\S]*?</think>", with: "", options: .regularExpression)
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    // MARK: - One-shot title generation

    /// Returns a cleaned 3–5 word title, or nil if Ollama is unavailable.
    func generateTitle(for userMessage: String) async -> String? {
        guard let url = URL(string: "\(baseURL)/api/generate") else { return nil }
        var req = URLRequest(url: url)
        req.httpMethod = "POST"
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.timeoutInterval = 20

        let prompt = "Write a very short title (3-5 words, no quotes, no period at the end) summarizing this message: \(userMessage.prefix(300))"
        let body: [String: Any] = [
            "model": modelName,
            "prompt": prompt,
            "stream": false,
            "options": ["temperature": 0.3, "num_predict": 20, "num_ctx": 512]
        ]
        req.httpBody = try? JSONSerialization.data(withJSONObject: body)

        guard let (data, response) = try? await URLSession.shared.data(for: req),
              (response as? HTTPURLResponse)?.statusCode == 200,
              let json = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
              let raw = json["response"] as? String
        else { return nil }

        return Self.cleanTitle(raw)
    }

    static func cleanTitle(_ raw: String) -> String? {
        var title = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        // Models sometimes answer on several lines — keep the first real one.
        if let firstLine = title.split(separator: "\n").first {
            title = String(firstLine)
        }
        if title.lowercased().hasPrefix("title:") {
            title = String(title.dropFirst("title:".count))
        }
        title = title.trimmingCharacters(in: CharacterSet(charactersIn: "\"'`*#").union(.whitespacesAndNewlines))
        while title.hasSuffix(".") { title.removeLast() }
        title = title.trimmingCharacters(in: .whitespacesAndNewlines)
        return title.isEmpty ? nil : String(title.prefix(60))
    }

    // MARK: - Downloading models

    /// Progress of `ollama pull`, as reported by /api/pull.
    struct PullProgress {
        let status: String
        /// 0...1 while a layer is downloading, nil for other steps.
        let fraction: Double?
    }

    /// Streams the download of `model` (e.g. "qwen3:8b"). Finishes after Ollama
    /// reports success; throws with Ollama's message on failure.
    func pull(model: String) -> AsyncThrowingStream<PullProgress, Error> {
        let baseURL = self.baseURL
        return AsyncThrowingStream { continuation in
            let task = Task {
                do {
                    guard let url = URL(string: "\(baseURL)/api/pull") else {
                        throw OllamaError(message: "Invalid Ollama URL: \(baseURL)")
                    }
                    var req = URLRequest(url: url)
                    req.httpMethod = "POST"
                    req.setValue("application/json", forHTTPHeaderField: "Content-Type")
                    req.timeoutInterval = 600
                    req.httpBody = try JSONSerialization.data(withJSONObject: ["model": model, "stream": true])

                    let (bytes, response) = try await URLSession.shared.bytes(for: req)
                    guard (response as? HTTPURLResponse)?.statusCode == 200 else {
                        throw OllamaError(message: "Ollama couldn't start downloading \(model).")
                    }
                    for try await line in bytes.lines {
                        try Task.checkCancellation()
                        guard let data = line.data(using: .utf8),
                              let json = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
                        else { continue }
                        if let err = json["error"] as? String {
                            throw OllamaError(message: err)
                        }
                        let status = json["status"] as? String ?? ""
                        var fraction: Double? = nil
                        if let total = (json["total"] as? NSNumber)?.doubleValue, total > 0,
                           let done = (json["completed"] as? NSNumber)?.doubleValue {
                            fraction = min(max(done / total, 0), 1)
                        }
                        continuation.yield(PullProgress(status: status, fraction: fraction))
                        if status == "success" { break }
                    }
                    continuation.finish()
                } catch {
                    continuation.finish(throwing: error)
                }
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }

    /// A sensible default model for this Mac's memory.
    static var recommendedModel: (name: String, size: String) {
        ProcessInfo.processInfo.physicalMemory >= 16 * 1_073_741_824
            ? ("qwen3:8b", "about 5 GB")
            : ("qwen3:4b", "about 2.5 GB")
    }

    // MARK: - Installed models

    func listModels() async -> [String]? {
        guard let url = URL(string: "\(baseURL)/api/tags") else { return nil }
        var req = URLRequest(url: url)
        req.timeoutInterval = 5
        guard let (data, response) = try? await URLSession.shared.data(for: req),
              (response as? HTTPURLResponse)?.statusCode == 200,
              let json = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
              let models = json["models"] as? [[String: Any]]
        else { return nil }
        return models.compactMap { $0["name"] as? String }.sorted()
    }
}

// MARK: - Context budget

/// Decides which chat messages fit in the model's context window alongside the
/// system prompt. Pure and deterministic so it can be unit-tested.
enum ContextBudget {
    /// Rough token estimate. Deliberately pessimistic (3.5 characters a token)
    /// so we trim a little early rather than let Ollama cut the prompt itself.
    static func estimateTokens(_ text: String) -> Int {
        Int((Double(text.count) / 3.5).rounded(.up)) + 4
    }

    /// Newest messages that fit, oldest first. Always keeps the latest message,
    /// and never starts the kept history with an assistant reply.
    static func fit(_ messages: [ChatMessage], systemPrompt: String,
                    window: Int, reserve: Int) -> (messages: [ChatMessage], dropped: Int) {
        guard let last = messages.last else { return ([], 0) }
        var budget = window - reserve - estimateTokens(systemPrompt)
        var kept: [ChatMessage] = [last]
        budget -= estimateTokens(last.content)
        for message in messages.dropLast().reversed() {
            let cost = estimateTokens(message.content)
            if cost > budget { break }
            budget -= cost
            kept.insert(message, at: 0)
        }
        while kept.count > 1, kept.first?.role == .assistant {
            kept.removeFirst()
        }
        return (kept, messages.count - kept.count)
    }
}
