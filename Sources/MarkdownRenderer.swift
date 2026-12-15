import SwiftUI
import AppKit
import WebKit

// MARK: - Top-level renderer

struct MarkdownRenderer: View {
    let text: String
    var onRun: ((String, String) -> Void)? = nil

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            ForEach(Array(parseSegments(text).enumerated()), id: \.offset) { _, seg in
                segmentView(seg)
            }
        }
        .fixedSize(horizontal: false, vertical: true)
    }

    @ViewBuilder
    private func segmentView(_ seg: Segment) -> some View {
        switch seg {
        case .prose(let s):
            ProseView(text: s)
        case .code(let l, let c):
            codeView(language: l, code: c)
        }
    }

    @ViewBuilder
    private func codeView(language: String, code: String) -> some View {
        let lang = language.lowercased()
        if lang == "mermaid" {
            MermaidView(code: code)
                .frame(minHeight: 220)
                .clipShape(RoundedRectangle(cornerRadius: 10))
                .overlay(RoundedRectangle(cornerRadius: 10)
                    .strokeBorder(Color.cluInk.opacity(0.10), lineWidth: 1))
        } else if lang == "latex" || lang == "tex" || lang == "math" {
            LatexView(code: code)
                .frame(minHeight: 60)
                .clipShape(RoundedRectangle(cornerRadius: 10))
                .overlay(RoundedRectangle(cornerRadius: 10)
                    .strokeBorder(Color.cluInk.opacity(0.10), lineWidth: 1))
        } else {
            CodeBlockView(language: language, code: code, onRun: onRun)
        }
    }

    // MARK: - Parsing

    enum Segment {
        case prose(String)
        case code(language: String, content: String)
    }

    private func parseSegments(_ raw: String) -> [Segment] {
        var result: [Segment] = []
        var remaining = raw

        while !remaining.isEmpty {
            let codeOpen = remaining.range(of: "```")
            let mathOpen = remaining.range(of: "$$")

            // Determine what comes first: fenced code block or $$ math
            let hasMathFirst: Bool
            if let co = codeOpen, let mo = mathOpen {
                hasMathFirst = mo.lowerBound < co.lowerBound
            } else {
                hasMathFirst = mathOpen != nil && codeOpen == nil
            }

            if hasMathFirst, let dOpen = mathOpen {
                let afterDollar = String(remaining[dOpen.upperBound...])
                if let dClose = afterDollar.range(of: "$$") {
                    let before = String(remaining[..<dOpen.lowerBound])
                    if !before.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                        result.append(.prose(before))
                    }
                    let math = String(afterDollar[..<dClose.lowerBound])
                    result.append(.code(language: "math", content: math))
                    remaining = String(afterDollar[dClose.upperBound...])
                    if remaining.hasPrefix("\n") { remaining = String(remaining.dropFirst()) }
                    continue
                }
                // No closing $$ — fall through to treat as prose
            }

            // Standard fenced code blocks
            guard let openRange = codeOpen else {
                if !remaining.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    result.append(.prose(remaining))
                }
                break
            }

            let before = String(remaining[..<openRange.lowerBound])
            if !before.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                result.append(.prose(before))
            }

            var tail = String(remaining[openRange.upperBound...])

            let lang: String
            if let nl = tail.firstIndex(of: "\n") {
                lang = String(tail[..<nl]).trimmingCharacters(in: .whitespaces)
                tail = String(tail[tail.index(after: nl)...])
            } else {
                lang = ""
            }

            if let closeRange = tail.range(of: "\n```") {
                let code = String(tail[..<closeRange.lowerBound])
                result.append(.code(language: lang, content: code))
                remaining = String(tail[closeRange.upperBound...])
                if remaining.hasPrefix("\n") { remaining = String(remaining.dropFirst()) }
            } else if let closeRange = tail.range(of: "```") {
                let code = String(tail[..<closeRange.lowerBound]).trimmingCharacters(in: .newlines)
                result.append(.code(language: lang, content: code))
                remaining = String(tail[closeRange.upperBound...])
            } else {
                result.append(.prose("```" + (lang.isEmpty ? "" : lang + "\n") + tail))
                break
            }
        }

        return result.isEmpty ? [.prose(raw)] : result
    }
}

// MARK: - Prose (block + inline markdown)

/// Renders headings, bullet/numbered lists, quotes, rules and paragraphs.
///
/// The old version fed the whole prose segment to `AttributedString(markdown:)`
/// with full block parsing. SwiftUI's `Text` ignores block structure, so list
/// items and paragraphs ran together into one line. Now blocks are split
/// here and only inline syntax (bold, italic, code, links) is parsed.
struct ProseView: View {
    let text: String

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            ForEach(Array(ProseBlock.parse(text).enumerated()), id: \.offset) { _, block in
                blockView(block)
            }
        }
        .foregroundColor(.cluText)
        .lineSpacing(5)
        .fixedSize(horizontal: false, vertical: true)
    }

    @ViewBuilder
    private func blockView(_ block: ProseBlock) -> some View {
        switch block {
        case .heading(let level, let content):
            inline(content)
                .font(.system(size: level == 1 ? 21 : (level == 2 ? 18 : 16), weight: .semibold))
                .padding(.top, 4)

        case .paragraph(let content):
            inline(content)
                .font(.system(size: 15))

        case .bullet(let depth, let content):
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text("•")
                    .font(.system(size: 15))
                    .foregroundColor(Color.cluInk.opacity(0.55))
                inline(content)
                    .font(.system(size: 15))
            }
            .padding(.leading, CGFloat(depth) * 16)

        case .numbered(let depth, let marker, let content):
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text(marker)
                    .font(.system(size: 14, weight: .medium, design: .monospaced))
                    .foregroundColor(Color.cluInk.opacity(0.55))
                inline(content)
                    .font(.system(size: 15))
            }
            .padding(.leading, CGFloat(depth) * 16)

        case .quote(let content):
            HStack(alignment: .top, spacing: 10) {
                Rectangle()
                    .fill(Color.cluInk.opacity(0.25))
                    .frame(width: 2)
                inline(content)
                    .font(.system(size: 15))
                    .foregroundColor(Color.cluInk.opacity(0.7))
            }
            .fixedSize(horizontal: false, vertical: true)

        case .rule:
            Rectangle()
                .fill(Color.cluInk.opacity(0.12))
                .frame(height: 1)
                .padding(.vertical, 4)
        }
    }

    private func inline(_ s: String) -> Text {
        let options = AttributedString.MarkdownParsingOptions(interpretedSyntax: .inlineOnlyPreservingWhitespace)
        if let attributed = try? AttributedString(markdown: s, options: options) {
            return Text(attributed)
        }
        return Text(s)
    }
}

/// Block-level structure of a prose segment (code fences are handled earlier).
enum ProseBlock {
    case heading(level: Int, text: String)
    case paragraph(String)
    case bullet(depth: Int, text: String)
    case numbered(depth: Int, marker: String, text: String)
    case quote(String)
    case rule

    static func parse(_ raw: String) -> [ProseBlock] {
        var blocks: [ProseBlock] = []
        var paragraph: [String] = []

        func flushParagraph() {
            let joined = paragraph.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
            if !joined.isEmpty { blocks.append(.paragraph(joined)) }
            paragraph.removeAll()
        }

        for rawLine in raw.components(separatedBy: "\n") {
            let line = rawLine.trimmingCharacters(in: .whitespaces)
            let indent = rawLine.prefix { $0 == " " || $0 == "\t" }.count
            let depth = min(indent / 2, 4)

            if line.isEmpty {
                flushParagraph()
                continue
            }
            if let h = heading(line) {
                flushParagraph(); blocks.append(h); continue
            }
            if isRule(line) {
                flushParagraph(); blocks.append(.rule); continue
            }
            if line == ">" || line.hasPrefix("> ") {
                flushParagraph()
                blocks.append(.quote(String(line.dropFirst(line == ">" ? 1 : 2))))
                continue
            }
            if let item = bullet(line) {
                flushParagraph(); blocks.append(.bullet(depth: depth, text: item)); continue
            }
            if let item = numbered(line) {
                flushParagraph(); blocks.append(.numbered(depth: depth, marker: item.marker, text: item.text)); continue
            }
            paragraph.append(line)
        }
        flushParagraph()
        return blocks
    }

    private static func heading(_ line: String) -> ProseBlock? {
        let hashes = line.prefix { $0 == "#" }.count
        guard (1...6).contains(hashes), line.count > hashes else { return nil }
        let rest = line.dropFirst(hashes)
        guard rest.first == " " else { return nil }
        return .heading(level: hashes, text: rest.trimmingCharacters(in: .whitespaces))
    }

    private static func isRule(_ line: String) -> Bool {
        let compact = line.replacingOccurrences(of: " ", with: "")
        guard compact.count >= 3, let first = compact.first, "-*_".contains(first) else { return false }
        return compact.allSatisfy { $0 == first }
    }

    private static func bullet(_ line: String) -> String? {
        for marker in ["- ", "* ", "+ ", "• "] where line.hasPrefix(marker) {
            return String(line.dropFirst(marker.count))
        }
        return nil
    }

    private static func numbered(_ line: String) -> (marker: String, text: String)? {
        let digits = line.prefix { $0.isNumber }
        guard !digits.isEmpty, digits.count <= 3 else { return nil }
        let afterDigits = line.dropFirst(digits.count)
        guard let punct = afterDigits.first, punct == "." || punct == ")" else { return nil }
        let afterPunct = afterDigits.dropFirst()
        guard afterPunct.first == " " else { return nil }
        return (marker: String(digits) + String(punct),
                text: afterPunct.trimmingCharacters(in: .whitespaces))
    }
}

// MARK: - Code Block

struct CodeBlockView: View {
    let language: String
    let code: String
    var onRun: ((String, String) -> Void)? = nil
    @State private var copied = false
    @State private var runHovered = false

    private var isExecutable: Bool {
        CodeLanguages.executable.contains(language.lowercased())
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            // Header bar
            HStack(spacing: 6) {
                if !language.isEmpty {
                    Text(language)
                        .font(.system(size: 11, weight: .medium, design: .monospaced))
                        .foregroundColor(.cluMuted)
                }
                Spacer()

                // Run button — only for executable languages
                if isExecutable, let onRun = onRun {
                    Button {
                        onRun(language, code)
                    } label: {
                        HStack(spacing: 4) {
                            Image(systemName: "play.fill")
                                .font(.system(size: 8.5, weight: .bold))
                            Text("Run")
                                .font(.system(size: 11, weight: .medium))
                        }
                        .foregroundColor(runHovered ? .cluInk : Color.cluInk.opacity(0.70))
                        .padding(.horizontal, 9)
                        .padding(.vertical, 4)
                        .background(
                            RoundedRectangle(cornerRadius: 5).fill(Color.clear)
                                .background(VisualEffectView(material: .popover, blendingMode: .behindWindow).clipShape(RoundedRectangle(cornerRadius: 5)))
                                .overlay(RoundedRectangle(cornerRadius: 5).fill(Color.cluInk.opacity(runHovered ? 0.15 : 0.07)))
                                .overlay(RoundedRectangle(cornerRadius: 5).strokeBorder(Color.cluInk.opacity(runHovered ? 0.25 : 0.12)))
                        )
                    }
                    .buttonStyle(.plain)
                    .onHover { runHovered = $0 }
                    .animation(.easeInOut(duration: 0.1), value: runHovered)
                }

                // Copy button
                Button {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(code, forType: .string)
                    withAnimation(.easeInOut(duration: 0.12)) { copied = true }
                    DispatchQueue.main.asyncAfter(deadline: .now() + 2) {
                        withAnimation { copied = false }
                    }
                } label: {
                    HStack(spacing: 4) {
                        Image(systemName: copied ? "checkmark" : "doc.on.doc")
                            .font(.system(size: 10))
                        Text(copied ? "Copied" : "Copy")
                            .font(.system(size: 11))
                    }
                    .foregroundColor(copied ? .cluAccent : .cluMuted)
                }
                .buttonStyle(.plain)
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 8)
            .background(Color(white: 0.16))

            Divider().overlay(Color.cluInk.opacity(0.05))

            // Code body — syntax-highlighted
            ScrollView(.horizontal, showsIndicators: false) {
                SyntaxHighlightedCode(code: code, language: language)
                    .padding(14)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            .background(Color(white: 0.10))
        }
        .clipShape(RoundedRectangle(cornerRadius: 10))
        .overlay(
            RoundedRectangle(cornerRadius: 10)
                .strokeBorder(Color.cluInk.opacity(0.10), lineWidth: 1)
        )
        .environment(\.colorScheme, .dark)   // code panel stays dark in Light appearance too
    }
}

// MARK: - Syntax Highlighted Code View

struct SyntaxHighlightedCode: View {
    let code: String
    let language: String

    var body: some View {
        if let attr = syntaxHighlight(code: code, language: language),
           let swiftAttr = try? AttributedString(attr, including: \.appKit) {
            Text(swiftAttr)
                .font(.system(size: 12.5, design: .monospaced))
                .lineSpacing(3)
                .textSelection(.enabled)
        } else {
            Text(code)
                .font(.system(size: 12.5, design: .monospaced))
                .foregroundColor(Color(white: 0.82))
                .lineSpacing(3)
                .textSelection(.enabled)
        }
    }

    // MARK: - B&W regex-based highlighter

    private func syntaxHighlight(code: String, language: String) -> NSAttributedString? {
        let base = NSMutableAttributedString(string: code)
        let fullRange = NSRange(code.startIndex..., in: code)

        // Base text color — medium white
        base.addAttribute(.foregroundColor, value: NSColor(white: 0.82, alpha: 1), range: fullRange)
        base.addAttribute(.font, value: NSFont.monospacedSystemFont(ofSize: 12.5, weight: .regular), range: fullRange)

        let lang = language.lowercased()

        // ── Comment patterns ──────────────────────────────────────────
        var commentPatterns: [String] = []
        if ["bash", "sh", "shell", "zsh", "python", "python3", "ruby", "rb"].contains(lang) {
            commentPatterns.append(#"#[^\n]*"#)
        }
        if ["swift", "javascript", "js", "typescript", "ts", "go", "rust", "rs", "c", "cpp", "java", "kotlin"].contains(lang) {
            commentPatterns.append(#"//[^\n]*"#)
            commentPatterns.append(#"/\*[\s\S]*?\*/"#)
        }
        if ["html", "xml"].contains(lang) {
            commentPatterns.append(#"<!--[\s\S]*?-->"#)
        }
        if ["css"].contains(lang) {
            commentPatterns.append(#"/\*[\s\S]*?\*/"#)
        }
        for pattern in commentPatterns {
            applyStyle(to: base, code: code, pattern: pattern,
                       color: NSColor(white: 0.42, alpha: 1), italic: true)
        }

        // ── String literals ───────────────────────────────────────────
        let stringPatterns = [
            #"\"\"\"[\s\S]*?\"\"\""#,   // triple-quote
            #"\"(?:[^\"\\]|\\.)*\""#,   // double-quoted
            #"'(?:[^'\\]|\\.)*'"#,      // single-quoted
            #"`[^`]*`"#                 // backtick (JS template lite)
        ]
        for pattern in stringPatterns {
            applyStyle(to: base, code: code, pattern: pattern,
                       color: NSColor(white: 0.62, alpha: 1))
        }

        // ── Keywords ──────────────────────────────────────────────────
        let keywords: [String]
        switch lang {
        case "swift":
            keywords = ["import","let","var","func","class","struct","enum","protocol","extension","return","if","else","guard","for","in","while","do","try","catch","throw","throws","async","await","self","super","init","deinit","override","final","public","private","internal","fileprivate","open","static","lazy","weak","unowned","true","false","nil","some","any","where","typealias","associatedtype","subscript","mutating","inout","@main","@Published","@State","@Binding","@ObservedObject","@StateObject","@AppStorage","@Environment"]
        case "python", "python3":
            keywords = ["import","from","as","def","class","return","if","elif","else","for","in","while","try","except","finally","raise","with","pass","break","continue","and","or","not","is","True","False","None","lambda","yield","async","await","global","nonlocal","del","assert"]
        case "javascript", "js", "typescript", "ts":
            keywords = ["const","let","var","function","class","return","if","else","for","in","of","while","do","try","catch","finally","throw","import","export","default","from","async","await","new","this","super","extends","implements","typeof","instanceof","true","false","null","undefined","void","delete","break","continue","switch","case","yield","static","get","set","type","interface","enum"]
        case "bash", "sh", "shell", "zsh":
            keywords = ["if","then","else","elif","fi","for","in","do","done","while","until","case","esac","function","return","exit","local","export","readonly","echo","source","break","continue","set","unset","shift","eval","exec","trap","read"]
        case "applescript":
            keywords = ["tell","end","to","of","set","get","return","if","then","else","repeat","with","times","while","until","using terms from","my","it","me","result","error","try","on","property","global","local","and","or","not","in","as","is","the"]
        case "go":
            keywords = ["package","import","func","var","const","type","struct","interface","return","if","else","for","range","switch","case","default","break","continue","go","defer","chan","select","map","make","new","nil","true","false","error","string","int","bool","byte","rune","float64","float32"]
        case "rust", "rs":
            keywords = ["fn","let","mut","const","struct","enum","impl","trait","pub","use","mod","return","if","else","for","in","while","loop","match","break","continue","self","Self","super","async","await","true","false","None","Some","Ok","Err","Box","Vec","String","bool","i32","u32","i64","u64","usize","str"]
        default:
            keywords = []
        }

        if !keywords.isEmpty {
            let kw = keywords.map { NSRegularExpression.escapedPattern(for: $0) }.joined(separator: "|")
            applyStyle(to: base, code: code, pattern: "\\b(\(kw))\\b",
                       color: NSColor(white: 1.0, alpha: 0.90), bold: true)
        }

        // ── Numbers ───────────────────────────────────────────────────
        applyStyle(to: base, code: code, pattern: #"\b\d+(\.\d+)?\b"#,
                   color: NSColor(white: 0.72, alpha: 1))

        return base
    }

    private func applyStyle(
        to attr: NSMutableAttributedString,
        code: String,
        pattern: String,
        color: NSColor,
        bold: Bool = false,
        italic: Bool = false
    ) {
        guard let regex = try? NSRegularExpression(pattern: pattern, options: [.dotMatchesLineSeparators]) else { return }
        let range = NSRange(code.startIndex..., in: code)
        for match in regex.matches(in: code, range: range) {
            attr.addAttribute(.foregroundColor, value: color, range: match.range)
            let size: CGFloat = 12.5
            let font: NSFont
            if bold {
                font = NSFont.monospacedSystemFont(ofSize: size, weight: .semibold)
            } else if italic {
                let base = NSFont.monospacedSystemFont(ofSize: size, weight: .regular)
                font = NSFontManager.shared.convert(base, toHaveTrait: .italicFontMask)
            } else {
                font = NSFont.monospacedSystemFont(ofSize: size, weight: .regular)
            }
            attr.addAttribute(.font, value: font, range: match.range)
        }
    }
}

// MARK: - Web view helpers (shared by LaTeX + Mermaid)

/// Tracks the last HTML a web view loaded so SwiftUI re-renders (which happen
/// on every streamed token) don't reload the page and flicker.
final class WebViewLoadCache {
    var lastHTML: String = ""
}

/// Web views are main-thread objects; these helpers are only used from views.
@MainActor
enum WebEmbed {
    static func makeWebView() -> WKWebView {
        let prefs = WKWebpagePreferences()
        prefs.allowsContentJavaScript = true
        let config = WKWebViewConfiguration()
        config.defaultWebpagePreferences = prefs
        let webView = WKWebView(frame: .zero, configuration: config)
        webView.setValue(false, forKey: "drawsBackground")
        return webView
    }

    /// Encodes `s` as a JavaScript string literal (JSON), safe to embed in a
    /// <script> block. Model output can't break out of the string or the tag.
    nonisolated static func jsStringLiteral(_ s: String) -> String {
        guard let data = try? JSONEncoder().encode(s),
              let json = String(data: data, encoding: .utf8)
        else { return "\"\"" }
        return json
            .replacingOccurrences(of: "</", with: "<\\/")
            .replacingOccurrences(of: "\u{2028}", with: "\\u2028")
            .replacingOccurrences(of: "\u{2029}", with: "\\u2029")
    }

    nonisolated static func htmlEscape(_ s: String) -> String {
        s.replacingOccurrences(of: "&", with: "&amp;")
         .replacingOccurrences(of: "<", with: "&lt;")
         .replacingOccurrences(of: ">", with: "&gt;")
    }

    static func load(_ html: String, into webView: WKWebView, cache: WebViewLoadCache) {
        guard html != cache.lastHTML else { return }
        cache.lastHTML = html
        webView.loadHTMLString(html, baseURL: nil)
    }
}

// MARK: - LaTeX View (KaTeX)

struct LatexView: NSViewRepresentable {
    let code: String

    func makeCoordinator() -> WebViewLoadCache { WebViewLoadCache() }

    func makeNSView(context: Context) -> WKWebView {
        WebEmbed.makeWebView()
    }

    func updateNSView(_ webView: WKWebView, context: Context) {
        // Passed as a JSON string literal — the old template-literal version
        // let `${...}` in model output execute as JavaScript.
        let mathLiteral = WebEmbed.jsStringLiteral(code)
        let html = """
        <!DOCTYPE html>
        <html>
        <head>
        <meta charset="utf-8">
        <link rel="stylesheet" href="https://cdn.jsdelivr.net/npm/katex@0.16.9/dist/katex.min.css">
        <script src="https://cdn.jsdelivr.net/npm/katex@0.16.9/dist/katex.min.js"></script>
        <style>
        * { box-sizing: border-box; margin: 0; padding: 0; }
        body { background: transparent; color: #fff; font-size: 15px; padding: 16px; display: flex; justify-content: center; }
        .katex { color: #fff; }
        </style>
        </head>
        <body>
        <div id="math"></div>
        <script>
        katex.render(\(mathLiteral), document.getElementById('math'), {
            displayMode: true,
            throwOnError: false
        });
        </script>
        </body>
        </html>
        """
        WebEmbed.load(html, into: webView, cache: context.coordinator)
    }
}

// MARK: - Mermaid Diagram View

struct MermaidView: NSViewRepresentable {
    let code: String

    func makeCoordinator() -> WebViewLoadCache { WebViewLoadCache() }

    func makeNSView(context: Context) -> WKWebView {
        WebEmbed.makeWebView()
    }

    func updateNSView(_ webView: WKWebView, context: Context) {
        // HTML-escaped: the old version inserted raw model output into the
        // page, so `<img onerror=...>` in a diagram ran as script. Mermaid
        // decodes the entities itself when it reads the diagram source.
        let escaped = WebEmbed.htmlEscape(code)
        let html = """
        <!DOCTYPE html>
        <html>
        <head>
        <meta charset="utf-8">
        <script src="https://cdn.jsdelivr.net/npm/mermaid@10/dist/mermaid.min.js"></script>
        <style>
        * { box-sizing: border-box; margin: 0; padding: 0; }
        body { background: transparent; display: flex; justify-content: center; align-items: flex-start; padding: 16px; }
        .mermaid { max-width: 100%; }
        svg { max-width: 100%; height: auto; }
        </style>
        </head>
        <body>
        <div class="mermaid" id="diagram">\(escaped)</div>
        <script>
        mermaid.initialize({
            startOnLoad: true,
            theme: 'dark',
            themeVariables: {
                background: 'transparent',
                primaryColor: '#333',
                primaryTextColor: '#fff',
                primaryBorderColor: '#666',
                lineColor: '#aaa',
                secondaryColor: '#1a1a1a',
                tertiaryColor: '#111'
            }
        });
        </script>
        </body>
        </html>
        """
        WebEmbed.load(html, into: webView, cache: context.coordinator)
    }
}
