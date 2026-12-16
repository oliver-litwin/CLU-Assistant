import Foundation

// =============================================================================
//  RunReport.swift
//  ---------------------------------------------------------------------------
//  What CLU posts into the chat after a code block was proposed: its output,
//  or why it didn't run. The same text goes to the model (so it reasons from
//  the real result) and is saved with the chat; the chat view parses it back
//  into a card. Reports written by earlier versions parse too.
// =============================================================================

struct RunReport: Equatable {

    enum Status: Equatable {
        /// Ran and exited 0.
        case succeeded
        /// Ran and exited non-zero, or timed out.
        case failed
        /// Couldn't start (sandbox missing, launch error).
        case couldNotStart
        /// Refused before running: protected place, unsupported tool.
        case blocked
        /// The person said no on the approval sheet.
        case declined
    }

    var status: Status
    var language: String
    var exitCode: Int32? = nil
    /// Program output, or the reason it didn't run.
    var body: String
    /// Seconds the run took, when it ran.
    var duration: TimeInterval? = nil
    /// Hosts and paths the sandbox refused during the run.
    var refused: [String] = []

    var didRun: Bool { status == .succeeded || status == .failed }

    // MARK: Building

    static let maxBody = 3000

    static func from(_ result: DispatchResult, language: String) -> RunReport {
        if !result.blockedReasons.isEmpty {
            return RunReport(status: .blocked, language: language,
                             body: result.blockedReasons.joined(separator: " "))
        }
        guard result.approved else {
            return RunReport(status: .declined, language: language, body: "")
        }
        guard let exitCode = result.exitCode else {
            return RunReport(status: .couldNotStart, language: language,
                             body: result.error ?? "Unknown error.")
        }
        var body = String(result.output.prefix(maxBody))
        if let error = result.error, error.hasPrefix("Timed out") { body += "\n" + error }
        return RunReport(status: exitCode == 0 && result.error == nil ? .succeeded : .failed,
                         language: language, exitCode: exitCode, body: body,
                         duration: result.duration,
                         refused: result.deniedHosts + result.deniedPaths)
    }

    // MARK: Text (what the model sees and what is saved)

    var text: String {
        switch status {
        case .succeeded, .failed:
            let icon = status == .succeeded ? "✅" : "⚠️"
            var meta = "exit \(exitCode ?? -1)"
            if let duration { meta += ", " + Self.format(duration) }
            var text = "\(icon) \(language) output (\(meta)):\n```\n\(body)\n```"
            if !refused.isEmpty {
                text += "\nThe sandbox refused: \(refused.joined(separator: ", "))."
            }
            return text
        case .couldNotStart:
            return "⚠️ The \(language) block didn't start: \(body) Nothing ran, so there is no output."
        case .blocked:
            return "⛔️ Not run. \(body) Nothing ran, so there is no output."
        case .declined:
            return "⛔️ Not run. You declined this \(language) block on the approval sheet, so there is no output."
        }
    }

    static func format(_ seconds: TimeInterval) -> String {
        if seconds < 1 { return String(format: "%.0f ms", max(1, seconds * 1000)) }
        if seconds < 60 { return String(format: "%.1f s", seconds) }
        return String(format: "%dm %02ds", Int(seconds) / 60, Int(seconds) % 60)
    }

    // MARK: Parsing

    /// Reads a report back from a chat message. Returns nil for anything else.
    static func parse(_ content: String) -> RunReport? {
        let text = content.trimmingCharacters(in: .whitespacesAndNewlines)
        // ✅ ⚠ ⛔ — compared as scalars, since ⚠️ and ⛔️ carry a variation selector.
        guard let lead = text.unicodeScalars.first, [0x2705, 0x26A0, 0x26D4].contains(lead.value) else { return nil }

        // Output: "✅ bash output (exit 0, 0.4 s):\n```\n…\n```" — and the older
        // "✅ **bash output** (exit 0):" form.
        if let m = text.firstMatch(of: /^(✅|⚠️) (?:\*\*)?([A-Za-z0-9+#_-]+) output(?:\*\*)? \(exit (-?\d+)(?:, ([^)]+))?\):\n```\n([\s\S]*?)\n```(?:\nThe sandbox refused: (.*)\.)?$/) {
            let ok = m.1 == "✅"
            return RunReport(status: ok ? .succeeded : .failed,
                             language: String(m.2),
                             exitCode: Int32(m.3),
                             body: String(m.5),
                             duration: m.4.flatMap { parseDuration(String($0)) },
                             refused: m.6.map { $0.components(separatedBy: ", ") } ?? [])
        }
        if let m = text.firstMatch(of: /^⚠️ The ([A-Za-z0-9+#_-]+) block didn't start: ([\s\S]*?)(?: Nothing ran, so there is no output\.)?$/) {
            return RunReport(status: .couldNotStart, language: String(m.1), body: String(m.2))
        }
        if let m = text.firstMatch(of: /^⚠️ Failed to run code: ([\s\S]*)$/) {
            return RunReport(status: .couldNotStart, language: "code", body: String(m.1))
        }
        if let m = text.firstMatch(of: /^⛔️ Not run\. You declined this ([A-Za-z0-9+#_-]+) block/) {
            return RunReport(status: .declined, language: String(m.1), body: "")
        }
        if let m = text.firstMatch(of: /^⛔️ (?:\*\*)?Not run\.(?:\*\*)? ([\s\S]*?)(?: Nothing ran, so there is no output\.)?$/) {
            return RunReport(status: .blocked, language: "code", body: String(m.1))
        }
        return nil
    }

    private static func parseDuration(_ s: String) -> TimeInterval? {
        if let m = s.firstMatch(of: /^(\d+) ms$/) { return Double(m.1).map { $0 / 1000 } }
        if let m = s.firstMatch(of: /^([\d.]+) s$/) { return Double(m.1) }
        if let m = s.firstMatch(of: /^(\d+)m (\d+)s$/), let min = Double(m.1), let sec = Double(m.2) { return min * 60 + sec }
        return nil
    }
}
