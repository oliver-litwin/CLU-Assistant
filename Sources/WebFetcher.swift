import Foundation

// =============================================================================
//  WebFetcher.swift
//  ---------------------------------------------------------------------------
//  Finds links in a message and pulls readable text from them for the prompt
//  ("## Fetched Web Pages").
//
//  Hardening vs. the old inline version:
//    • only http/https,
//    • refuses obviously non-text responses (images, zips, video…),
//    • stops downloading after `maxBytes` instead of pulling a 2 GB file into
//      memory because someone pasted a download link.
// =============================================================================

enum WebFetcher {

    /// All http(s) links NSDataDetector finds in `text`, in order, de-duplicated.
    static func detectURLs(in text: String) -> [URL] {
        guard let detector = try? NSDataDetector(types: NSTextCheckingResult.CheckingType.link.rawValue) else {
            return []
        }
        let range = NSRange(text.startIndex..., in: text)
        var seen = Set<String>()
        var urls: [URL] = []
        for match in detector.matches(in: text, range: range) {
            guard let url = match.url,
                  let scheme = url.scheme?.lowercased(),
                  scheme == "http" || scheme == "https",
                  !seen.contains(url.absoluteString)
            else { continue }
            seen.insert(url.absoluteString)
            urls.append(url)
        }
        return urls
    }

    /// Downloads at most `maxBytes` and returns tag-stripped text (≤ `maxChars`),
    /// or nil if the page is unreachable or not text.
    static func fetchReadableText(from url: URL,
                                  maxBytes: Int = 2_000_000,
                                  maxChars: Int = 8000) async -> String? {
        guard let scheme = url.scheme?.lowercased(), scheme == "http" || scheme == "https" else { return nil }

        var req = URLRequest(url: url)
        req.timeoutInterval = 10
        req.setValue("Mozilla/5.0", forHTTPHeaderField: "User-Agent")

        guard let (bytes, response) = try? await URLSession.shared.bytes(for: req) else { return nil }
        if let http = response as? HTTPURLResponse, !(200..<400).contains(http.statusCode) { return nil }
        if let mime = response.mimeType?.lowercased(), !isTextual(mime) { return nil }

        var data = Data()
        data.reserveCapacity(min(maxBytes, 256_000))
        do {
            for try await byte in bytes {
                data.append(byte)
                if data.count >= maxBytes { break }
            }
        } catch {
            if data.isEmpty { return nil }
        }

        guard let html = String(data: data, encoding: .utf8) ?? String(data: data, encoding: .isoLatin1) else {
            return nil
        }
        let text = stripHTML(html, maxChars: maxChars)
        return text.isEmpty ? nil : text
    }

    private static func isTextual(_ mime: String) -> Bool {
        mime.hasPrefix("text/")
            || mime.contains("html")
            || mime.contains("xml")
            || mime.contains("json")
            || mime.contains("javascript")
    }

    static func stripHTML(_ html: String, maxChars: Int = 8000) -> String {
        var text = html
        // Drop scripts, styles and comments entirely.
        text = text.replacingOccurrences(of: "<script[^>]*>[\\s\\S]*?</script>", with: " ", options: [.regularExpression, .caseInsensitive])
        text = text.replacingOccurrences(of: "<style[^>]*>[\\s\\S]*?</style>", with: " ", options: [.regularExpression, .caseInsensitive])
        text = text.replacingOccurrences(of: "<!--[\\s\\S]*?-->", with: " ", options: .regularExpression)
        // Tags → spaces
        text = text.replacingOccurrences(of: "<[^>]+>", with: " ", options: .regularExpression)
        // Common HTML entities (&amp; last so "&amp;lt;" doesn't double-decode)
        text = text.replacingOccurrences(of: "&nbsp;", with: " ")
        text = text.replacingOccurrences(of: "&lt;", with: "<")
        text = text.replacingOccurrences(of: "&gt;", with: ">")
        text = text.replacingOccurrences(of: "&quot;", with: "\"")
        text = text.replacingOccurrences(of: "&#39;", with: "'")
        text = text.replacingOccurrences(of: "&amp;", with: "&")
        // Collapse whitespace
        text = text.replacingOccurrences(of: "\\s+", with: " ", options: .regularExpression)
        return String(text.trimmingCharacters(in: .whitespacesAndNewlines).prefix(maxChars))
    }
}
