import SwiftUI
import AppKit
import ApplicationServices   // AXIsProcessTrusted / AXIsProcessTrustedWithOptions

// =============================================================================
//  Permissions.swift
//  ---------------------------------------------------------------------------
//  macOS gates the powerful stuff behind TCC (Transparency, Consent & Control).
//  Two permissions matter for CLU's Dispatch layer:
//
//    • Accessibility  — required to POST synthetic input events (CGEvent) and to
//                       read/drive other apps' UI via AXUIElement. Governed by
//                       System Settings ▸ Privacy & Security ▸ Accessibility.
//                       You CANNOT grant this with an entitlement; the user must
//                       toggle it. You can only *prompt*.
//
//    • Automation     — required to send Apple Events to a specific app (i.e.
//    (Apple Events)     AppleScript that controls Finder, Mail, etc.). macOS
//                       prompts the FIRST time you target each app. Declare
//                       NSAppleEventsUsageDescription in Info.plist. See
//                       DISPATCH.md for the entitlement details.
//
//  This file is deliberately about *permission*, not surveillance. CLU asks the
//  user, in the open, and links them straight to the right Settings pane. It
//  does not attempt to bypass, pre-grant, or silently detect-and-escalate.
// =============================================================================

// MARK: - Permission model

enum SystemPermission: String, CaseIterable, Identifiable {
    case accessibility
    case automation      // Apple Events (per-target; shown for context/onboarding)

    var id: String { rawValue }

    var title: String {
        switch self {
        case .accessibility: return "Accessibility"
        case .automation:    return "Automation"
        }
    }

    /// Plain-language explanation shown in the onboarding/permission UI. Being
    /// honest here is the whole point — the user should know what they're granting.
    var rationale: String {
        switch self {
        case .accessibility:
            return "Lets CLU move the pointer, click, and type on your behalf to automate tasks across apps. CLU only acts on commands you approve."
        case .automation:
            return "Lets CLU tell other apps (Finder, Mail, Notes…) to perform actions via AppleScript. macOS will ask you the first time each app is targeted."
        }
    }

    /// Deep link into the exact System Settings pane (Ventura+ URL scheme).
    var settingsURL: URL? {
        switch self {
        case .accessibility:
            return URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility")
        case .automation:
            return URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Automation")
        }
    }
}

// MARK: - Permissions manager

/// Observable source of truth for permission state. Because macOS does not call
/// back when the user flips a TCC toggle, we poll while the app is frontmost.
@MainActor
final class PermissionsManager: ObservableObject {

    static let shared = PermissionsManager()

    @Published private(set) var accessibilityTrusted: Bool = AXIsProcessTrusted()

    /// Touched only on the main thread; also invalidated from deinit.

    nonisolated(unsafe) private var pollTimer: Timer?

    private init() {
        startPolling()
    }

    // MARK: Accessibility

    /// Non-prompting check. Cheap; call whenever you need current state.
    func refresh() {
        let trusted = AXIsProcessTrusted()
        if trusted != accessibilityTrusted {
            accessibilityTrusted = trusted
        }
    }

    /// Prompts the user for Accessibility access. The FIRST call shows the
    /// system dialog offering to open System Settings; subsequent calls (once
    /// the app is already listed) just no-op if already trusted.
    ///
    /// `AXIsProcessTrustedWithOptions` with the prompt key is the sanctioned API
    /// — it's how every legitimate automation tool (Raycast, Keyboard Maestro,
    /// etc.) asks. We pair it with a manual deep-link fallback because the system
    /// prompt only appears once per app install.
    @discardableResult
    func requestAccessibility() -> Bool {
        // The option key `kAXTrustedCheckOptionPrompt` imports as either
        // Unmanaged<CFString> or CFString! depending on SDK, which makes the
        // constant awkward to use portably. Its value is the documented, stable
        // string "AXTrustedCheckOptionPrompt", so we use that literal directly.
        let options = ["AXTrustedCheckOptionPrompt": true] as CFDictionary
        let trusted = AXIsProcessTrustedWithOptions(options)
        accessibilityTrusted = trusted
        return trusted
    }

    /// Opens the relevant System Settings pane directly. Use as the button
    /// action when the one-shot system prompt has already been dismissed.
    func openSettings(for permission: SystemPermission) {
        guard let url = permission.settingsURL else { return }
        NSWorkspace.shared.open(url)
    }

    // MARK: Polling

    /// Poll every couple of seconds so the UI flips to "granted" the moment the
    /// user toggles the switch in System Settings, without them restarting CLU.
    private func startPolling() {
        pollTimer?.invalidate()
        pollTimer = Timer.scheduledTimer(withTimeInterval: 2.0, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.refresh() }
        }
    }

    deinit { pollTimer?.invalidate() }
}

// MARK: - Onboarding / gate view

/// A B&W glass panel that gates Dispatch features until Accessibility is granted.
/// Present it from the chat UI the first time the user tries to run an automation
/// command, or in a Settings ▸ Permissions section.
struct PermissionGateView: View {
    @ObservedObject var permissions = PermissionsManager.shared
    /// Called when everything Dispatch needs is granted.
    var onGranted: () -> Void = {}

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            HStack(spacing: 10) {
                Image(systemName: permissions.accessibilityTrusted
                      ? "checkmark.shield.fill" : "lock.shield")
                    .font(.system(size: 20, weight: .medium))
                    .foregroundColor(.white)
                Text("Permissions")
                    .font(.system(size: 18, weight: .semibold))
                    .foregroundColor(.white)
            }

            Text(SystemPermission.accessibility.rationale)
                .font(.system(size: 13))
                .foregroundColor(.white.opacity(0.65))
                .fixedSize(horizontal: false, vertical: true)

            HStack(spacing: 10) {
                Circle()
                    .fill(permissions.accessibilityTrusted ? Color.white : Color.white.opacity(0.25))
                    .frame(width: 8, height: 8)
                Text(permissions.accessibilityTrusted ? "Accessibility granted"
                                                       : "Accessibility not granted")
                    .font(.system(size: 12, weight: .medium))
                    .foregroundColor(.white.opacity(0.8))
                Spacer()
            }

            if !permissions.accessibilityTrusted {
                HStack(spacing: 10) {
                    // Primary: trigger the sanctioned system prompt.
                    Button {
                        permissions.requestAccessibility()
                    } label: {
                        Text("Grant Access")
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundColor(.black)
                            .padding(.horizontal, 16).padding(.vertical, 8)
                            .background(Capsule().fill(Color.white))
                    }
                    .buttonStyle(.plain)

                    // Fallback: jump straight to the Settings pane.
                    Button {
                        permissions.openSettings(for: .accessibility)
                    } label: {
                        Text("Open Settings")
                            .font(.system(size: 13, weight: .medium))
                            .foregroundColor(.white.opacity(0.85))
                            .padding(.horizontal, 16).padding(.vertical, 8)
                            .background(Capsule().strokeBorder(Color.white.opacity(0.25)))
                    }
                    .buttonStyle(.plain)
                }
            }
        }
        .padding(22)
        .frame(width: 380)
        .cluGlass(cornerRadius: 18)
        .onChange(of: permissions.accessibilityTrusted) { _, granted in
            if granted { onGranted() }
        }
    }
}
