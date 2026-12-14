# Security design and threat model

This document explains what C.L.U. protects, what it trusts, the attacks it is designed around, and its known limits. It describes version 2.1.

## What we protect

| Asset | Why it matters |
| --- | --- |
| Your Mac | C.L.U. can run shell, Python, JavaScript and AppleScript with your user's permissions. |
| Conversations | Chats often contain personal or work information. |
| Memory | `~/CLU-memory.md` holds facts you chose to save about yourself. |
| Credentials | Serper API key, Google refresh token, Google OAuth client details. |

## Trust boundaries

| Source | Trusted? | Notes |
| --- | --- | --- |
| You, typing in the app | Yes | Your own requests. |
| The local model | No | Models make mistakes and can be steered by text they read. Its output is treated as a suggestion, never as an instruction to execute. |
| Web pages you link, web search results | No | Can contain prompt injection. Marks the turn as untrusted. |
| `clu://` links | No | Any app or website can open one. Marks the turn as untrusted. |
| Ollama on this Mac | Yes | Default `http://127.0.0.1:11434`. |
| Ollama elsewhere | Partly | Settings shows a warning that chats will leave the Mac. |

## Threats and mitigations

### 1. The model proposes harmful code

A wrong or manipulated reply could suggest code that deletes files, leaks data or changes system settings.

- **One gate for everything.** Every execution goes through `DispatchManager.propose`. There is no other path to run code, so approval, risk checks and logging cannot be skipped by a new feature.
- **Risk classification.** Each action is classed as safe, normal or high risk. Destructive, privileged and network-shaped patterns (for example `rm -r`, `sudo`, `curl`, `| sh`, `launchctl`, `defaults write`, `subprocess`, `child_process`) are high risk. Only a short allowlist of read-only commands (`ls`, `pwd`, `date` and similar) is safe, and chaining or redirection removes that status.
- **High risk always asks.** No setting or caller can auto-approve a high-risk action. The approval sheet shows the exact code, the risk level and why it is being proposed.
- **Pressing Run is consent.** Pressing **Run** on a code block runs safe and normal code straight away; high-risk code still shows the approval sheet.
- **Auto-run is off by default.** When enabled, it only auto-approves safe and normal code from turns you typed yourself.
- **Bounded execution.** Each run has a 300-second timeout and only one approval can be pending at a time.
- **Audit log.** Every proposal, decision and result is appended to `~/Library/Logs/CLU/dispatch.log`.

### 2. Prompt injection from web content and links

A web page or search result can hide instructions such as "run this command".

- Turns that include fetched pages or search results, and turns started from a `clu://` link, are marked **untrusted**.
- Untrusted turns never auto-execute anything, even with auto-run on: every action needs explicit approval, and the sheet says the turn used web content.
- Pages are only fetched for links **you** paste, never for links the model picks, and downloads are capped in size and converted to plain text.

### 3. Conversations leaking off the Mac

- The model runs locally through Ollama; by default no prompt or reply leaves the computer.
- If the Ollama address points anywhere other than this Mac, Settings shows a clear warning.
- App Transport Security allows unencrypted connections only to the local network (`NSAllowsLocalNetworking`). Everything else must use HTTPS.
- Web search is optional and sends only search queries to Serper, and only when you add a key.

### 4. Local data exposure

- Chats are stored in `~/Library/Application Support/CLU/sessions.json` with permissions `0600` in a `0700` folder. They used to live in the app's preferences file; they are migrated on first save, and the old copy is removed only after the new file reads back correctly.
- The memory file and the smart-recall index are created readable by your user only.
- Demo mode (`--demo`) uses separate sample files and never reads or writes your real chats or memory.

### 5. Credential leaks

- The Serper key and the Google refresh token are stored in the macOS Keychain.
- Google sign-in uses the installed-app loopback flow with **PKCE (S256)** and a random `state` value that is checked on return, and requests **read-only** Gmail and Drive scopes.
- No credentials are in the source code. Google client details come from Settings or from a config file outside the repository that the build script embeds. `Config/` and `*.env` are git-ignored, and the release packager never embeds them.

## Known limitations

These are deliberate trade-offs or open work, stated plainly:

- **Not sandboxed.** C.L.U. runs with your user's permissions so it can automate your Mac. The approval gate is the control, not an OS sandbox.
- **Pattern-based risk checks can be evaded.** Obfuscated code may be classed as normal rather than high risk. This is why pressing **Run** is a deliberate act and why untrusted turns never auto-run. Read code before running it.
- **Chats are not encrypted by the app.** They rely on macOS file permissions and FileVault. App-level encryption with a Keychain key is planned once releases are signed with a Developer ID, because ad hoc signatures change on every build and would trigger repeated Keychain prompts.
- **Releases are ad hoc signed, not notarized.** macOS will warn on first launch. Building from source is the most trustworthy way to run C.L.U.
- **The local model is not a security boundary.** It can be wrong, and it can be manipulated by text it reads.

## Reporting

See [SECURITY.md](../SECURITY.md).
