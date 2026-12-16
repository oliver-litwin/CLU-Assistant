> **Note:** this document describes the original command-based gate. Since the capability-based gate (see the changelog under Unreleased), actions declare the capabilities they need, run in the macOS sandbox, and are recorded in the hash-chained `~/Library/Logs/CLU/actions.log`. [SECURITY_DESIGN.md](SECURITY_DESIGN.md) is the current description.

# CLU — Dispatch Layer: permissions, entitlements & distribution

This document covers the system-control ("Dispatch") architecture added in
`WindowConfigurator.swift`, `Permissions.swift`, `DispatchManager.swift`, and
`DispatchConfirmView.swift`, plus everything you need to sign, notarize, and
distribute CLU to your team.

---

## 1. Architecture at a glance

Every system action flows through one chokepoint:

```
AI reply ──▶ parseExecutableBlocks (lang, code)         [ChatViewModel, existing]
        └──▶ DispatchManager.action(forLanguage:code:)  → DispatchAction
        └──▶ DispatchManager.propose(action, rationale) ── classify risk
                                                         ── consent gate ──▶ DispatchConfirmView
                                                         ── execute (shell / AppleScript / CGEvent)
                                                         ── audit log ──▶ ~/Library/Logs/CLU/dispatch.log
```

Nothing executes except via `propose(_:)`. That's the single design rule: it
guarantees the approval gate, risk classifier, and audit log can't be bypassed
by a future call site. Don't add side-door execute methods.

---

## 2. Wiring it into the existing app

> **Status (2026-09-24 rebuild): done.** `ChatViewModel` owns the
> `DispatchManager`, `ContentView` hosts the approval sheet via
> `DispatchApprovalHost`, and both ▶ Run and auto-run go through
> `propose(_:rationale:autoApproveUpTo:)`. Policy: ▶ Run auto-approves up to
> `.normal`; auto-run does the same unless the turn ingested web content (then
> it always prompts); `.high` always prompts. AppleScript now runs via
> `osascript` (CLU is unsandboxed — Model A below). See `REBUILD_LOG.md`.
> The original wiring notes are kept below for reference.

Three small edits to what you already have:

**a. Style the window** — in `ContentView.body`, add near the root:

```swift
.background(WindowConfigurator())
```

**b. Own a DispatchManager** — in `ContentView`:

```swift
@StateObject private var dispatch = DispatchManager()
```

and present the gate:

```swift
.sheet(item: $dispatch.pending) { _ in
    DispatchConfirmView(dispatch: dispatch)
}
```

**c. Route auto-run through the gate** — your `ChatViewModel.send()` currently
does this (line ~887), which executes model output with **no confirmation**:

```swift
// Auto-run mode: execute the first executable code block automatically
if autoRun && idx < messages.count {
    let blocks = parseExecutableBlocks(from: completedContent)
    if let first = blocks.first {
        runCode(language: first.lang, code: first.code)   // ⚠️ blind execution
    }
}
```

Replace the `runCode(...)` call with a proposal:

```swift
if let first = blocks.first,
   let action = DispatchManager.action(forLanguage: first.lang, code: first.code) {
    let result = await dispatch.propose(action,
        rationale: "From CLU's reply in this chat.")
    // append result.output back into the transcript as you already do
}
```

> **Recommendation:** default `autoRun = false` and `dispatch.allowlistAutoRun =
> false`. The local model can be prompt-injected by the web pages and search
> results your `send()` pipeline feeds it, so treat its shell output as
> untrusted-by-default. Let power users opt into allowlisted auto-run (safe,
> read-only commands only) once they understand the tradeoff.

---

## 3. The permissions macOS actually enforces

| Capability | Gate | How CLU handles it |
|---|---|---|
| Post keystrokes/clicks (CGEvent), read other apps' UI (AXUIElement) | **Accessibility** (TCC) | `PermissionsManager.requestAccessibility()` → system prompt + deep link. Not grantable by entitlement; the user must toggle it. |
| Control another app via AppleScript / Apple Events | **Automation** (TCC, per target app) | macOS prompts on first use of each target. Needs `NSAppleEventsUsageDescription` + the apple-events entitlement (below). |
| `screencapture` (your existing screenshot feature) | **Screen Recording** (TCC) | macOS prompts on first capture. Nothing to declare. |
| Run shell commands | none (but see Sandbox) | Works unsandboxed. **Blocked** by App Sandbox. |

There is **no** entitlement or Info.plist key that pre-grants Accessibility —
by design. Requesting it in the open (as `Permissions.swift` does) is the only
sanctioned path. For a managed fleet, IT can pre-approve via an MDM **PPPC
profile** (see §7).

---

## 4. Info.plist keys

For a SwiftPM executable these apply once you build a real `.app` bundle (Xcode
app target, or a hand-assembled bundle). Minimum set:

```xml
<key>CFBundleIdentifier</key>
<string>com.yourorg.clu</string>   <!-- must match signing + Application Scripts dir -->

<!-- Shown in the Automation consent prompt. REQUIRED to send Apple Events. -->
<key>NSAppleEventsUsageDescription</key>
<string>CLU uses automation to perform tasks you approve in other apps.</string>

<!-- Optional: menu-bar-only presence (you already run a status item). -->
<key>LSUIElement</key>
<false/>
```

> Accessibility has **no** usage-description key — don't invent one. Screen
> Recording likewise has none; the prompt is automatic on first `screencapture`.

---

## 5. Entitlements — pick ONE distribution model

The core tension: **arbitrary shell execution and the App Sandbox are mutually
exclusive.** Under the sandbox, `Process` launching `/bin/bash` to run whatever
the model emits will not work. So choose:

### Model A — Developer ID, **not sandboxed** (recommended for CLU)

This is what tools like Raycast/Keyboard Maestro ship. Full shell + automation,
distributed outside the App Store, notarized. `CLU.entitlements`:

```xml
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN"
 "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <!-- Hardened Runtime is required for notarization. -->
    <!-- Allow sending Apple Events (AppleScript control of other apps). -->
    <key>com.apple.security.automation.apple-events</key>
    <true/>

    <!-- Only if you load third-party dylibs/plugins at runtime: -->
    <!-- <key>com.apple.security.cs.disable-library-validation</key><true/> -->
</dict>
</plist>
```

No `com.apple.security.app-sandbox` key = not sandboxed. Shell execution works.

### Model B — **Sandboxed** (App Store, or if org policy mandates the sandbox)

You lose general shell-out. AppleScript still works via `NSUserAppleScriptTask`
(which is why `DispatchManager` uses it rather than shelling to `osascript`).
To target specific apps you need the **temporary-exception** entitlement you
asked about — an explicit allowlist of bundle IDs:

```xml
<key>com.apple.security.app-sandbox</key>
<true/>

<!-- Per-app Apple Events allowlist for a sandboxed app. -->
<key>com.apple.security.temporary-exception.apple-events</key>
<array>
    <string>com.apple.finder</string>
    <string>com.apple.mail</string>
    <string>com.apple.systemevents</string>
</array>

<!-- User-selected file access, if CLU reads/writes files the user picks: -->
<key>com.apple.security.files.user-selected.read-write</key>
<true/>
```

The `temporary-exception.*` entitlements are honored for Developer ID and
TestFlight but are **flagged in App Store review** and you must justify them.
For a shell-running assistant, Model A is the honest fit.

> **Bottom line:** if CLU must run arbitrary shell, ship **Model A**
> (Developer ID + Hardened Runtime + notarized, no sandbox). Reserve Model B
> for an AppleScript-only build.

---

## 6. Sign & notarize (Model A)

Entitlements/Info.plist only take effect on a real signed `.app`. `swift build`
produces a bare executable, so either add an **Xcode app target** (recommended
for distribution) or assemble a bundle and sign it:

```bash
# 1. Sign with Hardened Runtime + entitlements (Developer ID cert).
codesign --force --deep --options runtime \
  --entitlements CLU.entitlements \
  --sign "Developer ID Application: Your Org (TEAMID)" \
  CLU.app

# 2. Zip and submit to Apple's notary service.
ditto -c -k --keepParent CLU.app CLU.zip
xcrun notarytool submit CLU.zip \
  --apple-id "you@org.com" --team-id "TEAMID" \
  --password "app-specific-password" --wait

# 3. Staple the ticket so it validates offline.
xcrun stapler staple CLU.app

# 4. Verify what a coworker's Gatekeeper will see.
spctl -a -vvv --type execute CLU.app
codesign --display --entitlements - CLU.app
```

Without notarization, coworkers hit Gatekeeper's "unidentified developer" wall
and have to right-click ▸ Open (or worse, you tell them to disable Gatekeeper —
**don't**; that trains people to run unsigned code).

---

## 7. Distributing to coworkers — the part to get right

CLU on a colleague's Mac can run shell commands, drive other apps, and move
their pointer. That's legitimate automation **when the person running it knows
and consents.** A few things follow from that:

**Let the TCC prompts happen.** Accessibility, Automation, and Screen Recording
prompts are the user's consent moment. Don't try to suppress or pre-seed them in
code. For a managed fleet, the *right* way to pre-approve is an MDM **PPPC
configuration profile** pushed by IT — visible, auditable, org-sanctioned — not
an app-side workaround.

**Disclose capabilities up front.** Show `PermissionGateView` (or a short
onboarding) that states plainly what CLU can do. Keep the audit log
(`~/Library/Logs/CLU/dispatch.log`) on and discoverable so anyone can see what
CLU executed on their machine.

**Default to prompt-per-command.** Ship with `autoRun = false`. Auto-run is a
per-user opt-in, and even then only for the `.safe` allowlist.

**Get sign-off before rollout.** Software that executes commands and reads UI on
other people's machines can run into company IT/security policy and, in some
jurisdictions, computer-misuse or wiretap law — especially anything that records
input or activity. Loop in whoever owns endpoint security before you distribute.
Automating a machine *for* its user is fine; monitoring a user is a different
thing with different rules.

**One line CLU will not cross:** no covert keystroke capture, screen/activity
monitoring, or hidden background collection. `DispatchManager` synthesizes
*output* events (to type/click on the user's behalf) and never installs an input
event tap. If a feature request is really "watch what my coworkers do," that's
surveillance, not productivity tooling — build the consenting version instead.

---

## 8. Files added

| File | Role |
|---|---|
| `WindowConfigurator.swift` | Borderless, translucent glass window + reusable `.cluGlass()` panel. |
| `Permissions.swift` | Accessibility/Automation state, prompts, deep links, gate UI. |
| `DispatchManager.swift` | The audited execution chokepoint (shell / AppleScript / CGEvent). |
| `DispatchConfirmView.swift` | B&W glass approval sheet shown per command. |

All target macOS 13+ (matching `Package.swift`) and reuse the existing
`Color.clu*` palette and `VisualEffectView`. Notes inline mark where to adopt
the native macOS 26 `.glassEffect()` API when you raise the deployment target.
