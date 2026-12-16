import SwiftUI

// =============================================================================
//  DispatchConfirmView.swift
//  ---------------------------------------------------------------------------
//  The consent gate, made visible. When DispatchManager has a `pending` command,
//  present this sheet. It says first, in plain language, what the action may
//  touch (folders, websites, apps) and for how long, then shows the exact
//  command underneath, how risky it is and why, and waits for Allow / Deny.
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
    @State private var remember = false

    var body: some View {
        // Snapshot the pending command; if it clears mid-render we just show nothing.
        if let cmd = dispatch.pending {
            VStack(alignment: .leading, spacing: 0) {

                // Header ------------------------------------------------------
                HStack(spacing: 12) {
                    Image(systemName: cmd.overreach == nil ? iconName(for: cmd.action) : "hand.raised")
                        .font(.system(size: 18, weight: .medium))
                        .foregroundColor(.cluInk)
                        .accessibilityHidden(true)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(cmd.overreach == nil ? "Permission needed" : "This needs more access")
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

                ScrollView {
                    VStack(alignment: .leading, spacing: 14) {
                        if let overreach = cmd.overreach {
                            Text(overreach + " If you allow it, it runs again from the start.")
                                .font(.callout)
                                .foregroundColor(.cluInk)
                                .fixedSize(horizontal: false, vertical: true)
                        }

                        // Scope, in plain language, first ----------------------
                        VStack(alignment: .leading, spacing: 8) {
                            ForEach(cmd.request.sorted, id: \.self) { capability in
                                scopeRow(capability, isNew: cmd.newCapabilities.contains(capability), workspace: cmd.workspace)
                            }
                        }
                        .accessibilityElement(children: .contain)
                        .accessibilityLabel("Permissions requested")

                        Text(durationText(cmd))
                            .font(.subheadline)
                            .foregroundColor(.cluInk.opacity(0.6))
                            .fixedSize(horizontal: false, vertical: true)

                        if !cmd.rationale.isEmpty {
                            Text(cmd.rationale)
                                .font(.subheadline)
                                .foregroundColor(.cluInk.opacity(0.6))
                                .fixedSize(horizontal: false, vertical: true)
                        }

                        // The exact command underneath -------------------------
                        VStack(alignment: .leading, spacing: 6) {
                            Text("Command")
                                .font(.caption.weight(.semibold))
                                .foregroundColor(.cluInk.opacity(0.55))
                            ScrollView {
                                Text(cmd.action.payload)
                                    .font(.system(size: 12.5, weight: .regular, design: .monospaced))
                                    .foregroundColor(.cluInk)
                                    .textSelection(.enabled)
                                    .frame(maxWidth: .infinity, alignment: .leading)
                                    .padding(12)
                            }
                            .frame(maxHeight: 150)
                            .background(
                                RoundedRectangle(cornerRadius: 10, style: .continuous)
                                    .fill(Color.cluPaper.opacity(0.55))
                                    .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous)
                                        .strokeBorder(Color.cluInk.opacity(0.12)))
                            )
                        }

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
                        }
                    }
                    .padding(.horizontal, 20).padding(.top, 16).padding(.bottom, 4)
                }
                .frame(maxHeight: 420)

                // Actions ----------------------------------------------------
                HStack(spacing: 12) {
                    // Next to the buttons, so it never scrolls out of sight.
                    if canRemember(cmd) {
                        Toggle("Remember for 30 days", isOn: $remember)
                            .toggleStyle(.checkbox)
                            .font(.subheadline)
                            .foregroundColor(.cluInk.opacity(0.8))
                            .help("Saved grants are listed in Settings \u{203A} Permissions, where you can revoke them.")
                    }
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

                    Button { dispatch.approve(remember: remember && canRemember(cmd)) } label: {
                        Text(cmd.risk == .high ? "Allow Anyway" : "Allow")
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
            .frame(width: 460)
            .cluGlass(cornerRadius: 20)
            .padding(24)              // breathing room so the shadow reads on the sheet
            .background(Color.clear)
            .onChange(of: cmd.id) { _, _ in remember = false }
        }
    }

    // MARK: Scope

    private func scopeRow(_ capability: Capability, isNew: Bool, workspace: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            Image(systemName: capability.symbolName)
                .font(.callout)
                .frame(width: 18)
                .foregroundColor(.cluInk.opacity(isNew ? 0.9 : 0.45))
                .accessibilityHidden(true)
            Text(capability.plainDescription(workspace: workspace))
                .font(.body.weight(isNew ? .medium : .regular))
                .foregroundColor(.cluInk.opacity(isNew ? 1 : 0.6))
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 6)
            if capability.isBroad && isNew {
                tag("Broad")
            } else if !isNew {
                tag("Already allowed")
            }
        }
        .accessibilityElement(children: .combine)
    }

    private func tag(_ text: String) -> some View {
        Text(text)
            .font(.caption2.weight(.semibold))
            .foregroundColor(.cluInk.opacity(0.7))
            .padding(.horizontal, 6).padding(.vertical, 2)
            .background(Capsule().fill(Color.cluInk.opacity(0.08)))
    }

    private func durationText(_ cmd: PendingCommand) -> String {
        if cmd.request.perActionOnly {
            return "Just this once. Keyboard and mouse control is never remembered."
        }
        if cmd.newCapabilities.isEmpty {
            return "Everything here is already allowed; this asks because of the risk or where the request came from."
        }
        return "Allowed for this chat for 30 minutes. Keys, passwords, mail and messages stay off limits, and nothing else can be reached."
    }

    private func canRemember(_ cmd: PendingCommand) -> Bool {
        !cmd.request.perActionOnly && !cmd.newCapabilities.isEmpty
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
