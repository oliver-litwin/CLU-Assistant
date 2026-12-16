import Foundation
import CryptoKit

// =============================================================================
//  ActionLog.swift
//  ---------------------------------------------------------------------------
//  Append-only record of every proposal, grant, denial, block, execution,
//  revocation and expiry, plus the model's file-tool reads.
//
//  • ~/Library/Logs/CLU/actions.log, one JSON object per line, owner-only
//    (0600 in a 0700 folder). Sandboxed code can never write there.
//  • Each entry carries the SHA-256 of the entry before it (`prev`) and its
//    own (`hash`, over the entry without `hash`, keys sorted). Changing,
//    removing or reordering any entry breaks the chain from that point on.
//  • The newest sequence number and hash are also kept outside the file (the
//    "head"), so cutting entries off the end is detected too.
//
//  Limit, stated plainly: a program running as you could rewrite the whole
//  file and the head together. The chain makes tampering evident; it doesn't
//  make it impossible.
// =============================================================================

struct ActionLogEntry: Codable, Equatable, Sendable {
    var seq: Int
    var time: String
    /// proposal · grant · denial · block · execution · reprompt · revocation · expiry · tool-read
    var event: String
    var task: String?
    var action: String?
    var scope: [String]
    var outcome: String
    var detail: String?
    var prev: String
    var hash: String

    /// Everything but `hash`, encoded canonically.
    var canonicalBody: Data {
        var copy = self
        copy.hash = ""
        return (try? ActionLog.encoder.encode(copy)) ?? Data()
    }

    var computedHash: String {
        SHA256.hash(data: canonicalBody).map { String(format: "%02x", $0) }.joined()
    }
}

final class ActionLog: @unchecked Sendable {

    enum Verification: Equatable {
        case empty
        case intact(entries: Int)
        /// `line` is 1-based.
        case broken(line: Int, reason: String)
        case truncated(expected: Int, found: Int)

        var isIntact: Bool {
            switch self {
            case .empty, .intact: return true
            default: return false
            }
        }

        var summary: String {
            switch self {
            case .empty: return "No entries yet"
            case .intact(let n): return "\(n) entr\(n == 1 ? "y" : "ies"), chain intact"
            case .broken(let line, let reason): return "Changed at entry \(line): \(reason)"
            case .truncated(let expected, let found): return "Entries removed: expected \(expected), found \(found)"
            }
        }
    }

    static let genesis = String(repeating: "0", count: 64)

    /// Posted after every successful append, so views showing the log's
    /// state can refresh.
    static let didAppend = Notification.Name("CLUActionLogDidAppend")

    static let encoder: JSONEncoder = {
        let e = JSONEncoder()
        e.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        return e
    }()

    nonisolated(unsafe) private static let timeFormatter: ISO8601DateFormatter = {
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return f
    }()

    /// The app's log. Tests and demo mode write elsewhere.
    static let shared: ActionLog = {
        let isTesting = NSClassFromString("XCTestCase") != nil
        let name = DemoMode.isOn ? "actions-demo.log" : "actions.log"
        let dir: URL
        if isTesting {
            dir = FileManager.default.temporaryDirectory.appendingPathComponent("clu-test-logs-\(UUID().uuidString)")
        } else {
            dir = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Logs/CLU")
        }
        return ActionLog(url: dir.appendingPathComponent(name),
                         headStore: isTesting ? UserDefaults(suiteName: "clu-tests-\(UUID().uuidString)")! : .standard,
                         headKey: DemoMode.isOn ? "clu.actionLog.head.demo" : "clu.actionLog.head")
    }()

    let url: URL
    private let headStore: UserDefaults
    private let headKey: String
    private let lock = NSLock()
    private var last: (seq: Int, hash: String)?

    init(url: URL, headStore: UserDefaults, headKey: String = "clu.actionLog.head") {
        self.url = url
        self.headStore = headStore
        self.headKey = headKey
    }

    // MARK: Writing

    @discardableResult
    func append(event: String, task: String? = nil, action: String? = nil, scope: [String] = [],
                outcome: String, detail: String? = nil, at date: Date = Date()) -> ActionLogEntry? {
        lock.withLock {
            let tail = last ?? readTail() ?? (0, Self.genesis)
            var entry = ActionLogEntry(seq: tail.seq + 1, time: Self.timeFormatter.string(from: date),
                                       event: event, task: task, action: action, scope: scope,
                                       outcome: outcome, detail: detail.map { String($0.prefix(2000)) },
                                       prev: tail.hash, hash: "")
            entry.hash = entry.computedHash
            guard let line = try? Self.encoder.encode(entry) else { return nil }
            do {
                try PrivateFile.append(line + Data("\n".utf8), to: url)
            } catch {
                return nil
            }
            last = (entry.seq, entry.hash)
            let head: [String: Any] = ["seq": entry.seq, "hash": entry.hash]
            headStore.set(head, forKey: headKey)
            NotificationCenter.default.post(name: Self.didAppend, object: self)
            return entry
        }
    }

    /// The newest entry in the file, to continue the chain from.
    private func readTail() -> (Int, String)? {
        guard let entries = try? readEntries(), let lastEntry = entries.last else { return nil }
        return (lastEntry.seq, lastEntry.hash)
    }

    // MARK: Reading and verifying

    func readLines() throws -> [String] {
        guard FileManager.default.fileExists(atPath: url.path) else { return [] }
        let text = try String(contentsOf: url, encoding: .utf8)
        return text.split(separator: "\n", omittingEmptySubsequences: true).map(String.init)
    }

    func readEntries() throws -> [ActionLogEntry] {
        try readLines().compactMap { try? JSONDecoder().decode(ActionLogEntry.self, from: Data($0.utf8)) }
    }

    /// Walks the whole chain.
    func verify() -> Verification {
        lock.withLock { Self.verify(lines: (try? readLines()) ?? [], head: storedHead()) }
    }

    private func storedHead() -> (seq: Int, hash: String)? {
        guard let dict = headStore.dictionary(forKey: headKey),
              let seq = dict["seq"] as? Int, let hash = dict["hash"] as? String else { return nil }
        return (seq, hash)
    }

    static func verify(lines: [String], head: (seq: Int, hash: String)?) -> Verification {
        var prev = genesis
        var seq = 0
        for (index, line) in lines.enumerated() {
            guard let entry = try? JSONDecoder().decode(ActionLogEntry.self, from: Data(line.utf8)) else {
                return .broken(line: index + 1, reason: "not a valid entry")
            }
            if entry.prev != prev {
                return .broken(line: index + 1, reason: "doesn't follow the entry before it")
            }
            if entry.seq != seq + 1 {
                return .broken(line: index + 1, reason: "out of sequence")
            }
            if entry.hash != entry.computedHash {
                return .broken(line: index + 1, reason: "contents changed")
            }
            prev = entry.hash
            seq = entry.seq
        }
        if let head {
            if seq < head.seq { return .truncated(expected: head.seq, found: seq) }
            if seq == head.seq && prev != head.hash {
                return .broken(line: max(lines.count, 1), reason: "doesn't match the recorded head")
            }
        }
        return lines.isEmpty ? .empty : .intact(entries: lines.count)
    }
}
