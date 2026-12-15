import Foundation

// =============================================================================
//  MemoryStore.swift
//  ---------------------------------------------------------------------------
//  Everything about ~/CLU-memory.md in one place: parsing, keyword retrieval,
//  appending, and the entry count shown in Settings. (Parsing used to be
//  duplicated between ChatViewModel and the Settings view.)
//
//  Retrieval is deliberately simple and unchanged in behaviour: split into
//  entries, score each by how many distinct query tokens it contains, inject
//  the top 10. No embeddings.
// =============================================================================

enum MemoryStore {

    static var path: String {
        if DemoMode.isOn {
            return SessionStore.directory.appendingPathComponent("memory-demo.md").path
        }
        return NSString(string: "~/CLU-memory.md").expandingTildeInPath
    }

    /// Demo mode gets its own sample memory file.
    static func seedDemoIfNeeded() {
        guard DemoMode.isOn, !exists else { return }
        try? FileManager.default.createDirectory(at: SessionStore.directory, withIntermediateDirectories: true,
                                                 attributes: [.posixPermissions: 0o700])
        try? DemoMode.sampleMemory.write(toFile: path, atomically: true, encoding: .utf8)
        restrictPermissions()
    }

    static let starterContent = "# CLU Memory\nSeparate entries with ---\n"

    static var exists: Bool {
        FileManager.default.fileExists(atPath: path)
    }

    static func readRaw() -> String? {
        guard let raw = try? String(contentsOfFile: path, encoding: .utf8), !raw.isEmpty else { return nil }
        return raw
    }

    /// Entries are separated by `---` lines or blank lines; fragments of 10
    /// characters or fewer are ignored.
    static func entries(from raw: String) -> [String] {
        raw.components(separatedBy: "\n---\n")
            .flatMap { $0.components(separatedBy: "\n\n") }
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { $0.count > 10 }
    }

    static func entryCount() -> Int {
        loadUserEntries().count
    }

    // MARK: Managing entries (Settings > Memory)

    /// The file's own title block, which isn't a memory.
    static func isHeader(_ entry: String) -> Bool {
        let lower = entry.lowercased()
        // "# C.L.U. Memory" is the title used before the app was renamed CLU.
        return lower.hasPrefix("# clu memory") || lower.hasPrefix("# c.l.u. memory")
    }

    static func userEntries(from raw: String) -> [String] {
        entries(from: raw).filter { !isHeader($0) }
    }

    static func loadUserEntries() -> [String] {
        guard let raw = readRaw() else { return [] }
        return userEntries(from: raw)
    }

    /// Shortest entry the parser keeps.
    static let minimumEntryLength = 11

    /// Blank lines and `---` lines inside an entry would split it on the next
    /// read, so they're folded away before saving.
    static func tidy(_ entry: String) -> String {
        entry.components(separatedBy: .newlines)
            .filter { line in
                let t = line.trimmingCharacters(in: .whitespaces)
                return !t.isEmpty && t.range(of: "^-{3,}$", options: .regularExpression) == nil
            }
            .joined(separator: "\n")
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    static func serialize(_ entries: [String]) -> String {
        let kept = entries.map(tidy).filter { $0.count >= minimumEntryLength }
        guard !kept.isEmpty else { return starterContent }
        return "# CLU Memory\n\n---\n\n" + kept.joined(separator: "\n\n---\n\n") + "\n"
    }

    /// Where the file is copied before the first rewrite from the manager.
    static var backupURL: URL {
        SessionStore.directory.appendingPathComponent(DemoMode.isOn ? "memory-backup-demo.md" : "memory-backup.md")
    }

    /// Replaces the whole file. The first rewrite keeps a copy of the
    /// original, since hand-written formatting is normalised.
    static func save(entries: [String]) throws {
        if exists, !FileManager.default.fileExists(atPath: backupURL.path), let raw = readRaw() {
            try PrivateFile.write(raw, to: backupURL)
        }
        try PrivateFile.write(serialize(entries), to: URL(fileURLWithPath: path))
    }

    private static let stopWords: Set<String> = [
        "the","a","an","is","it","to","of","and","or","in","on","for","with",
        "my","i","me","what","how","can","do","did","does","was","are","be",
        "have","has","this","that","these","those","will","would","could",
        "should","please","tell","help","just","get","use","make","need"
    ]

    static func queryTokens(_ query: String) -> [String] {
        var seen = Set<String>()
        return query
            .lowercased()
            .components(separatedBy: CharacterSet.alphanumerics.inverted)
            .filter { $0.count > 2 && !stopWords.contains($0) }
            .filter { seen.insert($0).inserted }
    }

    /// Top-`limit` entries by keyword overlap, joined for the system prompt.
    /// Falls back to the first `fallback` entries when nothing matches.
    static func relevantContext(for query: String, limit: Int = 10, fallback: Int = 5) -> String {
        guard let raw = readRaw() else { return "" }
        let all = userEntries(from: raw)
        guard !all.isEmpty else { return "" }
        return rank(entries: all, query: query, limit: limit, fallback: fallback)
    }

    /// Pure ranking step, separated out so it can be unit-tested.
    static func rank(entries all: [String], query: String, limit: Int, fallback: Int) -> String {
        let tokens = queryTokens(query)
        guard !tokens.isEmpty else {
            return all.prefix(fallback).joined(separator: "\n\n")
        }

        let scored = all.enumerated().map { pair -> (index: Int, text: String, score: Int) in
            let lower = pair.element.lowercased()
            let score = tokens.reduce(0) { $0 + (lower.contains($1) ? 1 : 0) }
            return (pair.offset, pair.element, score)
        }

        // Highest score first; ties keep file order so results are stable.
        let top = scored
            .filter { $0.score > 0 }
            .sorted { $0.score != $1.score ? $0.score > $1.score : $0.index < $1.index }
            .prefix(limit)
            .map { $0.text }

        return top.isEmpty ? all.prefix(fallback).joined(separator: "\n\n") : top.joined(separator: "\n\n")
    }

    /// Memory is personal: keep the file readable by this user only.
    private static func restrictPermissions() {
        try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: path)
    }

    /// Creates the file with starter content if it doesn't exist yet.
    static func ensureExists() {
        guard !exists else { return }
        try? starterContent.write(toFile: path, atomically: true, encoding: .utf8)
        restrictPermissions()
    }

    /// Appends a new `---`-separated entry.
    static func append(_ content: String) {
        let trimmed = content.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        let entry = "\n\n---\n\n\(trimmed)"

        if exists, let handle = FileHandle(forWritingAtPath: path) {
            defer { try? handle.close() }
            do {
                try handle.seekToEnd()
                try handle.write(contentsOf: Data(entry.utf8))
                restrictPermissions()   // also tightens files created before 2.1
            } catch {
                // Fall through silently — the button shows "saved" optimistically.
            }
        } else {
            let fresh = "# CLU Memory" + entry
            try? fresh.write(toFile: path, atomically: true, encoding: .utf8)
            restrictPermissions()
        }
    }
}
