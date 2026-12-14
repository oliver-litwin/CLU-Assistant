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
        if let ceiling = autoApproveUpTo, risk < .high, risk <= ceiling {
            approved = true
            audit("AUTO-APPROVED (\(risk.label), policy ≤ \(ceiling.label)): \(action.payload)")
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

    /// Static so it's testable in isolation. Conservative: when unsure, escalate.
    static func classify(_ action: DispatchAction) -> RiskLevel {
        switch action {
        case .click, .typeText:
            // Input automation can do anything the user can; never "safe".
            return .normal

        case .appleScript(let src):
            let s = src.lowercased()
            let danger = ["administrator privileges", "empty the trash", "empty trash",
                          "sudo", "rm -rf", "rm -r", "diskutil", "delete every"]
            return danger.contains(where: s.contains) ? .high : .normal

        case .python(let src):
            let s = src.lowercased()
            let danger = ["rmtree", "os.remove", "os.unlink", "os.rmdir", "os.system",
                          "subprocess", "sudo", "send2trash", "shutil.move", "socket.",
                          "eval(", "exec(", "__import__"]
            return danger.contains(where: s.contains) ? .high : .normal

        case .javascript(let src):
            let s = src.lowercased()
            let danger = ["child_process", "execsync", "spawn(", "exec(", "fs.rm", "rmsync",
                          "unlink", "rmdir", "sudo", "eval("]
            return danger.contains(where: s.contains) ? .high : .normal

        case .shell(let cmd):
            let c = cmd.lowercased()

            // Destructive / privileged / exfil-shaped patterns → HIGH, always prompt.
            let danger = ["rm -rf", "rm -fr", "rm -r", "sudo", "mkfs", " dd ", "dd if=",
                          "> /dev/", "diskutil erase", ":(){", "chmod -r 777", "chown -r",
                          "launchctl", "kill -9", "killall", "shutdown", "reboot",
                          "curl", "wget", "| sh", "| bash", "| zsh", "scp ", "nc ", "ssh ",
                          "defaults write", "pmset", "csrutil", "spctl", "security ",
                          "crontab", "git push --force"]
            if danger.contains(where: c.contains) { return .high }

            // Read-only allowlist → SAFE.
            let firstWord = c.split(whereSeparator: { $0 == " " || $0 == "\n" }).first.map(String.init) ?? c
            let safeCmds: Set<String> = ["ls", "pwd", "echo", "date", "whoami",
                                         "cat", "head", "tail", "wc", "which",
                                         "df", "du", "uptime", "hostname", "sw_vers",
                                         "system_profiler", "printenv", "env", "ps"]
            // Only "safe" if it's a single simple command (no pipes/redirs/&&).
            let hasChaining = c.contains("|") || c.contains(">") || c.contains("&&")
                            || c.contains(";") || c.contains("`") || c.contains("$(")
                            || c.contains("\n")
            if safeCmds.contains(firstWord) && !hasChaining { return .safe }

            return .normal
        }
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
