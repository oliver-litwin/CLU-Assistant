import SwiftUI

// =============================================================================
//  DispatchConfirmView.swift
//  ---------------------------------------------------------------------------
//  The consent gate, made visible. When DispatchManager has a `pending` command,
//  present this sheet. It shows the user EXACTLY what will run, how risky it is,
//  and why — then waits for Approve / Deny. Styled in CLU's B&W liquid glass.
//
//  PRESENTATION: ContentView attaches `DispatchApprovalHost` (bottom of this
//  file) once at the root. It observes the DispatchManager owned by
//  ChatViewModel and presents this sheet whenever `pending` is set.
// =============================================================================

/// Invisible view that owns the approval sheet. Needed because ContentView
/// observes ChatViewModel, not the nested DispatchManager — without its own
/// @ObservedObject, changes to `pending` would never trigger the sheet.
struct DispatchApprovalHost: View {
    @ObservedObject var dispatch: DispatchManager

    var body: some View {
        Color.clear
            .frame(width: 0, height: 0)
            .allowsHitTesting(false)
            .sheet(item: $dispatch.pending) { _ in
                DispatchConfirmView(dispatch: dispatch)
            }
    }
}

struct DispatchConfirmView: View {
    @ObservedObject var dispatch: DispatchManager

    var body: some View {
        // Snapshot the pending command; if it clears mid-render we just show nothing.
        if let cmd = dispatch.pending {
            VStack(alignment: .leading, spacing: 0) {

                // Header: icon + title + risk badge --------------------------
                HStack(spacing: 12) {
                    Image(systemName: iconName(for: cmd.action))
                        .font(.system(size: 18, weight: .medium))
                        .foregroundColor(.cluInk)
                    VStack(alignment: .leading, spacing: 2) {
                        Text("CLU wants to run")
                            .font(.callout.weight(.medium))
                            .foregroundColor(.cluInk.opacity(0.55))
                        Text(cmd.action.kind)
                            .font(.system(size: 16, weight: .semibold))
                            .foregroundColor(.cluInk)
                    }
                    Spacer()
                    riskBadge(cmd.risk)
                }
                .padding(20)

                Rectangle().fill(Color.cluInk.opacity(0.10)).frame(height: 1)

                // Rationale --------------------------------------------------
                if !cmd.rationale.isEmpty {
                    Text(cmd.rationale)
                        .font(.body)
                        .foregroundColor(.cluInk.opacity(0.7))
                        .fixedSize(horizontal: false, vertical: true)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.horizontal, 20).padding(.top, 16)
                }

                // The exact payload — monospaced, scrollable, unambiguous ----
                ScrollView {
                    Text(cmd.action.payload)
                        .font(.system(size: 12.5, weight: .regular, design: .monospaced))
                        .foregroundColor(.cluInk)
                        .textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(14)
                }
                .frame(maxHeight: 200)
                .background(
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .fill(Color.cluPaper.opacity(0.55))
                        .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous)
                            .strokeBorder(Color.cluInk.opacity(0.12)))
                )
                .padding(.horizontal, 20).padding(.top, 14)

                // High-risk explicit warning ---------------------------------
                if cmd.risk == .high {
                    HStack(spacing: 8) {
                        Image(systemName: "exclamationmark.triangle.fill")
                            .font(.callout)
                            .accessibilityLabel("Warning")
                        Text("This can modify or delete data, or change system state. Read it carefully.")
                            .font(.callout.weight(.medium))
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    .foregroundColor(.cluInk)
                    .padding(12)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(RoundedRectangle(cornerRadius: 8).fill(Color.cluInk.opacity(0.08)))
                    .padding(.horizontal, 20).padding(.top, 12)
                }

                // Actions ----------------------------------------------------
                HStack(spacing: 12) {
                    Spacer()
                    Button { dispatch.deny() } label: {
                        Text("Deny")
                            .font(.body.weight(.medium))
                            .foregroundColor(.cluInk.opacity(0.85))
                            .padding(.horizontal, 20).padding(.vertical, 9)
                            .background(Capsule().strokeBorder(Color.cluInk.opacity(0.25)))
                    }
                    .buttonStyle(.plain)
                    .keyboardShortcut(.cancelAction)   // Esc denies — safe default

                    Button { dispatch.approve() } label: {
                        Text(cmd.risk == .high ? "Approve Anyway" : "Approve")
                            .font(.body.weight(.semibold))
                            .foregroundColor(.cluPaper)
                            .padding(.horizontal, 20).padding(.vertical, 9)
                            .background(Capsule().fill(Color.cluInk))
                    }
                    .buttonStyle(.plain)
                    // Deliberately NOT the default action for high-risk commands,
                    // so a stray Return can't approve something destructive.
                    .keyboardShortcut(cmd.risk == .high ? nil : KeyboardShortcut.defaultAction)
                }
                .padding(20)
            }
            .frame(width: 440)
            .cluGlass(cornerRadius: 20)
            .padding(24)              // breathing room so the shadow reads on the sheet
            .background(Color.clear)
        }
    }

    // MARK: Helpers

    private func iconName(for action: DispatchAction) -> String {
        switch action {
        case .shell:       return "terminal"
        case .python:      return "chevron.left.forwardslash.chevron.right"
        case .javascript:  return "curlybraces"
        case .appleScript: return "applescript"
        case .typeText:    return "keyboard"
        case .click:       return "cursorarrow.click"
        }
    }

    @ViewBuilder
    private func riskBadge(_ risk: RiskLevel) -> some View {
        Text(risk.label)
            .font(.caption.weight(.bold))
            .tracking(0.5)
            .foregroundColor(risk == .high ? .cluPaper : .cluInk.opacity(0.85))
            .padding(.horizontal, 9).padding(.vertical, 4)
            .background(
                Capsule().fill(risk == .high ? Color.cluInk : Color.cluInk.opacity(0.10))
            )
            .overlay(Capsule().strokeBorder(Color.cluInk.opacity(0.18)))
    }
}
