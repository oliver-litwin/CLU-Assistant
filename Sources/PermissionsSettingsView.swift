import SwiftUI
import AppKit
import Combine

// =============================================================================
//  PermissionsSettingsView.swift
//  ---------------------------------------------------------------------------
//  Settings > Permissions: every grant in force, for this task or remembered,
//  each revocable; and the action log with a check of its hash chain.
// =============================================================================

struct PermissionsSettingsView: View {
    @ObservedObject var grants: GrantStore
    @State private var verification: ActionLog.Verification?
    @State private var confirmRevokeAll = false
    @State private var showingLog = false

    private var sortedGrants: [Grant] {
        grants.grants.sorted {
            if $0.remembered != $1.remembered { return !$0.remembered }
            return $0.expiresAt < $1.expiresAt
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            if sortedGrants.isEmpty {
                Text("Nothing is allowed right now. CLU asks the first time a task needs a folder, a website or an app, and grants last for that chat for 30 minutes.")
                    .font(.subheadline).foregroundColor(Color.cluInk.opacity(0.55))
                    .fixedSize(horizontal: false, vertical: true)
            } else {
                VStack(spacing: 0) {
                    ForEach(sortedGrants) { grant in
                        row(grant)
                        if grant.id != sortedGrants.last?.id {
                            Divider().background(Color.cluInk.opacity(0.06))
                        }
                    }
                }
                .background(RoundedRectangle(cornerRadius: 9).fill(Color.cluInk.opacity(0.04))
                    .overlay(RoundedRectangle(cornerRadius: 9).strokeBorder(Color.cluInk.opacity(0.09))))
                HStack {
                    Spacer()
                    Button("Revoke All\u{2026}") { confirmRevokeAll = true }
                        .buttonStyle(CLUSecondaryButtonStyle())
                        .confirmationDialog("Revoke every permission?", isPresented: $confirmRevokeAll) {
                            Button("Revoke All", role: .destructive) { grants.revokeAll() }
                            Button("Cancel", role: .cancel) {}
                        } message: {
                            Text("CLU will ask again the next time a task needs access.")
                        }
                }
            }

            // Action log -------------------------------------------------------
            HStack(spacing: 12) {
                Image(systemName: verification?.isIntact == false ? "exclamationmark.triangle" : "checkmark.seal")
                    .font(.system(size: 14))
                    .foregroundColor(Color.cluInk.opacity(0.75))
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 3) {
                    Text("Action log")
                        .font(.callout.weight(.medium)).foregroundColor(.cluInk)
                    Text(verification?.summary ?? "Every request, permission, refusal and run, each entry chained to the one before.")
                        .font(.subheadline).foregroundColor(Color.cluInk.opacity(0.55))
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 8)
                Button("Verify") { verification = ActionLog.shared.verify() }
                    .buttonStyle(CLUSecondaryButtonStyle())
                    .help("Check that no entry has been changed, removed or reordered")
                Button("View") { showingLog = true }
                    .font(.callout.weight(.medium)).foregroundColor(.cluMuted).buttonStyle(.plain)
                    .help("Read the log in plain language")
            }
            .padding(12)
            .background(RoundedRectangle(cornerRadius: 9).fill(Color.cluInk.opacity(0.04))
                .overlay(RoundedRectangle(cornerRadius: 9).strokeBorder(Color.cluInk.opacity(0.09))))
        }
        .sheet(isPresented: $showingLog) { ActionLogView() }
        .onAppear {
            grants.expire()
            verification = ActionLog.shared.verify()
        }
        // Settings can stay open while CLU works; keep the log line current.
        .onReceive(NotificationCenter.default.publisher(for: ActionLog.didAppend)
                    .debounce(for: .milliseconds(300), scheduler: RunLoop.main)) { _ in
            verification = ActionLog.shared.verify()
        }
    }

    private func row(_ grant: Grant) -> some View {
        HStack(spacing: 10) {
            Image(systemName: grant.capability.symbolName)
                .font(.callout)
                .frame(width: 18)
                .foregroundColor(Color.cluInk.opacity(0.7))
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(grant.capability.plainDescription())
                    .font(.callout).foregroundColor(.cluInk)
                    .fixedSize(horizontal: false, vertical: true)
                Text(lifetime(grant))
                    .font(.caption).foregroundColor(Color.cluInk.opacity(0.55))
            }
            Spacer(minLength: 8)
            Button("Revoke") { grants.revoke(grant.id) }
                .buttonStyle(CLUSecondaryButtonStyle())
                .accessibilityLabel("Revoke: \(grant.capability.plainDescription())")
        }
        .padding(.horizontal, 12).padding(.vertical, 9)
    }

    private func lifetime(_ grant: Grant) -> String {
        let until = grant.remembered
            ? grant.expiresAt.formatted(date: .abbreviated, time: .omitted)
            : grant.expiresAt.formatted(date: .omitted, time: .shortened)
        return grant.remembered ? "Remembered until \(until)" : "One chat, until \(until)"
    }
}
