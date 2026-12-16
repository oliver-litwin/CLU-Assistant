import Foundation

// =============================================================================
//  LocalTools.swift
//  ---------------------------------------------------------------------------
//  Read-only tools the model can call through Ollama tool calling, so it can
//  look things up on this Mac without the person running code:
//
//    list_directory · read_file · search_files · system_info
//
//  Nothing here writes, deletes, runs programs of the model's choosing or
//  touches the network. Paths must be inside the home folder, and places
//  that hold keys, passwords, mail or messages are refused. Tools are only
//  offered on trusted turns: never when web pages, selected text or document
//  passages are in the prompt.
// =============================================================================

enum LocalTools {

    static let enabledKey = "clu.tools.enabled"
    static let maxRounds = 4
    static let maxResultChars = 8000
    static let maxTotalChars = 16000

    // MARK: Schemas (Ollama / OpenAI function format)

    /// Built once and never mutated.
    nonisolated(unsafe) static let schemas: [[String: Any]] = [
        function("list_directory",
                 "List the files and folders in a folder on the user's Mac. Use ~ for the home folder.",
                 ["path": ["type": "string", "description": "Folder path, e.g. ~/Documents"]],
                 required: ["path"]),
        function("read_file",
                 "Read a text, code, PDF or Word file on the user's Mac. Long files are cut off.",
                 ["path": ["type": "string", "description": "File path, e.g. ~/Documents/notes.md"]],
                 required: ["path"]),
        function("search_files",
                 "Search the user's files with Spotlight, by name or contents. Returns matching paths.",
                 ["query": ["type": "string", "description": "Words to search for"],
                  "folder": ["type": "string", "description": "Optional folder to search in. Defaults to the home folder."]],
                 required: ["query"]),
        function("system_info",
                 "Get facts about this Mac: macOS version, chip, memory, free disk space, uptime.",
                 [:], required: [])
    ]

    private static func function(_ name: String, _ description: String,
                                 _ properties: [String: [String: String]], required: [String]) -> [String: Any] {
        ["type": "function",
         "function": ["name": name,
                      "description": description,
                      "parameters": ["type": "object", "properties": properties, "required": required]]]
    }

    // MARK: Running a call

    struct Result: Sendable {
        /// One line for the chat, e.g. "Read ~/Documents/notes.md".
        let activity: String
        /// What the model gets back.
        let output: String
    }

    static func run(name: String, arguments: [String: Any]) async -> Result {
        let result = await perform(name: name, arguments: arguments)
        // The model's reads are part of the record too.
        let target = (arguments["path"] as? String) ?? (arguments["folder"] as? String) ?? (arguments["query"] as? String) ?? ""
        let refused = result.output.hasPrefix("Refused") || result.output.hasPrefix("Error")
        ActionLog.shared.append(event: "tool-read", action: name, scope: target.isEmpty ? [] : [String(target.prefix(300))],
                                outcome: refused ? "refused" : "read", detail: result.activity)
        return result
    }

    private static func perform(name: String, arguments: [String: Any]) async -> Result {
        let path = arguments["path"] as? String ?? ""
        switch name {
        case "list_directory":
            return listDirectory(path)
        case "read_file":
            return readFile(path)
        case "search_files":
            return await searchFiles(query: arguments["query"] as? String ?? "",
                                     folder: arguments["folder"] as? String)
        case "system_info":
            return Result(activity: "Checked this Mac\u{2019}s system info", output: systemInfo())
        default:
            return Result(activity: "Tried an unknown tool (\(name.prefix(40)))",
                          output: "Error: there is no tool called \(name).")
        }
    }

    // MARK: Path policy

    enum PathCheck: Equatable {
        case allowed(URL)
        case refused(String)
    }

    static var home: URL {
        URL(fileURLWithPath: NSHomeDirectory()).standardizedFileURL.resolvingSymlinksInPath()
    }

    /// Places inside the home folder that are never read or listed.
    static let blockedPrefixes = [
        "Library/Keychains", "Library/Cookies", "Library/Mail", "Library/Messages",
        "Library/Safari", "Library/Accounts", "Library/Group Containers",
        "Library/Containers/com.apple.mail", "Library/Application Support/CLU",
        "Library/Application Support/Google/Chrome", "Library/Application Support/Firefox",
        "Library/Application Support/AddressBook", "Library/Calendars", "Library/IdentityServices"
    ]

    static func check(_ raw: String) -> PathCheck {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return .refused("No path was given.") }
        let expanded = (trimmed as NSString).expandingTildeInPath
        let url = (expanded.hasPrefix("/") ? URL(fileURLWithPath: expanded)
                                           : home.appendingPathComponent(expanded))
            .standardizedFileURL.resolvingSymlinksInPath()
        let homePath = home.path
        guard url.path == homePath || url.path.hasPrefix(homePath + "/") else {
            return .refused("Only files inside the home folder can be read.")
        }
        let relative = url.path == homePath ? "" : String(url.path.dropFirst(homePath.count + 1))
        if relative.split(separator: "/").contains(where: { $0.hasPrefix(".") }) {
            return .refused("Hidden files and folders can't be read; they often hold settings and keys.")
        }
        if blockedPrefixes.contains(where: { relative == $0 || relative.hasPrefix($0 + "/") }) {
            return .refused("That folder holds private app data (keys, mail, messages or browser data), so it can't be read.")
        }
        // The same places the command sandbox keeps closed (CLU's own logs,
        // shell profiles that often hold API keys, and so on).
        if CapabilityPath.protectionReason(for: .filesystem(path: url.path, access: .read)) != nil {
            return .refused("That place is protected, so CLU's tools can't read it.")
        }
        if !relative.isEmpty && DocumentLibrary.isSensitive(relative) {
            return .refused("That file looks like it holds keys or passwords, so it can't be read.")
        }
        return .allowed(url)
    }

    static func display(_ url: URL) -> String {
        let homePath = home.path
        if url.path == homePath { return "~" }
        return url.path.hasPrefix(homePath + "/") ? "~/" + url.path.dropFirst(homePath.count + 1) : url.path
    }

    // MARK: Tools

    static func listDirectory(_ path: String) -> Result {
        guard case .allowed(let url) = check(path.isEmpty ? "~" : path) else {
            return refusal("list", path, check(path.isEmpty ? "~" : path))
        }
        let shown = display(url)
        let fm = FileManager.default
        guard let items = try? fm.contentsOfDirectory(at: url, includingPropertiesForKeys: [.isDirectoryKey, .fileSizeKey],
                                                      options: [.skipsHiddenFiles]) else {
            return Result(activity: "Couldn\u{2019}t open \(shown)",
                          output: "Error: \(shown) doesn't exist, isn't a folder, or CLU hasn't been given access to it.")
        }
        let sorted = items.sorted { $0.lastPathComponent.localizedStandardCompare($1.lastPathComponent) == .orderedAscending }
        var lines: [String] = []
        for item in sorted.prefix(200) {
            let values = try? item.resourceValues(forKeys: [.isDirectoryKey, .fileSizeKey])
            if values?.isDirectory == true {
                lines.append(item.lastPathComponent + "/")
            } else {
                lines.append("\(item.lastPathComponent) (\(byteString(values?.fileSize ?? 0)))")
            }
        }
        if sorted.count > 200 { lines.append("\u{2026} and \(sorted.count - 200) more") }
        let body = lines.isEmpty ? "(empty folder)" : lines.joined(separator: "\n")
        return Result(activity: "Looked in \(shown)", output: clip("Contents of \(shown):\n" + body))
    }

    static func readFile(_ path: String) -> Result {
        let verdict = check(path)
        guard case .allowed(let url) = verdict else { return refusal("read", path, verdict) }
        let shown = display(url)
        var isDir: ObjCBool = false
        guard FileManager.default.fileExists(atPath: url.path, isDirectory: &isDir) else {
            return Result(activity: "Couldn\u{2019}t find \(shown)", output: "Error: \(shown) doesn't exist.")
        }
        if isDir.boolValue { return listDirectory(path) }
        let size = (try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0
        guard let text = DocumentLibrary.extractText(from: url, size: size),
              !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            return Result(activity: "Couldn\u{2019}t read \(shown)",
                          output: "Error: \(shown) isn't a text, PDF or Word file CLU can read, or it's too large.")
        }
        return Result(activity: "Read \(shown)", output: clip("Contents of \(shown):\n" + text))
    }

    static func searchFiles(query: String, folder: String?) async -> Result {
        let q = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !q.isEmpty else { return Result(activity: "Searched for nothing", output: "Error: no search words.") }
        let verdict = check(folder ?? "~")
        guard case .allowed(let scope) = verdict else { return refusal("search", folder ?? "~", verdict) }
        // Arguments are passed straight to mdfind, never through a shell.
        let outcome = await ProcessRunner.run(executable: "/usr/bin/mdfind",
                                              arguments: ["-onlyin", scope.path, String(q.prefix(200))],
                                              timeout: 15)
        let hits = outcome.stdout.split(separator: "\n").map(String.init)
            .filter { if case .allowed = check($0) { return true } else { return false } }
        let shown = hits.prefix(40).map { display(URL(fileURLWithPath: $0)) }
        var body = shown.isEmpty ? "No files found." : shown.joined(separator: "\n")
        if hits.count > 40 { body += "\n\u{2026} and \(hits.count - 40) more" }
        return Result(activity: "Searched \(display(scope)) for \u{201C}\(q.prefix(60))\u{201D}",
                      output: clip("Spotlight results for \u{201C}\(q)\u{201D} in \(display(scope)):\n" + body))
    }

    static func systemInfo() -> String {
        let info = ProcessInfo.processInfo
        let v = info.operatingSystemVersion
        var lines = [
            "macOS \(v.majorVersion).\(v.minorVersion).\(v.patchVersion)",
            "Memory: \(info.physicalMemory / 1_073_741_824) GB",
            "Processor cores: \(info.processorCount)",
            "Uptime: \(Int(info.systemUptime / 3600)) hours"
        ]
        var size = 0
        sysctlbyname("machdep.cpu.brand_string", nil, &size, nil, 0)
        if size > 0 {
            var chars = [CChar](repeating: 0, count: size)
            sysctlbyname("machdep.cpu.brand_string", &chars, &size, nil, 0)
            let bytes = chars.prefix { $0 != 0 }.map { UInt8(bitPattern: $0) }
            lines.insert("Chip: \(String(decoding: bytes, as: UTF8.self))", at: 1)
        }
        if let values = try? home.resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey, .volumeTotalCapacityKey]),
           let free = values.volumeAvailableCapacityForImportantUsage, let total = values.volumeTotalCapacity {
            lines.append("Disk: \(byteString(Int(free))) free of \(byteString(total))")
        }
        return lines.joined(separator: "\n")
    }

    // MARK: Helpers

    private static func refusal(_ verb: String, _ path: String, _ verdict: PathCheck) -> Result {
        let reason: String
        if case .refused(let why) = verdict { reason = why } else { reason = "Not allowed." }
        return Result(activity: "Wasn\u{2019}t allowed to \(verb) \(path.prefix(80))", output: "Refused: \(reason)")
    }

    static func clip(_ text: String) -> String {
        text.count > maxResultChars ? String(text.prefix(maxResultChars)) + "\n\u{2026} (cut off)" : text
    }

    static func byteString(_ bytes: Int) -> String {
        ByteCountFormatter.string(fromByteCount: Int64(bytes), countStyle: .file)
    }
}
