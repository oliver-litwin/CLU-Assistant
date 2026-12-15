import Foundation

// =============================================================================
//  SessionStore.swift
//  ---------------------------------------------------------------------------
//  Persistence for chat sessions (UserDefaults "clu.sessions", JSON) plus the
//  ChatMessage <-> [String: String] mapping.
//
//  Format is backward compatible with every existing save. New in the rebuild:
//    • "ts" key per message so timestamps survive a reload (previously every
//      message in a reopened chat showed the time you opened it),
//    • retention never evicts pinned chats.
// =============================================================================

enum SessionStore {
    static let key = "clu.sessions"
    static let legacyKey = "clu.chatHistory"
    /// Unpinned chats kept on disk. Pinned chats are never evicted.
    static let maxUnpinnedSessions = 50

    // MARK: Storage location
    //
    // Chats live in ~/Library/Application Support/CLU/sessions.json, readable by
    // this user only (file 0600, folder 0700). They used to be one large value
    // in UserDefaults, which is meant for small settings and loads entirely
    // into memory at launch. The old value is migrated on first save and then
    // removed, but only once the new file has been written and read back.

    static var directory: URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        return base.appendingPathComponent("CLU", isDirectory: true)
    }

    static var fileURL: URL {
        directory.appendingPathComponent(DemoMode.isOn ? "sessions-demo.json" : "sessions.json")
    }

    private static func ensureDirectory() throws {
        let fm = FileManager.default
        if !fm.fileExists(atPath: directory.path) {
            try fm.createDirectory(at: directory, withIntermediateDirectories: true,
                                   attributes: [.posixPermissions: 0o700])
        }
    }

    // MARK: Load / save

    /// Set when chats can't be saved because the encryption key is out of
    /// reach. Shown in Settings; chats stay in memory meanwhile.
    nonisolated(unsafe) static var saveProblem: String?

    private static var asidePrefix: String { DemoMode.isOn ? "sessions-demo.unreadable-" : "sessions.unreadable-" }

    /// Plain or encrypted JSON → sessions, or nil if it can't be read (yet).
    static func decode(_ data: Data) -> [SavedSession]? {
        var json = data
        if AtRestCrypto.isEncrypted(data) {
            guard let key = try? AtRestCrypto.existingKey(),
                  let opened = try? AtRestCrypto.open(data, key: key) else { return nil }
            json = opened
        }
        return try? JSONDecoder().decode([SavedSession].self, from: json)
    }

    static func load() -> [SavedSession] {
        let fm = FileManager.default
        if fm.fileExists(atPath: fileURL.path) {
            if let data = try? Data(contentsOf: fileURL), let loaded = decode(data) {
                return loaded.sorted { $0.date > $1.date }
            }
            // Unreadable file (damaged, or its key is out of reach): set it
            // aside rather than overwrite it on the next save.
            let stamp = Int(Date().timeIntervalSince1970)
            let aside = directory.appendingPathComponent("\(asidePrefix)\(stamp).json")
            try? fm.moveItem(at: fileURL, to: aside)
        } else if let restored = restoreSetAside() {
            return restored
        }
        // Demo mode starts from sample chats and never reads real ones.
        if DemoMode.isOn { return DemoMode.sampleSessions() }
        // Legacy location (before December 2026).
        guard let data = UserDefaults.standard.data(forKey: key),
              let loaded = try? JSONDecoder().decode([SavedSession].self, from: data)
        else { return [] }
        return loaded.sorted { $0.date > $1.date }
    }

    static func save(_ sessions: [SavedSession]) {
        guard let json = try? JSONEncoder().encode(sessions) else { return }
        do {
            try ensureDirectory()
            var data = json
            if AtRestCrypto.isEnabled {
                data = try AtRestCrypto.seal(json, key: try AtRestCrypto.loadOrCreateKey())
            }
            try PrivateFile.write(data, to: fileURL)
            saveProblem = nil
            // Only drop the legacy copy once the new file reads back intact.
            if !DemoMode.isOn, UserDefaults.standard.object(forKey: key) != nil,
               let check = try? Data(contentsOf: fileURL), decode(check) != nil {
                UserDefaults.standard.removeObject(forKey: key)
            }
        } catch let error as AtRestCrypto.KeyError {
            // Never fall back to a plain copy when encryption is on.
            saveProblem = error.message
        } catch {
            // Disk problem: keep the chats somewhere rather than lose them.
            if !DemoMode.isOn && !AtRestCrypto.isEnabled { UserDefaults.standard.set(json, forKey: key) }
        }
    }

    /// When the main file is missing, the newest set-aside file that can now
    /// be read (say the Keychain allowed access again) is put back.
    private static func restoreSetAside() -> [SavedSession]? {
        let fm = FileManager.default
        guard let names = try? fm.contentsOfDirectory(atPath: directory.path) else { return nil }
        for name in names.filter({ $0.hasPrefix(asidePrefix) }).sorted(by: >) {
            let url = directory.appendingPathComponent(name)
            guard let data = try? Data(contentsOf: url), let sessions = decode(data) else { continue }
            let restoredName = name.replacingOccurrences(of: ".unreadable-", with: ".restored-")
            try? fm.moveItem(at: url, to: directory.appendingPathComponent(restoredName))
            save(sessions)
            return sessions.sorted { $0.date > $1.date }
        }
        return nil
    }

    static func clear() {
        try? FileManager.default.removeItem(at: fileURL)
        if !DemoMode.isOn { UserDefaults.standard.removeObject(forKey: key) }
    }

    /// Newest first; keeps every pinned chat plus the newest
    /// `maxUnpinnedSessions` unpinned ones.
    static func applyRetention(_ sessions: [SavedSession]) -> [SavedSession] {
        let sorted = sessions.sorted { $0.date > $1.date }
        var unpinnedKept = 0
        return sorted.filter { session in
            if session.isPinned { return true }
            unpinnedKept += 1
            return unpinnedKept <= maxUnpinnedSessions
        }
    }

    // MARK: Message mapping

    static func serialize(_ messages: [ChatMessage]) -> [[String: String]] {
        messages.map { msg in
            var d: [String: String] = [
                "role": msg.role.rawValue,
                "content": msg.content,
                "bookmarked": msg.isBookmarked ? "1" : "0",
                "ts": String(msg.timestamp.timeIntervalSince1970)
            ]
            if let r = msg.rating { d["rating"] = r ? "1" : "0" }
            return d
        }
    }

    static func deserialize(_ dicts: [[String: String]], fallbackDate: Date) -> [ChatMessage] {
        dicts.compactMap { d in
            guard let r = d["role"], let c = d["content"],
                  let role = ChatMessage.Role(rawValue: r) else { return nil }
            let rating: Bool? = d["rating"] == "1" ? true : (d["rating"] == "0" ? false : nil)
            let timestamp = d["ts"].flatMap { Double($0) }.map { Date(timeIntervalSince1970: $0) } ?? fallbackDate
            return ChatMessage(role: role,
                               content: c,
                               isBookmarked: d["bookmarked"] == "1",
                               rating: rating,
                               timestamp: timestamp)
        }
    }

    /// The persisted messages minus per-message timestamps — used to tell a
    /// real edit apart from a format upgrade.
    static func contentSignature(_ dicts: [[String: String]]) -> [[String: String]] {
        dicts.map { $0.filter { $0.key != "ts" } }
    }

    /// Default sidebar title: the first user message, trimmed to 45 chars.
    static func defaultTitle(for messages: [ChatMessage]) -> String {
        guard let first = messages.first(where: { $0.role == .user }) else { return "New chat" }
        let line = first.content
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .split(separator: "\n").first.map(String.init) ?? ""
        let title = String(line.prefix(45))
        return title.isEmpty ? "New chat" : title
    }

    // MARK: Legacy migration

    /// One-time import of the pre-sessions single-chat history.
    static func migrateLegacyHistory() -> SavedSession? {
        guard let data = UserDefaults.standard.data(forKey: legacyKey),
              let arr = (try? JSONSerialization.jsonObject(with: data)) as? [[String: String]],
              !arr.isEmpty
        else { return nil }

        let title = arr.first(where: { $0["role"] == "user" })?["content"]
            .map { String($0.prefix(45)) } ?? "Previous chat"

        return SavedSession(id: UUID().uuidString,
                            title: title,
                            messages: arr,
                            date: Date().timeIntervalSince1970)
    }
}
