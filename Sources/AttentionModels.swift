import Foundation

// MARK: - Data models

struct MailItem: Identifiable {
    let id: String          // Gmail thread id
    var subject: String?
    var sender: String?     // raw "Name <email>" header value
    var snippet: String?
    var date: Date?
    var dupeCount: Int = 1
    var urgent: Bool = false
    var bucket: MailBucket = .worth

    var threadURL: URL {
        URL(string: "https://mail.google.com/mail/u/0/#all/\(id)")!
    }
}

struct DraftItem: Identifiable {
    let id: String
    var subject: String?
    var toRecipients: [String]
    var date: Date?

    static var draftsURL: URL { URL(string: "https://mail.google.com/mail/u/0/#drafts")! }
}

struct DriveFile: Identifiable {
    let id: String
    var title: String
    var modifiedTime: Date?
    var mimeType: String?
    var viewURL: URL?
}

enum MailBucket {
    case radar, finance, routine, worth
}

// MARK: - Sender parsing

struct SenderInfo {
    let email: String
    let name: String
    let domain: String
}

enum AttentionClassifier {
    // Ported 1:1 from the original claude.ai Attention Board artifact's JS,
    // tuned to this inbox. Edit these lists/patterns to retune — nothing
    // here calls any network or LLM, it's plain pattern matching.
    static let jobAlertDomains: Set<String> = [
        "starjobsuk.com", "talentxpert.uk", "jobmails.io", "higherin.com",
        "outsidespy.co.uk", "contractspy.co.uk", "glassdoor.com"
    ]
    static let promoDomains: Set<String> = [
        "uber.com", "email.playstation.com", "superprof.com", "thelondonlions.com",
        "foresters.com", "mail.ring.com", "botb.com", "email.claude.com"
    ]
    static let financeDomains: Set<String> = [
        "email.monzo.com", "monzo.com", "investengine.com", "revolut.com"
    ]

    private static let radarRegex = try! NSRegularExpression(
        pattern: "apprentice|placement|graduate (scheme|programme)|trainee|video interview|\\binterview\\b|assessment|application (received|information)|next stage|cyber ?security|information security|security analyst|ethical hacker|it contract|ir35",
        options: .caseInsensitive
    )
    private static let urgentRegex = try! NSRegularExpression(
        pattern: "\\btoday\\b|open now|applications open|closing (soon|today)|deadline|last chance|final (call|day)",
        options: .caseInsensitive
    )

    private static func matches(_ regex: NSRegularExpression, _ text: String) -> Bool {
        regex.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)) != nil
    }

    static func parseSender(_ raw: String?) -> SenderInfo {
        let raw = (raw ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        var email = raw
        var namePart = ""
        if let ltIdx = raw.firstIndex(of: "<"), let gtIdx = raw.firstIndex(of: ">"), ltIdx < gtIdx {
            email = String(raw[raw.index(after: ltIdx)..<gtIdx])
            namePart = String(raw[raw.startIndex..<ltIdx])
                .replacingOccurrences(of: "\"", with: "")
                .trimmingCharacters(in: .whitespacesAndNewlines)
        }
        email = email.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let domain = email.split(separator: "@").last.map(String.init) ?? ""
        let name = namePart.isEmpty ? (email.split(separator: "@").first.map(String.init) ?? email) : namePart
        return SenderInfo(email: email, name: name, domain: domain)
    }

    /// Returns the bucket + whether the item reads as time-sensitive.
    static func classify(subject: String?, snippet: String?, sender: String?) -> (bucket: MailBucket, urgent: Bool) {
        let s = parseSender(sender)
        let text = (subject ?? "") + " " + (snippet ?? "")
        let urgent = matches(urgentRegex, text)
        if financeDomains.contains(s.domain) { return (.finance, urgent) }
        if matches(radarRegex, text) { return (.radar, urgent) }
        if jobAlertDomains.contains(s.domain) || promoDomains.contains(s.domain) { return (.routine, urgent) }
        return (.worth, urgent)
    }

    /// Collapses items with the same (trimmed, lowercased) subject, keeping
    /// the most recent date/id and counting how many were folded in.
    static func dedupe(_ items: [MailItem]) -> [MailItem] {
        var byKey: [String: MailItem] = [:]
        var unkeyed: [MailItem] = []
        for item in items {
            let key = (item.subject ?? "").trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            if key.isEmpty {
                var copy = item
                copy.dupeCount = 1
                unkeyed.append(copy)
                continue
            }
            if var existing = byKey[key] {
                existing.dupeCount += 1
                if let newDate = item.date, let existingDate = existing.date, newDate > existingDate {
                    existing.date = newDate
                }
                byKey[key] = existing
            } else {
                var copy = item
                copy.dupeCount = 1
                byKey[key] = copy
            }
        }
        return Array(byKey.values) + unkeyed
    }
}

// MARK: - Time helpers

enum AttentionTime {
    static func timeAgo(_ date: Date?) -> String {
        guard let date else { return "" }
        let seconds = max(0, Date().timeIntervalSince(date))
        if seconds < 60 { return "just now" }
        let minutes = Int((seconds / 60).rounded())
        if minutes < 60 { return "\(minutes)m ago" }
        let hours = Int((Double(minutes) / 60).rounded())
        if hours < 24 { return "\(hours)h ago" }
        let days = Int((Double(hours) / 24).rounded())
        if days < 7 { return "\(days)d ago" }
        let weeks = Int((Double(days) / 7).rounded())
        if weeks < 5 { return "\(weeks)w ago" }
        let formatter = DateFormatter()
        formatter.dateFormat = "MMM d"
        return formatter.string(from: date)
    }

    static func daysAgo(_ date: Date?) -> Int {
        guard let date else { return 0 }
        return Int(Date().timeIntervalSince(date) / 86400)
    }
}
