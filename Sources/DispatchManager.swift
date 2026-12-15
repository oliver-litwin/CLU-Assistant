import Foundation
import AppKit
import ApplicationServices
import CoreGraphics

// =============================================================================
//  DispatchManager.swift
//  ---------------------------------------------------------------------------
//  The "Dispatch" layer: the single, audited chokepoint through which every
//  system action flows — shell, Python, JavaScript, AppleScript, or UI
//  automation. Before the rebuild this file existed but was never wired in:
//  ▶ Run and auto-run executed model output directly with no gate, no
//  timeout and no log. ChatViewModel now owns one instance and routes every
//  code execution through `propose(_:rationale:autoApproveUpTo:)`.
//
//  DESIGN PRINCIPLES (read before extending):
//
//    1. One door. Nothing executes except via `propose`. That guarantees the
//       approval gate, risk check, and audit log can never be bypassed by a
//       new call site. Do not add side-door execute methods.
//
//    2. Human-in-the-loop where it matters. The local model can hallucinate or
//       be prompt-injected (ChatViewModel feeds it fetched web pages + search
//       results). Callers pass a policy ceiling: anything riskier than the
//       ceiling shows DispatchConfirmView and waits for an explicit decision.
//       HIGH-risk actions always prompt — no caller can auto-approve them.
//
//    3. Transparent, never covert. This file synthesizes OUTPUT events to
//       drive the UI (typing, clicking). It never installs an input event tap.
//
//    4. Everything is logged to ~/Library/Logs/CLU/dispatch.log.
// =============================================================================

// MARK: - Action & result types

enum DispatchAction: Equatable {
    /// Run via /bin/bash -c.
    case shell(String)
    /// Run via python3 -c.
    case python(String)
    /// Run via node -e.
    case javascript(String)
    /// Run via /usr/bin/osascript -e.
    case appleScript(String)
    /// Type a literal string into the frontmost app (needs Accessibility).
    case typeText(String)
    /// Click at a screen coordinate (needs Accessibility).
    case click(x: Double, y: Double)

    /// Short human label for the approval UI.
    var kind: String {
        switch self {
        case .shell:       return "Shell command"
        case .python:      return "Python script"
        case .javascript:  return "JavaScript (Node)"
        case .appleScript: return "AppleScript"
        case .typeText:    return "Keystroke automation"
        case .click:       return "Pointer automation"
        }
    }

    /// The exact payload shown to the user before they approve. No hidden args.
    var payload: String {
        switch self {
        case .shell(let s), .python(let s), .javascript(let s), .appleScript(let s):
            return s
        case .typeText(let t):
            return "Type: \"\(t)\""
        case .click(let x, let y):
            return "Click at (\(Int(x)), \(Int(y)))"
        }
    }
}

/// How dangerous an action looks. Drives whether it can ever auto-run.
enum RiskLevel: Int, Comparable {
    case safe = 0      // read-only, allowlisted (ls, pwd, date…)
    case normal = 1    // writes/opens things but reversible-ish
    case high = 2      // destructive / privileged / network-exfil shaped

    static func < (l: RiskLevel, r: RiskLevel) -> Bool { l.rawValue < r.rawValue }

    var label: String { self == .safe ? "SAFE" : self == .normal ? "REVIEW" : "HIGH RISK" }
}

/// The outcome handed back to the caller of `propose`.
struct DispatchResult {
    let approved: Bool
    let output: String
    let exitCode: Int32?
    let error: String?

    var succeeded: Bool { approved && error == nil && exitCode == 0 }
}

/// A command awaiting the user's decision. Rendered by DispatchConfirmView.
struct PendingCommand: Identifiable {
    let id = UUID()
    let action: DispatchAction
    let risk: RiskLevel
    /// Why the AI wants to do this — surfaced to the user for context.
    let rationale: String
}

// MARK: - Trigger policy

/// Who started an execution, which decides how much may run without asking.
enum DispatchTrigger {
    /// The person pressed ▶ Run on a code block they can see.
    case runButton
    /// Auto-run executed the first block of a reply.
    case autoRun(untrusted: Bool)

    /// Highest risk that may run without the approval sheet (`nil` = always ask).
    var autoApproveCeiling: RiskLevel? {
        switch self {
        case .runButton: return .normal
        case .autoRun(let untrusted): return untrusted ? nil : .normal
        }
    }
}

// MARK: - DispatchManager

@MainActor
final class DispatchManager: ObservableObject {

    /// The command currently blocking on user approval (drives the sheet).
    /// If anything clears this without going through approve()/deny() — e.g.
    /// the sheet is dismissed by the system — the command is treated as denied
    /// so the awaiting caller never hangs.
    @Published var pending: PendingCommand? = nil {
        didSet {
            if pending == nil, approvalContinuation != nil {
                resolveApproval(false)
            }
        }
    }

    /// True while a command is actually running.
    @Published private(set) var isExecuting = false
    /// Rolling in-memory transcript for an "activity" panel.
    @Published private(set) var activity: [String] = []

    /// Hard ceiling for any single execution.
    var executionTimeout: TimeInterval = 300

    private let permissions = PermissionsManager.shared
    private var approvalContinuation: CheckedContinuation<Bool, Never>?

    // MARK: Public entry point (the ONLY door)

    /// Propose an action. Classifies risk, gets consent when required,
    /// executes, logs, and returns the result.
    ///
    /// - Parameter autoApproveUpTo: highest risk that may run without a
    ///   prompt. `nil` = always prompt. `.high` is never auto-approved.
    func propose(_ action: DispatchAction,
                 rationale: String,
                 autoApproveUpTo: RiskLevel? = nil) async -> DispatchResult {
        let risk = Self.classify(action)

        // 1. Consent.
        let approved: Bool
        if Self.shouldAutoApprove(risk, ceiling: autoApproveUpTo) {
            approved = true
            audit("AUTO-APPROVED (\(risk.label), policy ≤ \(autoApproveUpTo?.label ?? "none")): \(action.payload)")
        } else {
            approved = await requestApproval(for: action, risk: risk, rationale: rationale)
            audit("\(approved ? "APPROVED" : "DENIED") (\(risk.label)): \(action.payload)")
        }

        guard approved else {
            return DispatchResult(approved: false, output: "", exitCode: nil, error: "Denied by user.")
        }

        // 2. Execute.
        isExecuting = true
        defer { isExecuting = false }
        let result = await execute(action)

        var summary = "RESULT exit=\(result.exitCode.map(String.init) ?? "n/a") "
        if let err = result.error { summary += "err=\(err) " }
        summary += "out=\(result.output.prefix(500))"
        audit(summary)
        return result
    }

    /// Called by the approval sheet.
    func approve() { resolveApproval(true) }
    func deny()    { resolveApproval(false) }

    // MARK: Approval plumbing

    private func requestApproval(for action: DispatchAction,
                                 risk: RiskLevel,
                                 rationale: String) async -> Bool {
        // One decision at a time. A second proposal while one is on screen is
        // refused rather than silently orphaning the first caller.
        guard approvalContinuation == nil else {
            audit("REFUSED (another command is awaiting approval): \(action.payload)")
            return false
        }
        return await withCheckedContinuation { cont in
            self.approvalContinuation = cont
            self.pending = PendingCommand(action: action, risk: risk, rationale: rationale)
        }
    }

    private func resolveApproval(_ approved: Bool) {
        let cont = approvalContinuation
        approvalContinuation = nil          // clear first so didSet below is a no-op
        if pending != nil { pending = nil }
        cont?.resume(returning: approved)
    }

    // MARK: Risk classification

    /// Whether `risk` may run without the approval sheet, given the caller's
    /// ceiling (`nil` = always ask). High risk never runs without approval.
    static func shouldAutoApprove(_ risk: RiskLevel, ceiling: RiskLevel?) -> Bool {
        guard let ceiling, risk < .high else { return false }
        return risk <= ceiling
    }

    /// Static so it's testable in isolation. Conservative: when unsure, escalate.
    /// Pattern checks are a safety net, not a sandbox: obfuscated code can still
    /// look harmless, which is why untrusted turns never run anything unasked.
    static func classify(_ action: DispatchAction) -> RiskLevel {
        switch action {
        case .click, .typeText:
            // Input automation can do anything the user can; never "safe".
            return .normal
        case .appleScript(let src):
            return classifyAppleScript(src)
        case .python(let src):
            return classifyPython(src)
        case .javascript(let src):
            return classifyJavaScript(src)
        case .shell(let cmd):
            return classifyShell(cmd)
        }
    }

    // MARK: Normalisation

    /// Zero-width characters that can split a word without changing how it looks.
    private static let invisibleChars = "[\\u200B-\\u200D\\u2060\\uFEFF\\u00AD]"

    /// Lower-cases and removes the quoting and spacing tricks a shell ignores,
    /// so `r"m"  -rf`, `rm<TAB>-rf` and `rm \<newline> -rf` all read as `rm -rf`.
    static func normalizedShell(_ s: String) -> String {
        var t = s.lowercased()
        t = t.replacingOccurrences(of: invisibleChars, with: "", options: .regularExpression)
        t = t.replacingOccurrences(of: "\\\n", with: " ")
        for ch in ["\"", "'", "\\"] { t = t.replacingOccurrences(of: ch, with: "") }
        t = t.replacingOccurrences(of: "[\\t\\f\\u000B\\u00A0\\u1680\\u2000-\\u200A\\u202F\\u205F\\u3000 ]+",
                                   with: " ", options: .regularExpression)
        // `/bin/rm`, `/usr/bin/sudo`, `/opt/homebrew/bin/curl` → the bare name.
        t = t.replacingOccurrences(of: "(^|[\\s;&|(`{])(/[a-z0-9._-]+)*/s?bin/", with: "$1", options: .regularExpression)
        return t
    }

    /// Lower-cases script source and closes up `os . system (` style spacing.
    static func normalizedCode(_ s: String) -> String {
        var t = s.lowercased()
        t = t.replacingOccurrences(of: invisibleChars, with: "", options: .regularExpression)
        t = t.replacingOccurrences(of: "\\s*\\.\\s*", with: ".", options: .regularExpression)
        t = t.replacingOccurrences(of: "\\s+\\(", with: "(", options: .regularExpression)
        return t
    }

    private static func matchesAny(_ text: String, _ patterns: [String]) -> Bool {
        patterns.contains { text.range(of: $0, options: .regularExpression) != nil }
    }

    /// Paths that usually hold secrets. Reading them is never "safe".
    nonisolated static let sensitivePathPattern =
        "(\\.ssh|id_rsa|id_ed25519|id_ecdsa|\\.aws|\\.gnupg|keychains?\\b|\\.netrc|\\.env\\b|cookies|\\.git-credentials|\\.npmrc|\\.pypirc|\\.docker/config)"

    // MARK: Shell

    static func classifyShell(_ cmd: String) -> RiskLevel {
        let n = normalizedShell(cmd)
        // A word that starts a command, or any later word (conservative).
        let b = "(?:^|[\\s;&|(`{])"
        let high: [String] = [
            // Deleting things
            b + "rm\\s+-",
            b + "rm\\s[^;&|\\n]*\\*",
            b + "rm\\s([^;&|\\n]*\\s)?(/|~/?)(\\s|$)",
            b + "find\\s[^;&|\\n]*-(delete|exec\\s+rm)",
            b + "(shred|srm)\\s",
            b + "git\\s+(push\\s[^;&|\\n]*(--force|\\s-f(\\s|$))|reset\\s+--hard|clean\\s+-\\S*f)",
            // Disks and the system
            b + "mkfs", b + "dd\\s+if=", "diskutil\\s+(erase|zero|secure|partition|apfs\\s+delete)",
            ">\\s*/dev/r?disk", ":\\(\\)\\s*\\{",
            // Privilege
            b + "(sudo|doas)\\s", b + "su(\\s|$)", "administrator privileges",
            b + "chmod\\s[^;&|\\n]*(\\+s\\b|\\b[0-7]?777\\b)", b + "chown\\s+-r",
            // Persistence and system settings
            b + "(launchctl|crontab)\\b", "launch(agents|daemons)", "loginitems",
            ">>?\\s*\\S*\\.(zshrc|zprofile|bashrc|bash_profile|profile)\\b",
            b + "(defaults\\s+write|pmset|csrutil|spctl|tccutil|networksetup|systemsetup|scutil|nvram|kextload|security)\\b",
            b + "xattr\\s[^;&|\\n]*-\\S*d",
            b + "history\\s+-c",
            // Network and exfiltration
            b + "(curl|wget|nc|ncat|netcat|telnet|ftp|sftp|scp|rsync|ssh)\\b", "/dev/(tcp|udp)/",
            // Running code this check cannot see
            "\\|\\s*(sudo\\s+)?(sh|bash|zsh|dash|ksh|fish|python3?|perl|ruby|node|osascript)\\b",
            b + "(python3?|perl|ruby|node|php)\\s+-(c|e)\\b",
            b + "(sh|bash|zsh)\\s+-c\\b",
            b + "(osascript|eval|exec)\\b",
            "base64\\s+(-d|--decode)",
            "(^|[;&|`(]|\\n)\\s*\\$",          // command name from a variable: x=rm; $x -rf ~
            // Stopping things
            b + "(kill\\s+-9|killall|pkill|shutdown|reboot|halt)\\b",
        ]
        if matchesAny(n, high) { return .high }

        // Read-only allowlist → SAFE, only for one simple command.
        let trimmed = n.trimmingCharacters(in: .whitespacesAndNewlines)
        let firstWord = trimmed.split(whereSeparator: { $0 == " " || $0 == "\n" }).first.map(String.init) ?? trimmed
        let safeCmds: Set<String> = ["ls", "pwd", "echo", "date", "whoami",
                                     "cat", "head", "tail", "wc", "which",
                                     "df", "du", "uptime", "hostname", "sw_vers",
                                     "system_profiler", "ps"]
        let hasChaining = ["|", ">", "<", "&", ";", "`", "$(", "\n"].contains(where: trimmed.contains)
        let touchesSecrets = trimmed.range(of: sensitivePathPattern, options: .regularExpression) != nil
        if safeCmds.contains(firstWord) && !hasChaining && !touchesSecrets { return .safe }
        return .normal
    }

    // MARK: Scripts

    static func classifyPython(_ src: String) -> RiskLevel {
        let s = normalizedCode(src)
        let danger = ["rmtree", "os.remove", "os.unlink", ".unlink(", ".rmdir(", "os.rmdir", "os.removedirs",
                      "os.system", "os.popen", "os.exec", "os.spawn", "os.kill", "subprocess", "pty.",
                      "sudo", "send2trash", "shutil.move", "socket", "eval(", "exec(", "__import__",
                      "importlib", "compile(", "ctypes", "import requests", "from requests", "requests.",
                      "urllib", "http.client", "httpx", "aiohttp", "ftplib", "smtplib", "paramiko",
                      "pickle.load", "marshal.load", "b64decode", "codecs.decode", "keyring",
                      "getattr(os", "getattr(__builtins__", "launchagents", "/dev/tcp"]
        return danger.contains(where: s.contains) ? .high : .normal
    }

    static func classifyJavaScript(_ src: String) -> RiskLevel {
        let s = normalizedCode(src)
        let danger = ["child_process", "execsync", "execfile", "spawn(", "exec(", "fs.rm", "rmsync",
                      "unlink", "rmdir", "sudo", "eval(", "new function(", "fetch(", "xmlhttprequest",
                      "websocket", "process.binding", "vm.run", "atob(", "launchagents"]
        let modules = "(require\\(|from\\s*|import\\()\\s*[\"'`](node:)?(https?|net|dgram|tls|child_process|vm|worker_threads)[\"'`]"
        if danger.contains(where: s.contains) || s.range(of: modules, options: .regularExpression) != nil {
            return .high
        }
        return .normal
    }

    static func classifyAppleScript(_ src: String) -> RiskLevel {
        let s = normalizedCode(src)
        let danger = ["do shell script", "administrator privileges", "empty the trash", "empty trash",
                      "sudo", "rm -rf", "rm -r", "diskutil", "delete", "password", "keychain",
                      "log out", "shut down", "restart"]
        // `send` mails or messages on the person's behalf: always ask.
        if danger.contains(where: s.contains) || s.range(of: "\\bsend\\b", options: .regularExpression) != nil {
            return .high
        }
        return .normal
    }

    // MARK: Execution dispatch

    private func execute(_ action: DispatchAction) async -> DispatchResult {
        switch action {
        case .shell(let cmd):
            return await runProcess("/bin/bash", ["-c", cmd])
        case .python(let src):
            return await runProcess("/usr/bin/env", ["python3", "-c", src])
        case .javascript(let src):
            return await runProcess("/usr/bin/env", ["node", "-e", src])
        case .appleScript(let src):
            return await runProcess("/usr/bin/osascript", ["-e", src])
        case .typeText(let text):
            return typeText(text)
        case .click(let x, let y):
            return click(x: x, y: y)
        }
    }

    private func runProcess(_ executable: String, _ arguments: [String]) async -> DispatchResult {
        let outcome = await ProcessRunner.run(executable: executable,
                                              arguments: arguments,
                                              timeout: executionTimeout)

        if let launchError = outcome.launchError {
            return DispatchResult(approved: true, output: "", exitCode: nil,
                                  error: "Failed to launch: \(launchError)")
        }

        var output = outcome.combinedOutput
        if outcome.truncated { output += "\n[output truncated]" }
        if output.isEmpty { output = "(no output)" }

        let error: String?
        if outcome.timedOut {
            error = "Timed out after \(Int(executionTimeout))s — process terminated."
        } else if outcome.exitCode != 0 {
            error = "Exit \(outcome.exitCode)"
        } else {
            error = nil
        }

        return DispatchResult(approved: true, output: output, exitCode: outcome.exitCode, error: error)
    }

    // MARK: UI automation — CGEvent (OUTPUT only; requires Accessibility)

    private func typeText(_ text: String) -> DispatchResult {
        guard permissions.accessibilityTrusted else {
            permissions.requestAccessibility()
            return DispatchResult(approved: true, output: "", exitCode: nil,
                                  error: "Accessibility permission required to type. Prompted the user.")
        }
        let source = CGEventSource(stateID: .combinedSessionState)
        // UTF-16 code units so characters outside the BMP (emoji) are sent
        // as proper surrogate pairs instead of being truncated.
        for scalar in text.unicodeScalars {
            var units = Array(String(scalar).utf16)
            for down in [true, false] {
                if let e = CGEvent(keyboardEventSource: source, virtualKey: 0, keyDown: down) {
                    e.keyboardSetUnicodeString(stringLength: units.count, unicodeString: &units)
                    e.post(tap: .cghidEventTap)
                }
            }
        }
        return DispatchResult(approved: true, output: "Typed \(text.count) characters.",
                              exitCode: 0, error: nil)
    }

    private func click(x: Double, y: Double) -> DispatchResult {
        guard permissions.accessibilityTrusted else {
            permissions.requestAccessibility()
            return DispatchResult(approved: true, output: "", exitCode: nil,
                                  error: "Accessibility permission required to click. Prompted the user.")
        }
        let point = CGPoint(x: x, y: y)
        let source = CGEventSource(stateID: .combinedSessionState)
        let down = CGEvent(mouseEventSource: source, mouseType: .leftMouseDown,
                           mouseCursorPosition: point, mouseButton: .left)
        let up = CGEvent(mouseEventSource: source, mouseType: .leftMouseUp,
                         mouseCursorPosition: point, mouseButton: .left)
        down?.post(tap: .cghidEventTap)
        up?.post(tap: .cghidEventTap)
        return DispatchResult(approved: true, output: "Clicked (\(Int(x)), \(Int(y))).",
                              exitCode: 0, error: nil)
    }

    // MARK: Audit log

    private static let logFormatter = ISO8601DateFormatter()

    /// Appends a timestamped line to ~/Library/Logs/CLU/dispatch.log and the
    /// in-memory activity feed.
    private func audit(_ line: String) {
        let entry = "[\(Self.logFormatter.string(from: Date()))] \(line)"
        activity.append(entry)
        if activity.count > 500 { activity.removeFirst(activity.count - 500) }

        guard let dir = try? FileManager.default.url(
            for: .libraryDirectory, in: .userDomainMask,
            appropriateFor: nil, create: false).appendingPathComponent("Logs/CLU", isDirectory: true)
        else { return }
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let logURL = dir.appendingPathComponent("dispatch.log")
        let data = Data((entry + "\n").utf8)
        if let handle = try? FileHandle(forWritingTo: logURL) {
            defer { try? handle.close() }
            _ = try? handle.seekToEnd()
            try? handle.write(contentsOf: data)
        } else {
            try? data.write(to: logURL)
        }
    }

    // MARK: Parsing AI output into an action

    /// Maps a fenced code block (language + body) to a DispatchAction.
    /// Returns nil for languages CLU won't execute.
    static func action(forLanguage lang: String, code: String) -> DispatchAction? {
        switch lang.lowercased() {
        case "bash", "sh", "shell", "zsh":  return .shell(code)
        case "python", "python3", "py":     return .python(code)
        case "javascript", "js", "node":    return .javascript(code)
        case "applescript", "osascript":    return .appleScript(code)
        default:                            return nil
        }
    }

}

// MARK: - Executable languages

/// Fence languages that get a ▶ Run button and are eligible for auto-run.
/// Kept outside the @MainActor class so non-isolated parsers can read it.
/// Must stay in sync with `DispatchManager.action(forLanguage:code:)`.
enum CodeLanguages {
    static let executable: Set<String> = [
        "bash", "sh", "shell", "zsh", "python", "python3", "py",
        "javascript", "js", "node", "applescript", "osascript"
    ]
}
