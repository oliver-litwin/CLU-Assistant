# C.L.U.

**Codified Likeness Utility**: a private AI assistant for the Mac. It runs a local model through [Ollama](https://ollama.com), keeps your chats and memory on your computer, and can do real work on your Mac with your approval.

Native SwiftUI, built for macOS 26 (Tahoe) with Liquid Glass, light and dark appearance, VoiceOver, Reduce Motion and Reduce Transparency support.

## Features

- **Local and private.** Chats are stored in `~/Library/Application Support/CLU/` (readable only by you). Memory lives in `~/CLU-memory.md`. With the default settings, nothing is sent anywhere except to Ollama on your own Mac. Settings warns you if you point C.L.U. at a server elsewhere.
- **Memory.** Save any reply to memory. Relevant entries are added to later conversations. Turn on **Smart recall** in Settings to match memories by meaning using a small local embedding model (`nomic-embed-text`).
- **Gets things done.** C.L.U. can run shell, Python, JavaScript and AppleScript it writes. Every action goes through one approval gate with risk levels; high-risk actions always ask first, and everything is logged to `~/Library/Logs/CLU/dispatch.log`.
- **Long chats.** History is trimmed to fit the model's context window, newest first, so instructions and memory are never the part that gets cut.
- **Web, when you want it.** Paste a link and C.L.U. reads the page. Optional web search uses [Serper](https://serper.dev) with your own API key (stored in the Keychain). Search queries are the only thing sent to a third party, and only when search is configured.
- **Attention Board (optional).** Read-only Gmail and Drive triage using your own Google OAuth client.
- **Mac-native.** Settings window, menu bar extra (right-click for Quit), Dock menu, global ⌥Space shortcut, keyboard shortcuts for everything in the menus.

## Requirements

- macOS 26 or later, Apple silicon recommended
- Xcode 26 or later (to build)
- [Ollama](https://ollama.com/download)

On first launch C.L.U. checks for Ollama and offers to download a recommended model sized for your Mac (`qwen3:8b` with 16 GB of memory or more, `qwen3:4b` otherwise). You can pick any installed model in Settings.

## Build and install

```bash
git clone <this repo>
cd CLU-Swift
./build-app.command
```

The script builds with Xcode's toolchain, packages `C.L.U..app`, signs it ad hoc, installs it to `/Applications` and relaunches it. If the build fails your installed copy is left untouched and the log is in `.build/clu_build_output.txt`.

Environment variables:

| Variable | Purpose |
| --- | --- |
| `CLU_LOG_DIR` | Where the build log is written (default `.build/`) |
| `CLU_GOOGLE_CONFIG` | Path to a Google OAuth config file (default `Config/google-oauth.env`) |

To work in Xcode instead, open `Package.swift`, select the **CLU** scheme and press ⌘R (notifications are disabled without a bundle identifier).

## Tests

```bash
./run-tests.command
```

The tests cover command risk classification, code block parsing, memory ranking, chat storage, context trimming, Ollama locality checks and smart-recall ranking.

## Attention Board setup (optional)

1. In [Google Cloud Console](https://console.cloud.google.com), create a project and enable the Gmail API and Google Drive API.
2. Configure the OAuth consent screen as **External** and add yourself as a test user.
3. Create an OAuth client ID of type **Desktop app**.
4. Paste the client ID and secret into **C.L.U. > Settings > Attention Board**, or put them in `Config/google-oauth.env` so the build script embeds them:

```bash
GOOGLE_CLIENT_ID="...apps.googleusercontent.com"
GOOGLE_CLIENT_SECRET="..."
```

`Config/` and `*.env` are git-ignored. Never commit credentials.

## Project layout

| Path | What it is |
| --- | --- |
| `Sources/CLUApp.swift` | App entry, menus, Settings scene, menu bar extra, Dock menu, global hotkey |
| `Sources/ContentView.swift` | Root view and window-level hooks |
| `Sources/SidebarView.swift`, `MainContentView.swift`, `MessageViews.swift` | Chat interface |
| `Sources/SettingsView.swift`, `OnboardingView.swift` | Settings window and first-run welcome |
| `Sources/Theme.swift` | Colours, materials, glass and button styles |
| `Sources/ChatViewModel.swift` | Chat state, sending, streaming, sessions, personas |
| `Sources/OllamaService.swift` | Ollama client: chat streaming, model pulls, context budget |
| `Sources/SessionStore.swift`, `MemoryStore.swift`, `SemanticMemory.swift` | Storage and memory retrieval |
| `Sources/DispatchManager.swift`, `ProcessRunner.swift`, `Permissions.swift` | The approval gate for running code |
| `Sources/Attention*.swift`, `GoogleOAuthService.swift` | Attention Board |
| `build-app.command` | Build, package and install script |

## Privacy summary

| Data | Where it goes |
| --- | --- |
| Chats | `~/Library/Application Support/CLU/sessions.json` (0600) |
| Memory | `~/CLU-memory.md` (0600) and its smart-recall index next to the chats |
| Prompts and replies | Ollama at the URL in Settings (this Mac by default) |
| Web search queries | Serper, only if you add a key |
| Gmail and Drive | Read directly from Google, only if you sign in |

## Licence

MIT. See [LICENSE](LICENSE).
