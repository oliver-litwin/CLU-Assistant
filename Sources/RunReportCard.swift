import SwiftUI

// =============================================================================
//  RunReportCard.swift
//  ---------------------------------------------------------------------------
//  How a RunReport looks in the chat: a compact card with what happened,
//  how long it took, and the output in a monospaced block. Long output is
//  folded to the first lines with a control to show the rest.
// =============================================================================

struct RunReportCard: View {
    let report: RunReport
    @State private var expanded = false

    private static let foldedLines = 14

    private var lines: [Substring] {
        report.body.split(separator: "\n", omittingEmptySubsequences: false)
    }
    private var isLong: Bool { lines.count > Self.foldedLines }
    private var shownBody: String {
        expanded || !isLong ? report.body : lines.prefix(Self.foldedLines).joined(separator: "\n")
    }
    private var hasOutput: Bool {
        let trimmed = report.body.trimmingCharacters(in: .whitespacesAndNewlines)
        return !trimmed.isEmpty && trimmed != "(no output)"
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            header
            if report.didRun {
                Divider().opacity(0.6)
                outputBlock
            } else if !report.body.isEmpty {
                Text(report.body)
                    .font(.callout)
                    .foregroundColor(.cluMuted)
                    .fixedSize(horizontal: false, vertical: true)
                    .textSelection(.enabled)
                    .padding(.horizontal, 14).padding(.bottom, 12)
            }
            if !report.refused.isEmpty {
                Label {
                    Text("The sandbox refused: " + report.refused.joined(separator: ", "))
                } icon: {
                    Image(systemName: "hand.raised")
                }
                .font(.caption)
                .foregroundColor(.cluMuted)
                .padding(.horizontal, 14).padding(.bottom, 10)
            }
        }
        .background(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(Color.cluInk.opacity(0.04))
                .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .strokeBorder(Color.cluInk.opacity(0.10), lineWidth: 1))
        )
        .frame(maxWidth: 640, alignment: .leading)
        .accessibilityElement(children: .contain)
        .accessibilityLabel(accessibilitySummary)
    }

    // MARK: Parts

    private var header: some View {
        HStack(spacing: 8) {
            Image(systemName: symbol)
                .font(.callout.weight(.semibold))
                .foregroundStyle(tint)
                .accessibilityHidden(true)
            Text(title)
                .font(.callout.weight(.semibold))
                .foregroundColor(.cluInk)
            Spacer(minLength: 8)
            if let meta {
                Text(meta)
                    .font(.caption.monospacedDigit())
                    .foregroundColor(.cluMuted)
            }
            if report.didRun && hasOutput {
                CopyActionButton(text: report.body)
                    .help("Copy output")
            }
        }
        .padding(.leading, 14).padding(.trailing, 6).padding(.vertical, 6)
        .frame(minHeight: 38)
    }

    private var outputBlock: some View {
        VStack(alignment: .leading, spacing: 6) {
            if hasOutput {
                Text(shownBody)
                    .font(.system(.callout, design: .monospaced))
                    .foregroundColor(.cluInk.opacity(0.9))
                    .lineSpacing(2)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .textSelection(.enabled)
                if isLong {
                    Button(expanded ? "Show less" : "Show all \(lines.count) lines") {
                        withAnimation(.easeInOut(duration: 0.15)) { expanded.toggle() }
                    }
                    .buttonStyle(.plain)
                    .font(.caption.weight(.medium))
                    .foregroundColor(.cluMuted)
                }
            } else {
                Text("No output")
                    .font(.callout.italic())
                    .foregroundColor(.cluMuted)
            }
        }
        .padding(.horizontal, 14).padding(.vertical, 10)
    }

    // MARK: Wording

    private var title: String {
        switch report.status {
        case .succeeded:     return "\(report.language) output"
        case .failed:        return "\(report.language) failed"
        case .couldNotStart: return "Didn't start"
        case .blocked:       return "Not run"
        case .declined:      return "Not run: you declined"
        }
    }

    private var meta: String? {
        switch report.status {
        case .succeeded, .failed:
            var parts: [String] = []
            if let code = report.exitCode, report.status == .failed { parts.append("exit \(code)") }
            if let duration = report.duration { parts.append(RunReport.format(duration)) }
            return parts.isEmpty ? nil : parts.joined(separator: " · ")
        case .couldNotStart, .blocked, .declined:
            return report.language == "code" ? nil : report.language
        }
    }

    private var symbol: String {
        switch report.status {
        case .succeeded:     return "checkmark.circle.fill"
        case .failed:        return "exclamationmark.triangle.fill"
        case .couldNotStart: return "exclamationmark.triangle.fill"
        case .blocked:       return "hand.raised.fill"
        case .declined:      return "xmark.circle"
        }
    }

    private var tint: Color {
        switch report.status {
        case .succeeded:              return .green
        case .failed, .couldNotStart: return .orange
        case .blocked, .declined:     return .cluMuted
        }
    }

    private var accessibilitySummary: String {
        var parts = [title]
        if let meta { parts.append(meta) }
        if report.didRun { parts.append(hasOutput ? "Output: \(report.body.prefix(400))" : "No output") }
        else if !report.body.isEmpty { parts.append(report.body) }
        return parts.joined(separator: ". ")
    }
}
