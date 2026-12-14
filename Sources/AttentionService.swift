import Foundation

/// Talks directly to the Gmail and Drive REST APIs (free, personal-quota
/// endpoints) using the access token from GoogleOAuthService. No Anthropic
/// API, no third-party backend — just URLSession straight to Google.
enum AttentionServiceError: LocalizedError {
    case httpError(Int, String)
    case malformedResponse

    var errorDescription: String? {
        switch self {
        case .httpError(let code, let body): return "Google API error \(code): \(body)"
        case .malformedResponse: return "Couldn't parse Google's response."
        }
    }
}

actor AttentionService {
    static let shared = AttentionService()

    private let session = URLSession.shared

    // MARK: - Gmail: unread inbox threads

    /// Mirrors the original artifact's `search_threads(is:unread in:inbox)`:
    /// fetches up to `limit` unread thread ids, then the last message of
    /// each (subject/from/snippet/date) via a metadata-only threads.get.
    func fetchUnreadThreads(limit: Int = 50) async throws -> [MailItem] {
        let token = try await GoogleOAuthService.shared.validAccessToken()

        var listComps = URLComponents(string: "https://gmail.googleapis.com/gmail/v1/users/me/threads")!
        listComps.queryItems = [
            URLQueryItem(name: "q", value: "is:unread in:inbox"),
            URLQueryItem(name: "maxResults", value: String(limit)),
            URLQueryItem(name: "fields", value: "threads(id)")
        ]
        let listData = try await get(listComps.url!, token: token)
        guard let listJSON = try? JSONSerialization.jsonObject(with: listData) as? [String: Any],
              let threads = listJSON["threads"] as? [[String: Any]]
        else { return [] }

        let ids = threads.compactMap { $0["id"] as? String }
        var items: [MailItem] = []
        items.reserveCapacity(ids.count)

        // Bounded concurrency so we don't fire 50 requests at once.
        try await withThrowingTaskGroup(of: MailItem?.self) { group in
            var iterator = ids.makeIterator()
            var inFlight = 0
            let maxConcurrent = 8

            func addNext() {
                guard let id = iterator.next() else { return }
                inFlight += 1
                group.addTask { try await self.fetchThreadSummary(id: id, token: token) }
            }
            for _ in 0..<maxConcurrent { addNext() }
            while inFlight > 0 {
                if let result = try await group.next() {
                    inFlight -= 1
                    if let result { items.append(result) }
                    addNext()
                }
            }
        }
        return items
    }

    private func fetchThreadSummary(id: String, token: String) async throws -> MailItem? {
        var comps = URLComponents(string: "https://gmail.googleapis.com/gmail/v1/users/me/threads/\(id)")!
        comps.queryItems = [
            URLQueryItem(name: "format", value: "metadata"),
            URLQueryItem(name: "metadataHeaders", value: "Subject"),
            URLQueryItem(name: "metadataHeaders", value: "From"),
            URLQueryItem(name: "fields", value: "id,messages(snippet,internalDate,payload/headers)")
        ]
        let data = try await get(comps.url!, token: token)
        guard let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let messages = json["messages"] as? [[String: Any]],
              let last = messages.last
        else { return nil }

        let headers = (last["payload"] as? [String: Any])?["headers"] as? [[String: Any]] ?? []
        let subject = header(headers, "Subject")
        let from = header(headers, "From")
        let snippet = decodeHTMLEntities(last["snippet"] as? String ?? "")
        let date = internalDate(last["internalDate"] as? String)

        var item = MailItem(id: id, subject: subject, sender: from, snippet: snippet, date: date)
        let classified = AttentionClassifier.classify(subject: subject, snippet: snippet, sender: from)
        item.bucket = classified.bucket
        item.urgent = classified.urgent
        return item
    }

    // MARK: - Gmail: drafts

    func fetchDrafts(limit: Int = 20) async throws -> [DraftItem] {
        let token = try await GoogleOAuthService.shared.validAccessToken()

        var listComps = URLComponents(string: "https://gmail.googleapis.com/gmail/v1/users/me/drafts")!
        listComps.queryItems = [
            URLQueryItem(name: "maxResults", value: String(limit)),
            URLQueryItem(name: "fields", value: "drafts(id)")
        ]
        let listData = try await get(listComps.url!, token: token)
        guard let listJSON = try? JSONSerialization.jsonObject(with: listData) as? [String: Any],
              let drafts = listJSON["drafts"] as? [[String: Any]]
        else { return [] }

        let ids = drafts.compactMap { $0["id"] as? String }
        var items: [DraftItem] = []
        items.reserveCapacity(ids.count)

        try await withThrowingTaskGroup(of: DraftItem?.self) { group in
            var iterator = ids.makeIterator()
            var inFlight = 0
            let maxConcurrent = 6
            func addNext() {
                guard let id = iterator.next() else { return }
                inFlight += 1
                group.addTask { try await self.fetchDraftSummary(id: id, token: token) }
            }
            for _ in 0..<maxConcurrent { addNext() }
            while inFlight > 0 {
                if let result = try await group.next() {
                    inFlight -= 1
                    if let result { items.append(result) }
                    addNext()
                }
            }
        }
        return items
    }

    private func fetchDraftSummary(id: String, token: String) async throws -> DraftItem? {
        var comps = URLComponents(string: "https://gmail.googleapis.com/gmail/v1/users/me/drafts/\(id)")!
        comps.queryItems = [
            URLQueryItem(name: "format", value: "metadata"),
            URLQueryItem(name: "fields", value: "id,message(internalDate,payload/headers)")
        ]
        let data = try await get(comps.url!, token: token)
        guard let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let message = json["message"] as? [String: Any]
        else { return nil }

        let headers = (message["payload"] as? [String: Any])?["headers"] as? [[String: Any]] ?? []
        let subject = header(headers, "Subject")
        let toRaw = header(headers, "To") ?? ""
        let recipients = toRaw
            .split(separator: ",")
            .map { AttentionClassifier.parseSender(String($0)).email }
            .filter { !$0.isEmpty }
        let date = internalDate(message["internalDate"] as? String)

        return DraftItem(id: id, subject: subject, toRecipients: recipients, date: date)
    }

    // MARK: - Drive: recent files

    func fetchRecentDriveFiles(limit: Int = 15) async throws -> [DriveFile] {
        let token = try await GoogleOAuthService.shared.validAccessToken()

        var comps = URLComponents(string: "https://www.googleapis.com/drive/v3/files")!
        comps.queryItems = [
            URLQueryItem(name: "pageSize", value: String(limit)),
            URLQueryItem(name: "orderBy", value: "modifiedTime desc"),
            URLQueryItem(name: "fields", value: "files(id,name,modifiedTime,mimeType,webViewLink)"),
            URLQueryItem(name: "q", value: "trashed = false")
        ]
        let data = try await get(comps.url!, token: token)
        guard let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let files = json["files"] as? [[String: Any]]
        else { return [] }

        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        let fallbackFormatter = ISO8601DateFormatter()

        return files.compactMap { f in
            guard let id = f["id"] as? String, let name = f["name"] as? String else { return nil }
            let modifiedRaw = f["modifiedTime"] as? String
            let modified = modifiedRaw.flatMap { formatter.date(from: $0) ?? fallbackFormatter.date(from: $0) }
            let link = (f["webViewLink"] as? String).flatMap(URL.init)
            return DriveFile(id: id, title: name, modifiedTime: modified, mimeType: f["mimeType"] as? String, viewURL: link)
        }
    }

    // MARK: - Shared HTTP

    private func get(_ url: URL, token: String) async throws -> Data {
        var req = URLRequest(url: url)
        req.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        let (data, response) = try await session.data(for: req)
        guard let http = response as? HTTPURLResponse else { throw AttentionServiceError.malformedResponse }
        guard (200..<300).contains(http.statusCode) else {
            let body = String(data: data, encoding: .utf8) ?? ""
            throw AttentionServiceError.httpError(http.statusCode, body)
        }
        return data
    }

    private func header(_ headers: [[String: Any]], _ name: String) -> String? {
        headers.first { ($0["name"] as? String)?.caseInsensitiveCompare(name) == .orderedSame }?["value"] as? String
    }

    private func internalDate(_ raw: String?) -> Date? {
        guard let raw, let millis = Double(raw) else { return nil }
        return Date(timeIntervalSince1970: millis / 1000)
    }

    private func decodeHTMLEntities(_ s: String) -> String {
        guard s.contains("&") else { return s }
        return s
            .replacingOccurrences(of: "&amp;", with: "&")
            .replacingOccurrences(of: "&lt;", with: "<")
            .replacingOccurrences(of: "&gt;", with: ">")
            .replacingOccurrences(of: "&quot;", with: "\"")
            .replacingOccurrences(of: "&#39;", with: "'")
    }
}
