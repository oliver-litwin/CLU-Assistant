import Foundation

// =============================================================================
//  GrantStore.swift
//  ---------------------------------------------------------------------------
//  Who may do what, for how long.
//
//  • Grants belong to a task (a chat) and last 30 minutes. They're kept in
//    memory only, so quitting CLU ends them too.
//  • "Remember for 30 days" is an explicit choice on the approval sheet. Those
//    grants are saved (owner-only), listed in Settings > Permissions and can
//    be revoked there. Nothing is granted silently or forever.
//  • Every grant, revocation and expiry goes to the action log.
// =============================================================================

struct Grant: Codable, Identifiable, Hashable, Sendable {
    let id: UUID
    let capability: Capability
    /// The chat it belongs to; nil for remembered grants (any task).
    let task: String?
    let grantedAt: Date
    let expiresAt: Date

    var remembered: Bool { task == nil }
}

@MainActor
final class GrantStore: ObservableObject {

    static let taskLifetime: TimeInterval = 30 * 60
    static let rememberedLifetime: TimeInterval = 30 * 24 * 60 * 60

    @Published private(set) var grants: [Grant] = []

    private let fileURL: URL?
    private let log: ActionLog

    /// - Parameter fileURL: where remembered grants are saved; nil keeps them
    ///   in memory (tests).
    init(fileURL: URL? = GrantStore.defaultURL, log: ActionLog = .shared) {
        self.fileURL = fileURL
        self.log = log
        if let fileURL, let data = try? Data(contentsOf: fileURL),
           let saved = try? JSONDecoder().decode([Grant].self, from: data) {
            grants = saved.filter(\.remembered)
        }
        expire()
    }

    static var defaultURL: URL? {
        if NSClassFromString("XCTestCase") != nil { return nil }
        return SessionStore.directory.appendingPathComponent(DemoMode.isOn ? "grants-demo.json" : "grants.json")
    }

    /// Capabilities in force for `task` right now.
    func active(task: String, now: Date = Date()) -> [Capability] {
        expire(now: now)
        return grants.filter { $0.task == nil || $0.task == task }.map(\.capability)
    }

    func grant(_ capabilities: Set<Capability>, task: String, remember: Bool, now: Date = Date()) {
        expire(now: now)
        for capability in capabilities.sorted(by: { $0.sortKey < $1.sortKey }) {
            let grant = Grant(id: UUID(), capability: capability, task: remember ? nil : task, grantedAt: now,
                              expiresAt: now.addingTimeInterval(remember ? Self.rememberedLifetime : Self.taskLifetime))
            grants.append(grant)
            log.append(event: "grant", task: task, scope: [capability.logDescription],
                       outcome: remember ? "remembered" : "this task",
                       detail: "until \(ISO8601DateFormatter().string(from: grant.expiresAt))", at: now)
        }
        if remember { save() }
    }

    func revoke(_ id: UUID) {
        guard let grant = grants.first(where: { $0.id == id }) else { return }
        grants.removeAll { $0.id == id }
        log.append(event: "revocation", task: grant.task, scope: [grant.capability.logDescription], outcome: "revoked")
        if grant.remembered { save() }
    }

    func revokeAll() {
        let all = grants
        grants.removeAll()
        for grant in all {
            log.append(event: "revocation", task: grant.task, scope: [grant.capability.logDescription], outcome: "revoked")
        }
        save()
    }

    /// Drops grants whose time is up.
    func expire(now: Date = Date()) {
        let expired = grants.filter { $0.expiresAt <= now }
        guard !expired.isEmpty else { return }
        grants.removeAll { $0.expiresAt <= now }
        for grant in expired {
            log.append(event: "expiry", task: grant.task, scope: [grant.capability.logDescription],
                       outcome: "expired", at: now)
        }
        if expired.contains(where: \.remembered) { save() }
    }

    private func save() {
        guard let fileURL else { return }
        let remembered = grants.filter(\.remembered)
        if let data = try? JSONEncoder().encode(remembered) {
            try? PrivateFile.write(data, to: fileURL)
        }
    }
}
