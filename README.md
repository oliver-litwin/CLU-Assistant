<p align="center">
  <img src="docs/assets/logo.png" alt="CLU logo" width="200">
</p>

<h1 align="center">CLU</h1>

<p align="center">
  <strong>Codified Likeness Utility</strong><br>
  A private AI assistant for the Mac.<br>
  Local models. Your memory. Your machine.
</p>

<p align="center">
  <img alt="macOS 26 or later" src="https://img.shields.io/badge/macOS-26%2B-000000?style=flat-square&logo=apple&logoColor=white">
  <img alt="Apple silicon" src="https://img.shields.io/badge/Apple%20silicon-M1%2B-000000?style=flat-square">
  <img alt="Swift" src="https://img.shields.io/badge/Swift-SwiftUI-000000?style=flat-square&logo=swift&logoColor=white">
  <img alt="Runs on Ollama" src="https://img.shields.io/badge/runs%20on-Ollama-000000?style=flat-square&logo=ollama&logoColor=white">
  <img alt="Data stays on your Mac" src="https://img.shields.io/badge/data-stays%20on%20your%20Mac-000000?style=flat-square">
  <a href="LICENSE"><img alt="MIT licence" src="https://img.shields.io/badge/licence-MIT-000000?style=flat-square"></a>
  <a href="https://github.com/oliver-litwin/CLU-Assistant/actions/workflows/build.yml"><img alt="Build and test" src="https://img.shields.io/github/actions/workflow/status/oliver-litwin/CLU-Assistant/build.yml?branch=main&style=flat-square&label=build&color=000000"></a>
</p>

<p align="center">
  <a href="#download">Download</a> &nbsp;·&nbsp;
  <a href="#features">Features</a> &nbsp;·&nbsp;
  <a href="#system-requirements">Requirements</a> &nbsp;·&nbsp;
  <a href="#build-and-install">Build</a> &nbsp;·&nbsp;
  <a href="#privacy-summary">Privacy</a> &nbsp;·&nbsp;
  <a href="SECURITY.md">Security</a>
</p>

<p align="center">
  <img src="docs/screenshots/demo.gif" alt="Asking CLU a question: the reply arrives from a local model and the chat is titled automatically" width="760">
</p>

CLU runs a local AI model through [Ollama](https://ollama.com), keeps your chats and memory on your computer, and can do real work on your Mac with your approval. It's a native SwiftUI app built for macOS 26 Tahoe, with Liquid Glass, light and dark appearance, and VoiceOver, Reduce Motion and Reduce Transparency support.

## Screenshots

<p align="center">
  <img src="docs/screenshots/chat-dark.png" alt="CLU proposing a shell script with a Run button, in dark appearance" width="820">
</p>

<table>
  <tr>
    <td width="50%"><img src="docs/screenshots/chat-light.png" alt="The same chat in light appearance"></td>
    <td width="50%"><img src="docs/screenshots/welcome-dark.png" alt="The welcome screen with starter suggestions"></td>
  </tr>
  <tr>
    <td align="center"><sub>Light appearance</sub></td>
    <td align="center"><sub>Welcome screen with starter suggestions</sub></td>
  </tr>
</table>

<p align="center">
  <img src="docs/screenshots/settings-light.png" alt="The Settings window" width="420"><br>
  <sub>Settings: your name, appearance, model, Attention Board and Smart recall</sub>
</p>

<sub>Screenshots use demo mode, which shows sample chats only.</sub>

## Download

Get the latest **CLU-<version>-macOS-arm64.zip** from [Releases](https://github.com/oliver-litwin/CLU-Assistant/releases/latest), unzip it and drag **CLU.app** to Applications.

The app is signed ad hoc, not notarized, so macOS blocks it the first time. To open it:

1. Open CLU once and dismiss the warning.
2. Go to **System Settings > Privacy & Security**, scroll down and click **Open Anyway** next to CLU
3. Confirm with your password or Touch ID.

You will also need [Ollama](https://ollama.com/download). On first launch CLU checks for it and offers to download a model sized for your Mac. If you prefer not to run an unsigned app, [build it from source](#build-and-install) instead.

## Features

- **Local and private.** Chats are stored in `~/Library/Application Support/CLU/` (readable only by you). Memory lives in `~/CLU-memory.md`. With the default settings, nothing is sent anywhere except to Ollama on your own Mac. Settings warns you if you point CLU at a server elsewhere.
- **Ask from anywhere.** ⌥Space opens **Quick Ask**, a floating panel over whatever you're doing. Select text in any app and choose **Services > Ask CLU** to summarise, explain, reply to or rewrite it.
- **Chat with your files.** Drop a folder on the chat and CLU searches it (text, code, PDF and Word) for the passages that answer each message. With **Looks at your files** on, it can also open folders, read documents and run Spotlight searches by itself: read-only, inside your home folder, never keys, passwords, mail or messages.
- **Memory.** Save any reply to memory, and manage everything it knows in **Settings > Persistent Memory > Manage**. Turn on **Smart recall** to match memories and documents by meaning using a small local embedding model (`nomic-embed-text`).
- **Writes like you.** Paste a few emails or messages and CLU learns your style for drafts you'll send as yourself. Only the style notes are kept.
- **Gets things done, inside limits you set.** CLU can run shell, Python, JavaScript and AppleScript it writes. Each action asks for exactly the folders, websites and apps it needs, in plain language. It runs in the macOS sandbox limited to what you allowed, and every step goes into a tamper-evident action log.
- **Optional encryption.** Encrypt chat history with AES-256, with the key kept in your Keychain.
- **Long chats.** History is trimmed to fit the model's context window, newest first, so instructions and memory are never the part that gets cut.
- **Web, when you want it.** Paste a link and CLU reads the page. Optional web search uses [Serper](https://serper.dev) with your own API key (stored in the Keychain). Search queries are the only thing sent to a third party, and only when search is configured.
- **Attention Board (optional).** Read-only Gmail and Drive triage using your own Google OAuth client.
- **Mac-native.** Settings window, menu bar extra (right-click for Quit), Dock menu, Services menu, `clu://ask` links for the Shortcuts app, keyboard shortcuts for everything in the menus.

## System requirements

CLU itself is light: about 130 MB of memory while running. What your Mac needs depends almost entirely on the AI model, which Ollama keeps in memory while you chat. These are estimates.

| | Minimum | Recommended | Power user |
| --- | --- | --- | --- |
| **Mac** | Any Apple silicon Mac (M1 or later) | Apple silicon | M-series Pro, Max or Ultra |
| **Memory (RAM)** | 8 GB | 16 GB | 32 GB or more |
| **macOS** | 26 Tahoe | 26 Tahoe or later | 26 Tahoe or later |
| **Free disk space** | 6 GB | 10 GB | 20 GB |
| **Model** | `qwen3:4b` (2.5 GB) | `qwen3:8b` (5.2 GB) | `qwen3:14b` (9.3 GB) |
| **Context window** | 8K tokens | 16K tokens | 16K tokens |
| **Good for** | Quick questions, short tasks | Everyday use, writing, coding help | Harder reasoning, longer documents |

- **First launch picks the model for you.** CLU checks your Mac's memory and offers to download `qwen3:8b` on 16 GB or more, `qwen3:4b` otherwise. You can switch to any installed model in Settings.
- **Rule of thumb:** choose a model whose download size is no more than about half your Mac's memory, so macOS and the model's working memory still fit.
- **Smart recall** adds a 274 MB embedding model and very little memory.
- **Intel Macs:** macOS 26 still runs on a few late Intel models, but local models run far more slowly without Apple silicon. Not recommended.
- **Building from source** also needs Xcode 26 or later and [Ollama](https://ollama.com/download).

## Build and install

```bash
git clone https://github.com/oliver-litwin/CLU-Assistant.git
cd CLU-Assistant
./build-app.command
```

Other scripts in the project folder:

| Script | What it does |
| --- | --- |
| `run-tests.command` | Runs the unit tests |
| `package-release.command` | Builds a shareable zip in `dist/` without installing it or embedding any private config |
| `demo-mode.command` | Relaunches CLU with sample chats and sample memory, for screenshots. Your real data is untouched |

The build script builds with Xcode's toolchain, packages `CLU.app`, signs it ad hoc, installs it to `/Applications` and relaunches it. If the build fails your installed copy is left untouched and the log is in `~/Library/Caches/CLU-build/clu_build_output.txt`. Build products live in that cache folder, not next to the sources, so an iCloud-synced Desktop or Documents folder doesn't upload them.

Environment variables:

| Variable | Purpose |
| --- | --- |
| `CLU_LOG_DIR` | Where the build log is written (default: the build cache) |
| `CLU_SCRATCH_PATH` | Where build products go (default `~/Library/Caches/CLU-build`) |
| `CLU_GOOGLE_CONFIG` | Path to a Google OAuth config file (default `Config/google-oauth.env`) |

To work in Xcode instead, open `Package.swift`, select the **CLU** scheme and press ⌘R (notifications are disabled without a bundle identifier).

## Tests

```bash
./run-tests.command
```

74 tests cover the approval gate (including prompt-injection and evasion cases), code block parsing, memory editing and ranking, folder indexing and retrieval, the file-tool path policy, chat storage and encryption, private file writes, writing-style notes, context trimming and Ollama locality checks. They run on every push, and CodeQL scans the code on every change to `main`.

## Attention Board setup (optional)

1. In [Google Cloud Console](https://console.cloud.google.com), create a project and enable the Gmail API and Google Drive API.
2. Configure the OAuth consent screen as **External** and add yourself as a test user.
3. Create an OAuth client ID of type **Desktop app**.
4. Paste the client ID and secret into **CLU > Settings > Attention Board**, or put them in `Config/google-oauth.env` so the build script embeds them:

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
| `Sources/DemoMode.swift` | Sample chats and memory for demo mode |
| `Sources/ChatViewModel.swift` | Chat state, sending, streaming, sessions, personas |
| `Sources/OllamaService.swift` | Ollama client: chat streaming, model pulls, context budget |
| `Sources/QuickAsk.swift` | Quick Ask panel and the Services menu item |
| `Sources/SessionStore.swift`, `MemoryStore.swift`, `SemanticMemory.swift` | Storage and memory retrieval |
| `Sources/MemoryManagerView.swift`, `StyleProfile.swift`, `WritingStyleView.swift` | Memory manager and Write Like Me |
| `Sources/DocumentLibrary.swift`, `LocalTools.swift` | Chat with a folder; the model's read-only file tools |
| `Sources/PrivateFile.swift`, `AtRestCrypto.swift` | Owner-only atomic writes; optional chat encryption |
| `Sources/DispatchManager.swift`, `DispatchConfirmView.swift` | The approval gate and its sheet |
| `Sources/Capabilities.swift`, `CapabilityInference.swift`, `GrantStore.swift` | Capabilities, what each action needs, and what you've granted |
| `Sources/SandboxRunner.swift`, `SandboxProfile.swift`, `EgressProxy.swift`, `ActionLog.swift` | Sandboxed execution, the network proxy and the hash-chained action log |
| `Sources/Attention*.swift`, `GoogleOAuthService.swift` | Attention Board |
| `build-app.command`, `package-release.command`, `run-tests.command`, `demo-mode.command` | Build, release, test and demo scripts |
| `.github/workflows/` | Build and test on every push, CodeQL scanning, and release builds when a version tag is pushed |
| `docs/` | Security design, setup notes, internal design notes, screenshots |

## Privacy summary

| Data | Where it goes |
| --- | --- |
| Chats | `~/Library/Application Support/CLU/sessions.json` (0600, optionally AES-256 encrypted) |
| Memory | `~/CLU-memory.md` (0600) and its smart-recall index next to the chats |
| Writing-style notes | `~/Library/Application Support/CLU/style.md` (0600). Your samples are never saved |
| Folders you attach | Read on this Mac; passage index next to the chats |
| Prompts and replies | Ollama at the URL in Settings (this Mac by default) |
| Web search queries | Serper, only if you add a key |
| Gmail and Drive | Read directly from Google, only if you sign in |

## Security

CLU runs AI-written code and can read your files. So every action goes through one approval gate and asks for exactly the folders, websites and apps it needs. It runs in the macOS sandbox limited to those, high-risk code always asks first, and nothing from web pages, documents or selected text can trigger code on its own. Read the [security design and threat model](docs/SECURITY_DESIGN.md), and report vulnerabilities privately as described in [SECURITY.md](SECURITY.md).

## Contributing

Bug reports, ideas and pull requests are welcome. See [CONTRIBUTING.md](CONTRIBUTING.md) and the [roadmap](ROADMAP.md).

## Changelog

See [CHANGELOG.md](CHANGELOG.md).

## Licence

MIT. See [LICENSE](LICENSE).
