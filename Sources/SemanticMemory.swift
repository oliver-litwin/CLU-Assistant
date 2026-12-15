import Foundation
import CryptoKit

// =============================================================================
//  SemanticMemory.swift
//  ---------------------------------------------------------------------------
//  "Smart recall": finds memory entries by meaning rather than shared keywords,
//  using a small local embedding model served by Ollama. Nothing leaves the Mac.
//
//  • Entry vectors are cached in ~/Library/Application Support/CLU/
//    memory-index.json (0600), keyed by a hash of the entry text, so only new
//    or edited entries are embedded again.
//  • Every failure path returns nil and the caller falls back to
//    MemoryStore's keyword ranking, so memory never stops working.
// =============================================================================

enum SemanticMemory {
    /// Embedding model pulled through Ollama when the person turns this on.
    static let model = "nomic-embed-text"
    static let downloadSize = "about 270 MB"

    /// Minimum similarity for an entry to count as relevant.
    static let threshold = 0.5
    /// Small boost per shared keyword, so exact names still rank well.
    static let keywordBoost = 0.03

    private struct Index: Codable {
        var model: String
        var vectors: [String: [Float]]
    }

    static var indexURL: URL {
        SessionStore.directory.appendingPathComponent(DemoMode.isOn ? "memory-index-demo.json" : "memory-index.json")
    }

    // MARK: Retrieval

    /// Up to `limit` relevant entries joined for the system prompt, or nil when
    /// embeddings are unavailable or nothing is relevant enough.
    static func relevantContext(for query: String, baseURL: String, limit: Int = 10) async -> String? {
        let trimmedQuery = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedQuery.isEmpty, let raw = MemoryStore.readRaw() else { return nil }
        let entries = MemoryStore.userEntries(from: raw)
        guard !entries.isEmpty else { return nil }

        var index = loadIndex()
        if index.model != model { index = Index(model: model, vectors: [:]) }

        let keyed = entries.map { (key: key(for: $0), text: $0) }
        let missing = keyed.filter { index.vectors[$0.key] == nil }
        let live = Set(keyed.map { $0.key })
        let hadStale = index.vectors.keys.contains { !live.contains($0) }

        if !missing.isEmpty {
            // nomic-embed-text expects these task prefixes.
            guard let vectors = try? await embed(missing.map { "search_document: " + $0.text }, baseURL: baseURL),
                  vectors.count == missing.count
            else { return nil }
            for (entry, vector) in zip(missing, vectors) { index.vectors[entry.key] = vector }
        }
        if !missing.isEmpty || hadStale {
            index.vectors = index.vectors.filter { live.contains($0.key) }
            saveIndex(index)
        }

        guard let queryVector = try? await embed(["search_query: " + trimmedQuery], baseURL: baseURL).first
        else { return nil }

        let tokens = MemoryStore.queryTokens(trimmedQuery)
        let scored: [(position: Int, text: String, score: Double)] = keyed.enumerated().compactMap { position, entry in
            guard let vector = index.vectors[entry.key] else { return nil }
            let lower = entry.text.lowercased()
            let hits = tokens.reduce(0) { $0 + (lower.contains($1) ? 1 : 0) }
            return (position, entry.text, cosine(queryVector, vector) + keywordBoost * Double(hits))
        }

        let top = rank(scored, limit: limit)
        return top.isEmpty ? nil : top.joined(separator: "\n\n")
    }

    /// Pure ranking step (unit-tested): best first, ties keep file order.
    static func rank(_ scored: [(position: Int, text: String, score: Double)], limit: Int) -> [String] {
        scored
            .filter { $0.score >= threshold }
            .sorted { $0.score != $1.score ? $0.score > $1.score : $0.position < $1.position }
            .prefix(limit)
            .map { $0.text }
    }

    // MARK: Maths

    static func cosine(_ a: [Float], _ b: [Float]) -> Double {
        guard a.count == b.count, !a.isEmpty else { return 0 }
        var dot = 0.0, normA = 0.0, normB = 0.0
        for i in a.indices {
            let x = Double(a[i]), y = Double(b[i])
            dot += x * y
            normA += x * x
            normB += y * y
        }
        guard normA > 0, normB > 0 else { return 0 }
        return dot / (normA.squareRoot() * normB.squareRoot())
    }

    static func key(for text: String) -> String {
        SHA256.hash(data: Data(text.utf8)).map { String(format: "%02x", $0) }.joined()
    }

    // MARK: Ollama /api/embed

    private static func embed(_ inputs: [String], baseURL: String) async throws -> [[Float]] {
        var result: [[Float]] = []
        // Batches keep each request small even with a large memory file.
        var start = 0
        while start < inputs.count {
            let batch = Array(inputs[start..<min(start + 32, inputs.count)])
            result += try await embedBatch(batch, baseURL: baseURL)
            start += 32
        }
        return result
    }

    private static func embedBatch(_ inputs: [String], baseURL: String) async throws -> [[Float]] {
        var base = baseURL.trimmingCharacters(in: .whitespacesAndNewlines)
        while base.hasSuffix("/") { base.removeLast() }
        if base.isEmpty { base = OllamaService.defaultBaseURL }
        guard let url = URL(string: "\(base)/api/embed") else {
            throw OllamaError(message: "Invalid Ollama URL")
        }
        var req = URLRequest(url: url)
        req.httpMethod = "POST"
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.timeoutInterval = 20   // first call may load the model
        req.httpBody = try JSONSerialization.data(withJSONObject: ["model": model, "input": inputs])

        let (data, response) = try await URLSession.shared.data(for: req)
        guard (response as? HTTPURLResponse)?.statusCode == 200,
              let json = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
              let rows = json["embeddings"] as? [[NSNumber]]
        else { throw OllamaError(message: "Embedding request failed") }
        return rows.map { $0.map { $0.floatValue } }
    }

    // MARK: Cache file

    private static func loadIndex() -> Index {
        guard let data = try? Data(contentsOf: indexURL),
              let index = try? JSONDecoder().decode(Index.self, from: data)
        else { return Index(model: model, vectors: [:]) }
        return index
    }

    private static func saveIndex(_ index: Index) {
        guard let data = try? JSONEncoder().encode(index) else { return }
        let fm = FileManager.default
        if !fm.fileExists(atPath: SessionStore.directory.path) {
            try? fm.createDirectory(at: SessionStore.directory, withIntermediateDirectories: true,
                                    attributes: [.posixPermissions: 0o700])
        }
        do {
            try data.write(to: indexURL, options: [.atomic])
            try fm.setAttributes([.posixPermissions: 0o600], ofItemAtPath: indexURL.path)
        } catch {
            // Cache only: retrieval still works, it just re-embeds next time.
        }
    }

    /// Removes the cache (e.g. when the memory file is cleared).
    static func clearIndex() {
        try? FileManager.default.removeItem(at: indexURL)
    }
}
