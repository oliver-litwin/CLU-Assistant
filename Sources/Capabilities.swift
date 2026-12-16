import Foundation

// =============================================================================
//  Capabilities.swift
//  ---------------------------------------------------------------------------
//  What an action may touch. Every action CLU proposes declares the
//  capabilities it needs; the person grants them per task; the sandbox
//  (SandboxProfile + EgressProxy) enforces them on the process and everything
//  it starts. Four kinds:
//
//    filesystem   read, or read and write, inside one folder
//    network      one host (exact, *.domain, or host:port), through CLU's proxy
//    shell        run processes with one working folder
//    appleScript  send Apple Events to one app
//
//  Paths are compared as the kernel sees them: absolute, `..` removed and
//  symlinks resolved, so `~/Projects/../.ssh` and a symlink that points out of
//  a granted folder are both outside it.
// =============================================================================

enum FileAccess: String, Codable, Comparable, Sendable {
    case read
    case readWrite

    static func < (a: FileAccess, b: FileAccess) -> Bool { a == .read && b == .readWrite }
}

/// An app that AppleScript (or input automation) may control.
struct AppTarget: Codable, Hashable, Sendable {
    /// Name as written in the script, e.g. "Finder".
    let name: String
    /// Resolved bundle identifier; nil when no such app was found on this Mac.
    let bundleID: String?

    static let systemEvents = AppTarget(name: "System Events", bundleID: "com.apple.systemevents")
}

enum Capability: Codable, Hashable, Sendable {
    case filesystem(path: String, access: FileAccess)
    case network(host: String)
    case shell(workingDirectory: String)
    case appleScript(app: AppTarget)

    // MARK: Coverage

    /// Whether this granted capability allows `needed`.
    func covers(_ needed: Capability) -> Bool {
        switch (self, needed) {
        case let (.filesystem(grantPath, grantAccess), .filesystem(needPath, needAccess)):
            return CapabilityPath.isWithin(needPath, grantPath) && needAccess <= grantAccess
        case let (.filesystem(grantPath, .readWrite), .shell(dir)):
            // A folder you can change is a folder commands may run in.
            return CapabilityPath.isWithin(dir, grantPath)
        case let (.network(grantHost), .network(needHost)):
            return HostPattern.matches(pattern: grantHost, host: needHost)
        case let (.shell(grantDir), .shell(needDir)):
            return CapabilityPath.isWithin(needDir, grantDir)
        case let (.shell(grantDir), .filesystem(needPath, _)):
            // Commands may read and change files in their own working folder.
            return CapabilityPath.isWithin(needPath, grantDir)
        case let (.appleScript(grantApp), .appleScript(needApp)):
            if let g = grantApp.bundleID, let n = needApp.bundleID { return g == n }
            return false
        default:
            return false
        }
    }

    /// Kinds sort in the order the approval sheet lists them.
    var sortKey: String {
        switch self {
        case .shell(let d): return "0" + d
        case .filesystem(let p, let a): return (a == .readWrite ? "1" : "2") + p
        case .network(let h): return "3" + h
        case .appleScript(let app): return "4" + app.name
        }
    }

    // MARK: Plain language

    /// A folder as people should read it. CLU's own scratch folders show as
    /// "a temporary workspace" rather than a long path under /private/var.
    private static func place(_ path: String, workspace: String?) -> String {
        if let workspace, CapabilityPath.isWithin(path, workspace) { return "a temporary workspace" }
        if CapabilityPath.isWorkspace(path) { return "a temporary workspace" }
        return CapabilityPath.display(path)
    }

    /// One line for the approval sheet and Settings, e.g.
    /// "Read and change files in ~/Projects/site".
    func plainDescription(workspace: String? = nil) -> String {
        switch self {
        case .filesystem(let path, .read):
            return "Read files in \(Self.place(path, workspace: workspace))"
        case .filesystem(let path, .readWrite):
            return "Read and change files in \(Self.place(path, workspace: workspace))"
        case .network(let host):
            if host.hasPrefix("*.") { return "Connect to any address ending in \(host.dropFirst(1))" }
            return "Connect to \(host)"
        case .shell(let dir):
            let folder = Self.place(dir, workspace: workspace)
            // A working-folder grant also lets commands change files there; say so.
            return folder == "a temporary workspace"
                ? "Run commands in a temporary workspace"
                : "Run commands and change files in \(folder)"
        case .appleScript(let app):
            if app.bundleID == AppTarget.systemEvents.bundleID {
                return "Control System Events, which can type and click in any app"
            }
            if app.bundleID == nil { return "Control \u{201C}\(app.name)\u{201D} (not found on this Mac)" }
            return "Control \(app.name)"
        }
    }

    /// Short machine-readable form for the action log.
    /// Reads a capability back from its log form ("fs:r:/path", "net:host"…).
    init?(logDescription s: String) {
        if s.hasPrefix("fs:rw:") {
            self = .filesystem(path: String(s.dropFirst(6)), access: .readWrite)
        } else if s.hasPrefix("fs:r:") {
            self = .filesystem(path: String(s.dropFirst(5)), access: .read)
        } else if s.hasPrefix("net:") {
            self = .network(host: String(s.dropFirst(4)))
        } else if s.hasPrefix("shell:") {
            self = .shell(workingDirectory: String(s.dropFirst(6)))
        } else if s.hasPrefix("applescript:") {
            let id = String(s.dropFirst(12))
            self = id.hasPrefix("?")
                ? .appleScript(app: AppTarget(name: String(id.dropFirst()), bundleID: nil))
                : .appleScript(app: AppTarget(name: AppResolver.name(forBundleID: id), bundleID: id))
        } else {
            return nil
        }
    }

    var logDescription: String {
        switch self {
        case .filesystem(let p, let a): return "fs:\(a == .read ? "r" : "rw"):\(p)"
        case .network(let h):            return "net:\(h)"
        case .shell(let d):              return "shell:\(d)"
        case .appleScript(let app):      return "applescript:\(app.bundleID ?? "?\(app.name)")"
        }
    }

    var symbolName: String {
        switch self {
        case .filesystem(_, .read):      return "folder"
        case .filesystem(_, .readWrite): return "square.and.pencil"
        case .network:                   return "network"
        case .shell:                     return "terminal"
        case .appleScript:               return "applescript"
        }
    }

    /// Grants that cover too much to stay quiet about.
    var isBroad: Bool {
        switch self {
        case .filesystem(let p, _), .shell(let p):
            let home = CapabilityPath.home
            return p == "/" || p == home || p == "/Users" || p == "/Volumes" || p.hasPrefix("/System")
        case .network(let h):
            return h == "*" || h.split(separator: ".").count <= 2 && h.hasPrefix("*.")
        case .appleScript(let app):
            return app.bundleID == AppTarget.systemEvents.bundleID
        }
    }
}

/// Every capability an action needs, plus anything that rules it out.
struct CapabilityRequest: Equatable, Sendable {
    var capabilities: Set<Capability>
    /// Reasons the action can't be allowed at all (protected locations,
    /// tools that can't work inside the sandbox).
    var blocked: [String] = []
    /// Input automation: approved one action at a time, never remembered.
    var perActionOnly = false

    var sorted: [Capability] { capabilities.sorted { $0.sortKey < $1.sortKey } }

    /// Capabilities that `granted` doesn't cover.
    func missing(from granted: [Capability]) -> Set<Capability> {
        capabilities.filter { need in !granted.contains { $0.covers(need) } }
    }

    func isCovered(by granted: [Capability]) -> Bool {
        !perActionOnly && missing(from: granted).isEmpty
    }
}

// MARK: - Paths

enum CapabilityPath {
    /// True for paths inside the per-task folders CLU makes for commands
    /// (`$TMPDIR/clu-workspaces/<task>`).
    static func isWorkspace(_ path: String) -> Bool {
        path.split(separator: "/").contains("clu-workspaces")
    }


    static var home: String {
        URL(fileURLWithPath: NSHomeDirectory()).resolvingSymlinksInPath().standardizedFileURL.path
    }

    /// Absolute, `..`-free, symlink-resolved path, the way the kernel will
    /// see it. Works for paths that don't exist yet by resolving the deepest
    /// existing ancestor.
    static func normalize(_ raw: String, relativeTo cwd: String? = nil) -> String {
        var path = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if path.hasPrefix("~") { path = (path as NSString).expandingTildeInPath }
        if !path.hasPrefix("/") {
            let base = cwd ?? FileManager.default.currentDirectoryPath
            path = (base as NSString).appendingPathComponent(path)
        }
        let standardized = URL(fileURLWithPath: path).standardizedFileURL.path
        return resolveExistingPrefix(standardized)
    }

    private static func resolveExistingPrefix(_ path: String) -> String {
        var existing = path
        var rest: [String] = []
        let fm = FileManager.default
        while !fm.fileExists(atPath: existing) && existing != "/" {
            rest.insert((existing as NSString).lastPathComponent, at: 0)
            existing = (existing as NSString).deletingLastPathComponent
        }
        var resolved = URL(fileURLWithPath: existing).resolvingSymlinksInPath().path
        // /var, /tmp and /etc live under /private; resolvingSymlinksInPath
        // sometimes strips that prefix again, so put it back explicitly.
        for top in ["/var", "/tmp", "/etc"] where resolved == top || resolved.hasPrefix(top + "/") {
            resolved = "/private" + resolved
        }
        for component in rest { resolved = (resolved as NSString).appendingPathComponent(component) }
        return resolved
    }

    /// True when `path` is `folder` or inside it (whole components only, so
    /// /Users/a/Projects2 is not inside /Users/a/Projects).
    static func isWithin(_ path: String, _ folder: String) -> Bool {
        if folder == "/" { return path.hasPrefix("/") }
        return path == folder || path.hasPrefix(folder.hasSuffix("/") ? folder : folder + "/")
    }

    /// ~/… for display.
    static func display(_ path: String) -> String {
        let h = home
        if path == h { return "your home folder" }
        if path.hasPrefix(h + "/") { return "~/" + path.dropFirst(h.count + 1) }
        return path
    }

    /// Places programs need to run; reading them needs no grant.
    static let systemReadable = [
        "/System", "/usr", "/bin", "/sbin", "/Library", "/Applications", "/opt/homebrew",
        "/private/etc", "/private/var/db/timezone", "/private/var/select", "/dev"
    ]

    static func isSystemReadable(_ path: String) -> Bool {
        systemReadable.contains { isWithin(path, $0) } && !isWithin(path, "/Library/Keychains")
    }

    // MARK: Protected locations

    /// Never readable or writable by sandboxed code, whatever is granted:
    /// credentials, private app data, and CLU's own data and action log.
    static var protectedReadWrite: [String] {
        let h = home
        return [
            ".ssh", ".gnupg", ".aws", ".azure", ".kube", ".docker", ".netrc", ".npmrc", ".pypirc",
            ".git-credentials", ".config/gh", ".config/gcloud",
            // Shell startup files often hold API keys.
            ".zshrc", ".zshenv", ".zprofile", ".zlogin", ".bashrc", ".bash_profile", ".profile", ".config/fish",
            "Library/Keychains", "Library/Cookies", "Library/Mail", "Library/Messages",
            "Library/Safari", "Library/Accounts", "Library/Application Support/AddressBook",
            "Library/Calendars", "Library/IdentityServices",
            "Library/Application Support/CLU", "Library/Logs/CLU"
        ].map { h + "/" + $0 } + ["/Library/Keychains"]
    }

    /// Readable when granted, but never writable: places a script could use
    /// to make itself run again later, and CLU's memory file.
    static var protectedWrite: [String] {
        let h = home
        return [
            "Library/LaunchAgents", "Library/Preferences",
            "CLU-memory.md", ".gitconfig"
        ].map { h + "/" + $0 } + ["/Library/LaunchAgents", "/Library/LaunchDaemons"]
    }

    /// Why `capability` can never be granted, or nil if it can.
    static func protectionReason(for capability: Capability) -> String? {
        switch capability {
        case .filesystem(let path, let access):
            // Asking for a folder that merely contains a protected place is
            // fine: the sandbox profile denies the protected part regardless.
            if let hit = protectedReadWrite.first(where: { isWithin(path, $0) }) {
                return "\(display(hit)) is protected and can't be opened by commands."
            }
            if access == .readWrite, let hit = protectedWrite.first(where: { isWithin(path, $0) }) {
                return "\(display(hit)) is protected: commands can't change it."
            }
            return nil
        case .shell(let dir):
            if protectedReadWrite.contains(where: { isWithin(dir, $0) }) {
                return "Commands can't run inside \(display(dir))."
            }
            return nil
        case .network, .appleScript:
            return nil
        }
    }
}

// MARK: - Hosts

enum HostPattern {

    /// Lower-cased host, with any port kept (`host:8080`).
    static func normalize(_ raw: String) -> String {
        var h = raw.lowercased().trimmingCharacters(in: .whitespaces)
        if h.hasSuffix(".") { h.removeLast() }
        return h
    }

    static func split(_ hostPort: String) -> (host: String, port: Int?) {
        if hostPort.hasPrefix("[") , let end = hostPort.firstIndex(of: "]") {   // [::1]:8080
            let host = String(hostPort[hostPort.index(after: hostPort.startIndex)..<end])
            let rest = hostPort[hostPort.index(after: end)...]
            return (host, rest.hasPrefix(":") ? Int(rest.dropFirst()) : nil)
        }
        let parts = hostPort.split(separator: ":", omittingEmptySubsequences: false)
        if parts.count == 2, let port = Int(parts[1]) { return (String(parts[0]), port) }
        return (hostPort, nil)
    }

    /// A grant for a host covers its standard web ports (80 and 443); other
    /// ports must be granted as host:port. `*.example.com` covers
    /// subdomains, not example.com itself.
    static func matches(pattern: String, host: String) -> Bool {
        let (pHost, pPort) = split(normalize(pattern))
        let (hHost, hPort) = split(normalize(host))
        let hostOK: Bool
        if pHost.hasPrefix("*.") {
            let suffix = String(pHost.dropFirst(1))   // ".example.com"
            hostOK = hHost.hasSuffix(suffix) && hHost.count > suffix.count
        } else {
            hostOK = pHost == hHost
        }
        guard hostOK else { return false }
        switch (pPort, hPort) {
        case (nil, nil): return true
        case (nil, let p?): return p == 80 || p == 443
        case (let gp?, let p?): return gp == p
        case (_?, nil): return false
        }
    }
}

// MARK: - Apps

enum AppResolver {

    private static let searchFolders = [
        "/Applications", "/System/Applications", "/System/Applications/Utilities",
        "/System/Library/CoreServices", "/Applications/Utilities"
    ]

    private static let known: [String: String] = [
        "finder": "com.apple.finder", "system events": "com.apple.systemevents",
        "safari": "com.apple.Safari", "mail": "com.apple.mail", "music": "com.apple.Music",
        "notes": "com.apple.Notes", "calendar": "com.apple.iCal", "reminders": "com.apple.reminders",
        "messages": "com.apple.MobileSMS", "terminal": "com.apple.Terminal",
        "system settings": "com.apple.systempreferences", "textedit": "com.apple.TextEdit",
        "preview": "com.apple.Preview", "photos": "com.apple.Photos", "contacts": "com.apple.AddressBook"
    ]

    private static let displayNames: [String: String] = [
        "com.apple.finder": "Finder", "com.apple.systemevents": "System Events", "com.apple.Safari": "Safari",
        "com.apple.mail": "Mail", "com.apple.Music": "Music", "com.apple.Notes": "Notes",
        "com.apple.iCal": "Calendar", "com.apple.reminders": "Reminders", "com.apple.MobileSMS": "Messages",
        "com.apple.Terminal": "Terminal", "com.apple.systempreferences": "System Settings",
        "com.apple.TextEdit": "TextEdit", "com.apple.Preview": "Preview", "com.apple.Photos": "Photos",
        "com.apple.AddressBook": "Contacts"
    ]

    /// A readable name for a bundle ID, e.g. "Finder" for com.apple.finder.
    static func name(forBundleID id: String) -> String {
        if let name = displayNames[id] { return name }
        let home = CapabilityPath.home
        for folder in searchFolders + [home + "/Applications"] {
            guard let items = try? FileManager.default.contentsOfDirectory(atPath: folder) else { continue }
            for item in items where item.hasSuffix(".app") {
                let url = URL(fileURLWithPath: folder).appendingPathComponent(item)
                if Bundle(url: url)?.bundleIdentifier == id { return String(item.dropLast(4)) }
            }
        }
        return id
    }

    /// Resolves the name used in a script ("Finder", or an `application id`)
    /// to an app on this Mac.
    static func resolve(_ nameOrID: String) -> AppTarget {
        let trimmed = nameOrID.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.contains("."), !trimmed.contains(" "), !trimmed.lowercased().hasSuffix(".app") {
            return AppTarget(name: trimmed, bundleID: trimmed)            // already a bundle ID
        }
        let name = trimmed.hasSuffix(".app") ? String(trimmed.dropLast(4)) : trimmed
        if let id = known[name.lowercased()] { return AppTarget(name: name, bundleID: id) }
        let home = CapabilityPath.home
        for folder in searchFolders + [home + "/Applications"] {
            let url = URL(fileURLWithPath: folder).appendingPathComponent(name + ".app")
            if let id = Bundle(url: url)?.bundleIdentifier { return AppTarget(name: name, bundleID: id) }
        }
        return AppTarget(name: name, bundleID: nil)
    }
}
