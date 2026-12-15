import Foundation

// =============================================================================
//  ChatModels.swift
//  ---------------------------------------------------------------------------
//  Plain value types shared across the app. No UI, no networking, no side
//  effects — safe to use from any layer.
// =============================================================================

// MARK: - Message

struct ChatMessage: Identifiable, Equatable {
    let id = UUID()
    let role: Role
    var content: String
    var isStreaming: Bool = false
    var isBookmarked: Bool = false
    var rating: Bool? = nil          // true = thumbs up, false = thumbs down, nil = unrated
    var timestamp: Date = Date()     // when the message was created (persisted as "ts")

    enum Role: String, Codable {
        case user, assistant
    }
}

// MARK: - Saved session

struct SavedSession: Identifiable, Codable {
    let id: String
    var title: String
    var messages: [[String: String]]
    var date: Double  // timeIntervalSince1970 of the last real change
    var isPinned: Bool = false
    var tags: [String] = []

    enum CodingKeys: String, CodingKey {
        case id, title, messages, date, isPinned, tags
    }
}

extension SavedSession {
    /// Tolerant decoder: older saves that predate `isPinned` / `tags` (or any
    /// future optional field) still load instead of wiping the whole history.
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id       = try c.decode(String.self, forKey: .id)
        title    = try c.decodeIfPresent(String.self, forKey: .title) ?? "Untitled chat"
        messages = try c.decodeIfPresent([[String: String]].self, forKey: .messages) ?? []
        date     = try c.decodeIfPresent(Double.self, forKey: .date) ?? Date().timeIntervalSince1970
        isPinned = try c.decodeIfPresent(Bool.self, forKey: .isPinned) ?? false
        tags     = try c.decodeIfPresent([String].self, forKey: .tags) ?? []
    }
}

// MARK: - Persona

struct CLUPersona: Identifiable, Codable {
    var id: UUID = UUID()
    var name: String
    var systemPromptOverride: String
}

// MARK: - Message origin

/// Where a message entering `send()` came from. Drives how much the resulting
/// turn is trusted when auto-run wants to execute code from the reply.
enum MessageOrigin {
    /// Typed (or dictated) by Oliver in the input bar.
    case typed
    /// Generated inside CLU (code output, regenerate, etc.).
    case internalFollowUp
    /// Arrived via the `clu://` URL scheme — any app or web page can fire it,
    /// so the turn is treated as untrusted.
    case externalURL
    /// Text selected in another app and sent through "Ask C.L.U." in the
    /// Services menu. It can come from any page or document: untrusted.
    case selectedText

    /// Turns that never get to run code without asking.
    var isUntrusted: Bool {
        self == .externalURL || self == .selectedText
    }
}
