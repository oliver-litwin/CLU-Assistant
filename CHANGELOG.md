# Changelog

All notable changes to CLU are listed here.

## 2.3 (December 2026)

CLU now asks for exactly what each action can touch, and macOS holds it to that.

### Changed: a capability-based approval gate

The approval gate no longer decides from what a command looks like. It decides from what an action may touch, and macOS enforces it.

- **Four kinds of capability:**
  - files: read, or read and change, one folder;
  - network: named hosts;
  - shell: running commands and changing files in one working folder;
  - AppleScript: controlling named apps.

  Every proposed action declares the capabilities it needs. CLU works them out from paths, redirections, URLs, package managers, `cd`, `tell application` targets and nested shells.
- **New approval sheet.** It lists the scope in plain language first, for example "Read and change files in ~/Projects/site" or "Connect to api.github.com". Then how long the grant lasts, then the exact command underneath. "Remember for 30 days" sits beside Deny and Allow, so it can't scroll out of view.
- **Per-chat grants.** They last 30 minutes. "Remember for 30 days" is an explicit choice, and remembered grants are listed in the new **Settings > Permissions**, where they can be revoked. Nothing is granted silently or forever.
- **Sandboxed execution.** Every command, script and AppleScript runs in the macOS sandbox, limited to its granted capabilities. The kernel applies the limits to everything it starts as well, so scripts calling scripts can't go further.
- **Filtered network.** It goes only through a local proxy that passes granted hosts.
- **Re-prompting.** Anything beyond the grant is blocked, and CLU asks for exactly what was refused. If you allow it, the action runs again from the start.
- **Protected places.** Keys and credentials, shell startup files, Keychains, Mail, Messages, CLU's own data and the action log are never reachable from commands, whatever is granted.
- **Untrusted turns** still never run without asking, whatever is granted.

### Added

- **Action log.** `~/Library/Logs/CLU/actions.log` replaces `dispatch.log`. It's append-only and owner-only, and records every proposal, approval, grant, denial, block, execution, re-prompt, revocation and expiry, plus the model's file-tool reads. Each entry is hash-chained to the one before it, and **Settings > Permissions > Verify** detects edits, deletions, reordering and truncation.
- **Tests** for scope escapes, run for real under the sandbox on macOS:
  - path traversal and symlinks out of a granted folder;
  - network calls without a grant, and to hosts that weren't granted;
  - AppleScript targeting apps that weren't granted;
  - subprocesses and nested sandboxes trying to exceed the parent's grant;
  - log tampering.
- **Run results as cards.** Output, failures and "not run" notices show as a compact card with the exit status, how long it took and the output in a monospaced block, folded after 14 lines. Saved chats from earlier versions show their results the same way.
- **Running indicator.** A line above the input bar while a command runs, with the elapsed time and, after a few seconds, a reminder to answer any macOS folder-access prompt.
- **Action log viewer.** **Settings > Permissions > Action log > View** lists the log in plain language, newest first, with filters for runs, permissions and refusals, and a search.
- Run times are recorded in the action log and shown on each result.

### Fixed

- The model no longer describes output from code that hasn't run. Its instructions now explain the sandbox and approvals, say that only a ✅ or ⚠️ result message means something ran, and apply to every persona. "Not run" notices say plainly that nothing ran.
- Declining a block on the approval sheet leaves a "Not run" note in the chat, so the next reply knows, without making the model answer it.
- A result now goes to the chat that started the run, even if you switched chats while it was running.
- The build script keeps build products in `~/Library/Caches/CLU-build` instead of next to the sources, so an iCloud-synced Desktop no longer uploads hundreds of MB of compiler output. The old in-folder `.build` is removed once.
- Settings shows CLU's temporary workspaces as "a temporary workspace" instead of a long path, and the action log status updates while Settings is open.

### Security

- Commands run with a clean environment, so the app's own environment variables are no longer passed to them. Shells start without startup files.
- `open` and SSH-based tools are refused, because they can't be limited to granted scopes.
- The model's file tools refuse the same protected places as the sandbox, including CLU's action log and shell startup files.

## 2.2 (December 2026)

### Added
- **Quick Ask.** ⌥Space opens a floating panel over any app. Answers stream in place and are saved to your chats; ⌘O continues in the main window. Settings can switch ⌥Space back to opening the main window.
- **Ask CLU in the Services menu.** Select text in any app, right-click and choose Services > Ask CLU to summarise, explain, reply to or rewrite it.
- **Chat with a folder.** Drop a folder on the chat to search it: text, code, PDF and Word files are split into passages and only the ones that match each message are added. Matching is by meaning when Smart recall is on.
- **Looks at your files.** The model can list folders, read documents, search with Spotlight and check system info on its own. Read-only, inside your home folder, never keys, passwords, mail or messages.
- **Write Like Me.** Paste a few things you've written and CLU drafts emails and messages in your voice. Only the style notes are kept.
- **Memory manager.** Browse, search, add, edit and delete memories in Settings, with undo.
- **Chat encryption (optional).** AES-256-GCM with a key kept in your Keychain.
- CodeQL code scanning, contributor guide, issue templates and roadmap.

### Security
- The command risk checker now sees through spacing, quoting, backslash and invisible-character tricks, full paths such as `/bin/rm`, `find -delete`, encoded payloads, interpreters started with `-c` or `-e`, commands named by variables, and writes to shell startup files. `env` and `printenv` are no longer treated as safe, and reading key or credential files never is.
- Python, JavaScript and AppleScript checks catch network access, dynamic code and AppleScript that sends mail or messages.
- Hidden text in web pages (hidden elements, zero-size text, zero-width characters) is removed before the model sees it.
- Web pages, search results, selected text and document passages are fenced off and labelled as untrusted reference material, in a way the content itself can't close.
- Replies that drew on web pages, selected text, documents or files the model read never auto-run code.
- Personal files are written atomically and created readable only by you from the first byte.
- 74 automated tests, including prompt-injection and evasion cases for the approval gate.

### Changed
- **C.L.U. is now CLU**, with a new logo and app icon redrawn as vector art so they're sharp at every size. Your chats, memory and settings carry over; the app installs as `CLU.app` and replaces the old `C.L.U..app`.
- Attaching a folder no longer pastes up to 30,000 characters of it into every message.
- Builds cleanly under Swift 6 strict concurrency checking.

## 2.1 (December 2026)

### Added
- First-run welcome: explains CLU, asks what to call you, checks Ollama and offers a one-click download of a model sized for your Mac.
- Settings window (CLU > Settings…, ⌘,) with name, appearance (System, Light, Dark), model picker, Attention Board credentials and Smart recall.
- Smart recall: finds memories by meaning using a local embedding model, with keyword matching as a fallback.
- Light appearance support across the app.
- Starter suggestions on the empty chat screen.
- Menu bar menu (Show, Settings, Quit), Dock menu (New Chat), and a Chat menu with Search Chats, Previous Chat and Next Chat.
- Demo mode (`demo-mode.command`) with sample chats for screenshots.
- Release packager (`package-release.command`), test runner (`run-tests.command`), CI on GitHub Actions.
- Unit tests for context trimming, smart recall, storage and network locality.
- New app icon.

### Changed
- Long chats are trimmed to fit the model's context window, oldest first, so instructions and memory are never cut. Macs with 16 GB or more get a 16K context window.
- Chats moved from the preferences file to a private file in Application Support.
- The menu bar icon, ⌥Space and the Dock now reopen the window after it has been closed.
- No hard-coded user name: the greeting and the model's instructions use the name you set.
- Text uses system text styles; muted text meets WCAG AA contrast; minimum text size is 10 pt.

### Security
- Google OAuth credentials removed from source code; supplied through Settings or a git-ignored config file.
- App Transport Security limited to local networking; everything else requires HTTPS.
- Warning when the Ollama server is not on this Mac.
- Memory file and chat storage created readable by your user only.

### Accessibility
- Reduce Transparency and Reduce Motion respected.
- VoiceOver labels on all icon-only buttons.

## 2.0

- Native SwiftUI rebuild for macOS 26 with Liquid Glass.
