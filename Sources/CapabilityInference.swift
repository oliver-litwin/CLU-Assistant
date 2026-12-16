import Foundation

// =============================================================================
//  CapabilityInference.swift
//  ---------------------------------------------------------------------------
//  Works out what an action needs before it runs, so the approval sheet can
//  say so in plain language. This is a declaration, not the enforcement: the
//  sandbox only allows what was declared and granted, so anything the reading
//  below misses is blocked at run time and re-prompted, never silently allowed.
// =============================================================================

struct InferenceContext: Sendable {
    /// Working folder when the action doesn't `cd` anywhere: the attached
    /// folder, or the task's temporary workspace.
    var defaultWorkingDirectory: String
    /// The task's temporary workspace (shown as such on the sheet).
    var workspace: String
}

enum CapabilityInference {

    static func infer(_ action: DispatchAction, context: InferenceContext) -> CapabilityRequest {
        var request: CapabilityRequest
        switch action {
        case .shell(let command):
            request = shell(command, context: context)
        case .python(let source):
            request = script(source, context: context, writeMarkers: pythonWriteMarkers)
        case .javascript(let source):
            request = script(source, context: context, writeMarkers: jsWriteMarkers)
        case .appleScript(let source):
            request = appleScript(source, context: context)
        case .typeText, .click:
            request = CapabilityRequest(capabilities: [.appleScript(app: .systemEvents)], perActionOnly: true)
        }
        // Anything touching a protected place is refused outright.
        for capability in request.sorted {
            if let reason = CapabilityPath.protectionReason(for: capability), !request.blocked.contains(reason) {
                request.blocked.append(reason)
            }
        }
        for case .appleScript(let app) in request.capabilities where app.bundleID == nil {
            request.blocked.append("There's no app called \u{201C}\(app.name)\u{201D} on this Mac.")
        }
        return request
    }

    // MARK: Shell

    /// Commands that open connections CLU can't limit to named hosts.
    static let rawNetworkTools: Set<String> = ["ssh", "scp", "sftp", "nc", "ncat", "netcat", "telnet", "ftp", "socat", "mosh"]

    /// Commands that change the files they're given (all path arguments).
    static let writeCommands: Set<String> = ["touch", "mkdir", "rm", "rmdir", "mv", "chmod", "chown", "chgrp",
                                             "truncate", "tee", "shred", "unlink", "xattr", "setfile"]
    /// Commands whose last path argument is written and the rest read.
    static let copyCommands: Set<String> = ["cp", "ln", "install", "rsync", "ditto"]
    /// Wrappers to look through: `sudo x`, `env A=1 x`, `time x`.
    static let wrappers: Set<String> = ["sudo", "env", "time", "nohup", "nice", "command", "exec", "caffeinate"]

    static func shell(_ command: String, context: InferenceContext, depth: Int = 0) -> CapabilityRequest {
        var caps = Set<Capability>()
        var blocked: [String] = []
        var cwd = context.defaultWorkingDirectory
        var shellDir: String? = nil

        let statements = ShellLexer.statements(command)
        for (index, words) in statements.enumerated() {
            var words = words
            // Leading VAR=value assignments and wrappers.
            while let first = words.first,
                  (first.contains("=") && !first.hasPrefix("-") && !first.hasPrefix("/")) || wrappers.contains(baseName(first)) {
                words.removeFirst()
                while let flag = words.first, flag.hasPrefix("-") { words.removeFirst() }
            }
            guard let rawName = words.first else { continue }
            let name = baseName(rawName)
            let args = Array(words.dropFirst())

            if name == "cd" {
                let target = args.first.map { CapabilityPath.normalize($0, relativeTo: cwd) } ?? CapabilityPath.home
                if index == 0 && shellDir == nil { shellDir = target } else {
                    caps.insert(.filesystem(path: target, access: .read))
                }
                cwd = target
                continue
            }

            if rawNetworkTools.contains(name) {
                blocked.append("\(name) opens network connections CLU can't limit to named hosts, so it can't run. Use an https:// address instead.")
            }
            if name == "open" {
                blocked.append("Commands can't open apps or files in other apps. Ask CLU to do it with AppleScript instead, which asks to control that app.")
            }

            // Nested commands: bash -c "…", eval "…", osascript -e "…".
            if ["bash", "sh", "zsh", "dash", "ksh"].contains(name), let i = args.firstIndex(of: "-c"), i + 1 < args.count, depth < 3 {
                let inner = shell(args[i + 1], context: InferenceContext(defaultWorkingDirectory: cwd, workspace: context.workspace), depth: depth + 1)
                caps.formUnion(inner.capabilities); blocked += inner.blocked
            }
            if name == "eval", depth < 3 {
                let inner = shell(args.joined(separator: " "), context: InferenceContext(defaultWorkingDirectory: cwd, workspace: context.workspace), depth: depth + 1)
                caps.formUnion(inner.capabilities); blocked += inner.blocked
            }
            if name == "osascript" {
                var i = 0
                while i < args.count {
                    if args[i] == "-e", i + 1 < args.count {
                        let inner = appleScript(args[i + 1], context: context, depth: depth + 1)
                        caps.formUnion(inner.capabilities.filter { if case .shell = $0 { return false }; return true })
                        blocked += inner.blocked
                        i += 2
                    } else { i += 1 }
                }
            }

            // Network: package managers and download tools.
            for host in packageHosts(name: name, args: args) { caps.insert(.network(host: host)) }
            if ["curl", "wget", "http", "https"].contains(name) {
                for arg in args where !arg.hasPrefix("-") && !arg.contains("://") {
                    if let host = bareHost(arg) { caps.insert(.network(host: host)) }
                }
            }
            for cache in packageCaches(name: name, args: args) { caps.insert(.filesystem(path: cache, access: .readWrite)) }

            // Files: redirections and path arguments.
            var pathArgs: [(String, FileAccess)] = []
            var i = 0
            let outputFlags: Set<String> = ["-o", "--output", "-O", "--output-document", "-P", "--directory-prefix", "-C", "-d", "--target-directory"]
            let positional = args.filter { !$0.hasPrefix("-") && !ShellLexer.redirections.contains($0) }
            while i < args.count {
                let arg = args[i]
                if ShellLexer.redirections.contains(arg), i + 1 < args.count {
                    pathArgs.append((args[i + 1], arg == "<" ? .read : .readWrite))
                    i += 2; continue
                }
                if outputFlags.contains(arg), i + 1 < args.count, !args[i + 1].hasPrefix("-"), !args[i + 1].contains("://"),
                   looksLikePath(args[i + 1]) || ["curl", "wget"].contains(name) {
                    pathArgs.append((args[i + 1], .readWrite))
                    i += 2; continue
                }
                var candidate = arg
                if let eq = arg.firstIndex(of: "="), arg.hasPrefix("-") || ["of", "if"].contains(String(arg[..<eq])) {
                    candidate = String(arg[arg.index(after: eq)...])
                }
                if looksLikePath(candidate) {
                    var access: FileAccess = .read
                    if writeCommands.contains(name) { access = .readWrite }
                    if copyCommands.contains(name), candidate == positional.last { access = .readWrite }
                    if arg.hasPrefix("of=") { access = .readWrite }
                    if name == "sed", args.contains(where: { $0.hasPrefix("-i") }) { access = .readWrite }
                    if name == "git", args.first == "clone", candidate == positional.last, positional.count >= 3 { access = .readWrite }
                    pathArgs.append((candidate, access))
                }
                i += 1
            }
            for (raw, access) in pathArgs {
                if raw == "/dev/null" || raw.hasPrefix("/dev/fd/") || raw.hasPrefix("&") { continue }
                if let capability = fileCapability(raw, access: access, cwd: cwd) { caps.insert(capability) }
            }
        }

        // Any URL anywhere (curl https://…, git clone https://…, python fetches…).
        for host in urlHosts(in: command) { caps.insert(.network(host: host)) }
        if command.range(of: "\\bgit@[A-Za-z0-9.-]+:", options: .regularExpression) != nil {
            blocked.append("Git over SSH can't run inside the sandbox. Use the repository's https:// address instead.")
        }

        caps.insert(.shell(workingDirectory: shellDir ?? context.defaultWorkingDirectory))
        return CapabilityRequest(capabilities: dropCovered(caps), blocked: unique(blocked))
    }

    // MARK: Python and JavaScript

    static let pythonWriteMarkers = ["open(", "write_text", "write_bytes", "mkdir", "makedirs", "remove(", "unlink",
                                     "rmtree", "rename", "replace(", "shutil.copy", "shutil.move", "touch(", "savefig",
                                     "to_csv", "to_excel", ".save("]
    static let jsWriteMarkers = ["writefile", "appendfile", "mkdir", "rmsync", "rm(", "unlink", "rename", "copyfile",
                                 "createwritestream", "cp("]

    static func script(_ source: String, context: InferenceContext, writeMarkers: [String]) -> CapabilityRequest {
        var caps = Set<Capability>()
        for line in source.components(separatedBy: .newlines) {
            let lower = line.lowercased()
            let writeCall = writeMarkers.filter { $0 != "open(" }.contains { lower.contains($0) }
            let writeOpen = lower.contains("open(")
                && lower.range(of: "['\"][rbt]*[wax+][rbt+]*['\"]", options: .regularExpression) != nil
            let writes = writeCall || writeOpen
            for literal in stringLiterals(in: line) where looksLikePath(literal) {
                if let capability = fileCapability(literal, access: writes ? .readWrite : .read, cwd: context.defaultWorkingDirectory) {
                    caps.insert(capability)
                }
            }
        }
        for host in urlHosts(in: source) { caps.insert(.network(host: host)) }
        caps.insert(.shell(workingDirectory: context.defaultWorkingDirectory))
        return CapabilityRequest(capabilities: dropCovered(caps))
    }

    // MARK: AppleScript

    static func appleScript(_ source: String, context: InferenceContext, depth: Int = 0) -> CapabilityRequest {
        var caps = Set<Capability>()
        var blocked: [String] = []
        let patterns = [
            "\\b(?:tell|using\\s+terms\\s+from)\\s+(?:application|app)\\s+id\\s+\"([^\"]+)\"",
            "\\b(?:application|app)\\s+id\\s+\"([^\"]+)\"",
            "\\b(?:tell|using\\s+terms\\s+from)\\s+(?:application|app)\\s+\"([^\"]+)\"",
            "\\b(?:application|app)\\s+\"([^\"]+)\""
        ]
        var targets = Set<String>()
        for pattern in patterns {
            for match in captures(pattern, in: source) { targets.insert(match) }
        }
        for target in targets { caps.insert(.appleScript(app: AppResolver.resolve(target))) }

        // do shell script "…" runs a shell under the same sandbox.
        for inner in captures("do\\s+shell\\s+script\\s+\"((?:[^\"\\\\]|\\\\.)*)\"", in: source) where depth < 3 {
            let command = inner.replacingOccurrences(of: "\\\"", with: "\"").replacingOccurrences(of: "\\\\", with: "\\")
            let nested = shell(command, context: context, depth: depth + 1)
            caps.formUnion(nested.capabilities); blocked += nested.blocked
        }
        if source.range(of: "do\\s+shell\\s+script", options: .regularExpression) != nil {
            caps.insert(.shell(workingDirectory: context.defaultWorkingDirectory))
        }

        // Files named in the script.
        let lower = source.lowercased()
        let writes = ["write ", "save ", "make new", "delete ", "move ", "duplicate ", "set eof", "open for access"]
            .contains { lower.contains($0) }
        for literal in stringLiterals(in: source) where looksLikePath(literal) && !literal.contains("://") {
            if let capability = fileCapability(literal, access: writes ? .readWrite : .read, cwd: context.defaultWorkingDirectory) {
                caps.insert(capability)
            }
        }
        for host in urlHosts(in: source) { caps.insert(.network(host: host)) }
        return CapabilityRequest(capabilities: dropCovered(caps), blocked: unique(blocked))
    }

    // MARK: Helpers

    static func unique(_ items: [String]) -> [String] {
        var seen = Set<String>()
        return items.filter { seen.insert($0).inserted }
    }

    static func baseName(_ word: String) -> String {
        (word as NSString).lastPathComponent.lowercased()
    }

    static func looksLikePath(_ s: String) -> Bool {
        guard !s.isEmpty, !s.contains("://"), !s.hasPrefix("-"), s.count < 1024 else { return false }
        if s.hasPrefix("/") || s.hasPrefix("~") || s.hasPrefix("./") || s.hasPrefix("../") || s == ".." { return true }
        // relative/sub/path (but not a bare file name, which stays in the working folder)
        return s.contains("/") && !s.contains(" ") && s.range(of: "^[A-Za-z0-9._@+-]+(/[A-Za-z0-9._@ +-]*)+$", options: .regularExpression) != nil
    }

    /// The folder-level capability for a path, or nil when no grant is needed
    /// (system files programs read anyway).
    static func fileCapability(_ raw: String, access: FileAccess, cwd: String) -> Capability? {
        let path = CapabilityPath.normalize(raw, relativeTo: cwd)
        if access == .read && CapabilityPath.isSystemReadable(path) { return nil }
        if path == "/dev/null" || path == "/dev/stdout" || path == "/dev/stderr" { return nil }
        var isDir: ObjCBool = false
        let exists = FileManager.default.fileExists(atPath: path, isDirectory: &isDir)
        // Folders are the unit of scope: a file's grant is its folder.
        let folder = exists && isDir.boolValue ? path : (path as NSString).deletingLastPathComponent
        // A protected file keeps its own path, so the refusal names it.
        if CapabilityPath.protectedReadWrite.contains(where: { CapabilityPath.isWithin(path, $0) })
            || (access == .readWrite && CapabilityPath.protectedWrite.contains(where: { CapabilityPath.isWithin(path, $0) })) {
            return .filesystem(path: path, access: access)
        }
        return .filesystem(path: folder.isEmpty ? "/" : folder, access: access)
    }

    /// Removes capabilities another one in the set already covers
    /// (a read of a folder you can already change, a path in the working folder).
    static func dropCovered(_ caps: Set<Capability>) -> Set<Capability> {
        caps.filter { candidate in
            !caps.contains { other in other != candidate && other.covers(candidate) && !(candidate.covers(other)) }
        }
    }

    static func urlHosts(in text: String) -> Set<String> {
        var hosts = Set<String>()
        for match in captures("(?i)\\b(?:https?|wss?)://(?:[^\\s/@\"'`]+@)?(\\[[0-9a-f:]+\\]|[a-z0-9.-]+)(:\\d+)?", in: text, groups: [1, 2]) {
            let host = HostPattern.normalize(match)
            if host.contains(".") || host.hasPrefix("[") || host.hasPrefix("localhost") { hosts.insert(host) }
        }
        return hosts
    }

    /// `curl example.com/x` → example.com
    static func bareHost(_ arg: String) -> String? {
        let host = String(arg.split(separator: "/").first ?? "")
        guard host.range(of: "^[A-Za-z0-9-]+(\\.[A-Za-z0-9-]+)+(:\\d+)?$", options: .regularExpression) != nil,
              !FileManager.default.fileExists(atPath: arg) else { return nil }
        return HostPattern.normalize(host)
    }

    static func packageHosts(name: String, args: [String]) -> [String] {
        let installs = args.contains { ["install", "i", "add", "update", "upgrade", "ci", "get", "fetch", "download"].contains($0) }
        switch name {
        case "pip", "pip3":
            return installs ? ["pypi.org", "files.pythonhosted.org"] : []
        case "python", "python3":
            return args.starts(with: ["-m", "pip"]) && installs ? ["pypi.org", "files.pythonhosted.org"] : []
        case "npm", "npx", "pnpm":
            return installs || name == "npx" ? ["registry.npmjs.org"] : []
        case "yarn":
            return ["registry.yarnpkg.com", "registry.npmjs.org"]
        case "brew":
            return installs ? ["formulae.brew.sh", "ghcr.io", "pkg-containers.githubusercontent.com"] : []
        case "gem":
            return installs ? ["rubygems.org", "index.rubygems.org"] : []
        case "cargo":
            return installs || args.first == "build" ? ["index.crates.io", "static.crates.io"] : []
        case "go":
            return installs || args.first == "mod" ? ["proxy.golang.org", "sum.golang.org"] : []
        default:
            return []
        }
    }

    static func packageCaches(name: String, args: [String]) -> [String] {
        let home = CapabilityPath.home
        switch name {
        case "npm", "npx", "pnpm", "yarn": return [home + "/.npm"]
        case "pip", "pip3": return [home + "/Library/Caches/pip"]
        case "brew": return ["/opt/homebrew", home + "/Library/Caches/Homebrew", home + "/Library/Logs/Homebrew"]
        default: return []
        }
    }

    /// Contents of '…' and "…" string literals.
    static func stringLiterals(in text: String) -> [String] {
        captures("(?:[rbuf]{0,2})'((?:[^'\\\\\\n]|\\\\.)*)'", in: text) + captures("(?:[rbuf]{0,2})\"((?:[^\"\\\\\\n]|\\\\.)*)\"", in: text)
    }

    static func captures(_ pattern: String, in text: String, groups: [Int] = [1]) -> [String] {
        guard let regex = try? NSRegularExpression(pattern: pattern) else { return [] }
        let ns = text as NSString
        return regex.matches(in: text, range: NSRange(location: 0, length: ns.length)).compactMap { match in
            var out = ""
            for g in groups where g < match.numberOfRanges {
                let r = match.range(at: g)
                if r.location != NSNotFound { out += ns.substring(with: r) }
            }
            return out.isEmpty ? nil : out
        }
    }
}

// MARK: - A small shell lexer

/// Splits a command into simple statements of words, respecting quotes and
/// escapes and separating operators. Good enough to find commands, paths and
/// redirections; the sandbox, not this lexer, is the enforcement.
enum ShellLexer {
    static let separators: Set<String> = [";", "&&", "||", "|", "&", "\n", "(", ")", "|&"]
    static let redirections: Set<String> = [">", ">>", "<", "2>", "2>>", "&>", "&>>", ">|", "1>", "1>>"]

    static func statements(_ text: String) -> [[String]] {
        var result: [[String]] = []
        var current: [String] = []
        for token in tokens(text) {
            if separators.contains(token) {
                if !current.isEmpty { result.append(current) }
                current = []
            } else {
                current.append(token)
            }
        }
        if !current.isEmpty { result.append(current) }
        // $(…) and `…` hold commands of their own.
        for inner in CapabilityInference.captures("\\$\\(([^()]*)\\)", in: text) + CapabilityInference.captures("`([^`]*)`", in: text) {
            result += statements(inner)
        }
        return result
    }

    static func tokens(_ text: String) -> [String] {
        var tokens: [String] = []
        var word = ""
        var inWord = false
        let chars = Array(text)
        var i = 0
        func flush() {
            if inWord { tokens.append(word) }
            word = ""; inWord = false
        }
        while i < chars.count {
            let c = chars[i]
            switch c {
            case "\\":
                if i + 1 < chars.count {
                    if chars[i + 1] == "\n" { i += 2; continue }   // line continuation
                    word.append(chars[i + 1]); inWord = true; i += 2; continue
                }
                i += 1
            case "'":
                inWord = true
                i += 1
                while i < chars.count, chars[i] != "'" { word.append(chars[i]); i += 1 }
                i += 1
            case "\"":
                inWord = true
                i += 1
                while i < chars.count, chars[i] != "\"" {
                    if chars[i] == "\\", i + 1 < chars.count { word.append(chars[i + 1]); i += 2; continue }
                    word.append(chars[i]); i += 1
                }
                i += 1
            case " ", "\t":
                flush(); i += 1
            case "#" where !inWord:
                while i < chars.count, chars[i] != "\n" { i += 1 }
            case ";", "\n", "(", ")":
                flush(); tokens.append(String(c)); i += 1
            case "|", "&":
                flush()
                if i + 1 < chars.count, chars[i + 1] == c { tokens.append(String([c, c])); i += 2 }
                else if c == "&", i + 1 < chars.count, chars[i + 1] == ">" {
                    if i + 2 < chars.count, chars[i + 2] == ">" { tokens.append("&>>"); i += 3 } else { tokens.append("&>"); i += 2 }
                }
                else if c == "|", i + 1 < chars.count, chars[i + 1] == "&" { tokens.append("|&"); i += 2 }
                else { tokens.append(String(c)); i += 1 }
            case ">", "<":
                // 2> and 1> attach to the digit just read.
                var op = String(c)
                if inWord, word == "2" || word == "1" { op = word + op; word = ""; inWord = false } else { flush() }
                if i + 1 < chars.count, chars[i + 1] == ">" || chars[i + 1] == "|" { op.append(chars[i + 1]); i += 1 }
                if i + 1 < chars.count, chars[i + 1] == "&" {   // 2>&1: a descriptor, not a file
                    i += 2
                    while i < chars.count, chars[i].isNumber { i += 1 }
                    continue
                }
                tokens.append(op); i += 1
            default:
                word.append(c); inWord = true; i += 1
            }
        }
        flush()
        return tokens
    }
}
