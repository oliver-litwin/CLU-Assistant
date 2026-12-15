import Foundation

// =============================================================================
//  StyleProfile.swift
//  ---------------------------------------------------------------------------
//  "Write like me". The user pastes a few things they've written; the local
//  model turns them into short style notes; the notes are added to the system
//  prompt so drafts the user will send as themselves sound like them.
//  Only the notes are kept (0600, Application Support); samples are not.
// =============================================================================

enum StyleProfile {

    static let enabledKey = "clu.style.enabled"
    static let maxGuideLength = 1500
    static let minimumSampleLength = 300
    static let maxSampleLength = 8000

    static var fileURL: URL {
        SessionStore.directory.appendingPathComponent(DemoMode.isOn ? "style-demo.md" : "style.md")
    }

    static func load() -> String? {
        guard let text = try? String(contentsOf: fileURL, encoding: .utf8) else { return nil }
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }

    static func save(_ guide: String) throws {
        let trimmed = String(guide.trimmingCharacters(in: .whitespacesAndNewlines).prefix(maxGuideLength))
        try PrivateFile.write(trimmed, to: fileURL)
    }

    static func remove() {
        try? FileManager.default.removeItem(at: fileURL)
    }

    /// Section appended to the system prompt while the profile is on.
    static func promptSection(guide: String?, owner: String) -> String {
        guard let guide = guide?.trimmingCharacters(in: .whitespacesAndNewlines), !guide.isEmpty else { return "" }
        return """


        ## How \(owner) writes
        When drafting anything \(owner) will send or publish as themselves (emails, messages, posts, cover letters, replies), write it in their voice using these notes. Your own replies to \(owner) keep your normal style.

        \(guide)
        """
    }

    /// The instruction that turns samples into style notes.
    static func learningPrompt(samples: String) -> String {
        let body = String(samples.trimmingCharacters(in: .whitespacesAndNewlines).prefix(maxSampleLength))
        return """
        Below are writing samples by one person. Describe how they write so that another writer could imitate them.

        Cover: tone and formality; typical sentence and paragraph length; vocabulary, slang and spelling (for example British or American); punctuation and capitalisation habits; how they open and sign off; emoji use; anything they clearly avoid.

        Write 6 to 10 short bullet points, each starting with "- ". Describe habits only. Do not quote the samples and do not mention names, places or any facts about the person's life.

        <samples>
        \(body.replacingOccurrences(of: "</samples>", with: "</ samples>"))
        </samples>
        """
    }

    /// Keeps the bullet list and drops any chatter or thinking around it.
    static func cleanGuide(_ raw: String) -> String {
        let text = OllamaService.removingThinking(raw)
        let bulletPattern = "^\\s*(?:[-*\u{2022}]|\\d+[.)])\\s+"
        let bullets = text.components(separatedBy: .newlines).compactMap { line -> String? in
            guard let range = line.range(of: bulletPattern, options: .regularExpression) else { return nil }
            let item = line[range.upperBound...]
                .trimmingCharacters(in: .whitespaces)
                .replacingOccurrences(of: "**", with: "")
            return item.isEmpty ? nil : "- " + item
        }
        let result = bullets.count >= 3 ? bullets.prefix(12).joined(separator: "\n")
                                         : text.trimmingCharacters(in: .whitespacesAndNewlines)
        return String(result.prefix(maxGuideLength))
    }
}
