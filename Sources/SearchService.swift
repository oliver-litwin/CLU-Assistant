import Foundation

// =============================================================================
//  SearchService.swift
//  ---------------------------------------------------------------------------
//  Live web search via Serper.dev, injected into the prompt as
//  "## Live Web Results" when a query looks time-sensitive.
//
//  SECURITY: the API key used to be hardcoded in this file. It now lives in
//  the macOS Keychain (Settings ▸ Web Search), with an optional
//  SERPER_API_KEY environment-variable fallback for dev runs. With no key,
//  search is simply skipped and chat works as normal.
// =============================================================================

struct SearchResult {
    let title: String
    let snippet: String
    let link: String
}

/// Stateless apart from the Keychain, so safe to share across threads.
final class SearchService: Sendable {
    static let shared = SearchService()

    private static let keychainAccount = "serper_api_key"

    private init() {}

    // MARK: - API key

    var apiKey: String? {
        if let stored = KeychainHelper.get(Self.keychainAccount, service: KeychainHelper.appService),
           !stored.isEmpty {
            return stored
        }
        if let env = ProcessInfo.processInfo.environment["SERPER_API_KEY"], !env.isEmpty {
            return env
        }
        return nil
    }

    var isConfigured: Bool { apiKey != nil }

    /// Saves (or clears, when empty) the key in the Keychain.
    @discardableResult
    func setAPIKey(_ key: String) -> Bool {
        let trimmed = key.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty {
            return KeychainHelper.delete(Self.keychainAccount, service: KeychainHelper.appService)
        }
        return KeychainHelper.set(trimmed, forKey: Self.keychainAccount, service: KeychainHelper.appService)
    }

    // MARK: - Search

    func search(query: String) async -> [SearchResult] {
        guard let apiKey = self.apiKey,
              let url = URL(string: "https://google.serper.dev/search") else { return [] }

        var req = URLRequest(url: url)
        req.httpMethod = "POST"
        req.timeoutInterval = 12
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.setValue(apiKey, forHTTPHeaderField: "X-API-KEY")
        req.httpBody = try? JSONSerialization.data(withJSONObject: ["q": query, "num": 5])

        guard let (data, response) = try? await URLSession.shared.data(for: req),
              (response as? HTTPURLResponse)?.statusCode == 200,
              let json = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
              let organic = json["organic"] as? [[String: Any]]
        else { return [] }

        return organic.prefix(5).compactMap { item in
            guard let t = item["title"]   as? String,
                  let s = item["snippet"] as? String,
                  let l = item["link"]    as? String else { return nil }
            return SearchResult(title: t, snippet: s, link: l)
        }
    }

    // MARK: - Heuristic

    /// Keyword heuristic for "this needs fresh information".
    func needsSearch(_ query: String) -> Bool {
        let q = query.lowercased()
        let keywords = [
            "news", "today", "current", "latest", "right now", "recently",
            "weather", "price", "stock", "score", "standings",
            "who is", "who won", "who leads", "who runs", "ceo of", "president of",
            "what happened", "when did", "when is", "is it true"
        ]
        if keywords.contains(where: { q.contains($0) }) { return true }

        // Recent years, computed instead of hardcoded so this never goes stale.
        let year = Calendar.current.component(.year, from: Date())
        return [year - 2, year - 1, year, year + 1].contains { q.contains(String($0)) }
    }
}
