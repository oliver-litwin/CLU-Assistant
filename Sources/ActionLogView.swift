import SwiftUI
import AppKit
import Combine

// =============================================================================
//  ActionLogView.swift
//  ---------------------------------------------------------------------------
//  Settings > Permissions > Action log > View: the log in plain language,
//  newest first, with filters and a search, and the chain check at the top.
//  Read-only: nothing here can change the log.
// =============================================================================

struct ActionLogView: View {
    @Environment(\.dismiss) private var dismiss

    @State private var rows: [Row] = []
    @State private var verification: ActionLog.Verification?
    @State private var filter: Filter = .all
    @State private var query = ""

    static let limit = 2000

    enum Filter: String, CaseIterable, Identifiable {
        case all = "All", runs = "Runs", permissions = "Permissions", refusals = "Refusals"
        var id: String { rawValue }

        func includes(_ event: String) -> Bool {
            switch self {
            case .all:         return true
            case .runs:        return ["proposal", "execution", "tool-read"].contains(event)
            case .permissions: return ["approval", "grant", "reprompt", "revocation", "expiry"].contains(event)
            case .refusals:    return ["denial", "block"].contains(event)
            }
        }
    }

    /// One entry, with its wording worked out once when the log is read.
    struct Row: Identifiable {
        let entry: ActionLogEntry
        let date: Date?
        let scope: [String]
        var id: Int { entry.seq }

        init(_ entry: ActionLogEntry) {
            self.entry = entry
            date = ISO8601DateFormatter().date(from: entry.time)
            scope = entry.scope.map { Capability(logDescription: $0)?.plainDescription() ?? $0 }
        }

        func matches(_ query: String) -> Bool {
            let q = query.trimmingCharacters(in: .whitespaces)
            guard !q.isEmpty else { return true }
            return ([entry.event, entry.action ?? "", entry.outcome, entry.detail ?? ""] + scope)
                .contains { $0.localizedCaseInsensitiveContains(q) }
        }
    }

    private var shown: [Row] {
        rows.filter { filter.includes($0.entry.event) && $0.matches(query) }
    }

    var body: some View {
        VStack(spacing: 0) {
            header
            Divider()
            if shown.isEmpty {
                VStack(spacing: 8) {
                    Image(systemName: "list.bullet.rectangle")
                        .font(.largeTitle).foregroundColor(.cluMuted)
                    Text(rows.isEmpty ? "Nothing has been recorded yet." : "No entries match.")
                        .foregroundColor(.cluMuted)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                List(shown) { row in
                    ActionLogRow(row: row)
                        .listRowSeparator(.visible)
                }
                .listStyle(.inset)
            }
            Divider()
            footer
        }
        .frame(minWidth: 680, idealWidth: 760, minHeight: 460, idealHeight: 620)
        .onAppear(perform: reload)
        .onReceive(NotificationCenter.default.publisher(for: ActionLog.didAppend)
                    .debounce(for: .milliseconds(300), scheduler: RunLoop.main)) { _ in reload() }
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 10) {
                Image(systemName: verification?.isIntact == false ? "exclamationmark.triangle.fill" : "checkmark.seal")
                    .font(.title3)
                    .foregroundStyle(verification?.isIntact == false ? Color.orange : Color.cluInk)
                VStack(alignment: .leading, spacing: 2) {
                    Text("Action log").font(.headline)
                    Text(verification?.summary ?? "Checking\u{2026}")
                        .font(.callout)
                        .foregroundColor(verification?.isIntact == false ? .orange : .cluMuted)
                }
                Spacer()
                if rows.count >= Self.limit {
                    Text("Newest \(Self.limit) shown").font(.caption).foregroundColor(.cluMuted)
                }
            }
            HStack(spacing: 10) {
                Picker("Show", selection: $filter) {
                    ForEach(Filter.allCases) { Text($0.rawValue).tag($0) }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .frame(maxWidth: 360)
                TextField("Search", text: $query)
                    .textFieldStyle(.roundedBorder)
            }
        }
        .padding(16)
    }

    private var footer: some View {
        HStack {
            Text("Each entry carries a hash of the one before it, so an edit, a removal or a reordering shows up when you verify.")
                .font(.caption)
                .foregroundColor(.cluMuted)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 12)
            Button("Show in Finder") {
                NSWorkspace.shared.activateFileViewerSelecting([ActionLog.shared.url])
            }
            Button("Verify") { verification = ActionLog.shared.verify() }
            Button("Done") { dismiss() }
                .keyboardShortcut(.defaultAction)
        }
        .padding(12)
    }

    private func reload() {
        let entries = (try? ActionLog.shared.readEntries()) ?? []
        rows = entries.suffix(Self.limit).reversed().map(Row.init)
        verification = ActionLog.shared.verify()
    }
}

private struct ActionLogRow: View {
    let row: ActionLogView.Row

    private static let timeFormat: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "d MMM, HH:mm:ss"
        return f
    }()

    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: symbol)
                .font(.callout)
                .foregroundStyle(tint)
                .frame(width: 18)
                .padding(.top, 1)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 3) {
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    Text(label).font(.callout.weight(.semibold))
                    if let action = row.entry.action {
                        Text(action).font(.callout).foregroundColor(.cluMuted)
                    }
                    Spacer(minLength: 8)
                    Text(row.date.map { Self.timeFormat.string(from: $0) } ?? row.entry.time)
                        .font(.caption.monospacedDigit())
                        .foregroundColor(.cluMuted)
                    Text("#\(row.entry.seq)")
                        .font(.caption.monospacedDigit())
                        .foregroundColor(.cluMuted.opacity(0.7))
                }
                ForEach(row.scope, id: \.self) { line in
                    Text(line).font(.caption).foregroundColor(.cluInk.opacity(0.8))
                }
                if let detail = detailText {
                    Text(detail)
                        .font(row.entry.event == "proposal" ? .system(.caption, design: .monospaced) : .caption)
                        .foregroundColor(.cluMuted)
                        .lineLimit(4)
                        .textSelection(.enabled)
                }
            }
        }
        .padding(.vertical, 4)
        .accessibilityElement(children: .combine)
    }

    private var label: String {
        switch row.entry.event {
        case "proposal":   return "Asked to run"
        case "approval":   return row.entry.outcome == "automatic" ? "Ran without asking" : "You allowed"
        case "denial":     return "You declined"
        case "block":      return "Blocked"
        case "execution":  return "Ran"
        case "reprompt":   return "Needed more access"
        case "grant":      return "Permission granted"
        case "revocation": return "Permission revoked"
        case "expiry":     return "Permission expired"
        case "tool-read":  return "File tool"
        default:           return row.entry.event.capitalized
        }
    }

    private var detailText: String? {
        var parts: [String] = []
        switch row.entry.event {
        case "execution", "block", "tool-read":
            parts.append(row.entry.outcome)
        case "proposal":
            parts.append("Risk: \(row.entry.outcome)")
        default:
            break
        }
        if let detail = row.entry.detail, !detail.isEmpty { parts.append(detail) }
        return parts.isEmpty ? nil : parts.joined(separator: " · ")
    }

    private var symbol: String {
        switch row.entry.event {
        case "proposal":   return "text.bubble"
        case "approval":   return "checkmark.circle"
        case "denial":     return "xmark.circle"
        case "block":      return "hand.raised.fill"
        case "execution":  return "play.circle"
        case "reprompt":   return "arrow.uturn.forward.circle"
        case "grant":      return "key"
        case "revocation": return "minus.circle"
        case "expiry":     return "clock"
        case "tool-read":  return "doc.text.magnifyingglass"
        default:           return "circle"
        }
    }

    private var tint: Color {
        switch row.entry.event {
        case "denial", "block": return .orange
        case "execution":       return row.entry.outcome == "exit 0" ? .green : .orange
        default:                return .cluInk
        }
    }
}
