<h1 align="center">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="docs/assets/readme-hero-dark.png">
    <img alt="CLU, Codified Likeness Utility: a private AI assistant for the Mac. Local models. Your memory. Your machine." src="docs/assets/readme-hero-light.png" width="880">
  </picture>
</h1>

<p align="center">
  A private AI assistant for the Mac that does real work, inside limits you set.
</p>

<p align="center">
  <a href="https://github.com/oliver-litwin/CLU-Assistant/releases/latest"><img alt="Latest release" src="https://img.shields.io/github/v/release/oliver-litwin/CLU-Assistant?style=flat-square&label=release&color=000000"></a>
  <a href="https://github.com/oliver-litwin/CLU-Assistant/actions/workflows/build.yml"><img alt="Build and test" src="https://img.shields.io/github/actions/workflow/status/oliver-litwin/CLU-Assistant/build.yml?branch=main&style=flat-square&label=build&color=000000"></a>
  <img alt="macOS 26 or later" src="https://img.shields.io/badge/macOS-26%2B-000000?style=flat-square&logo=apple&logoColor=white">
  <img alt="Apple silicon" src="https://img.shields.io/badge/Apple%20silicon-M1%2B-000000?style=flat-square">
  <img alt="Swift 6 and SwiftUI" src="https://img.shields.io/badge/Swift%206-SwiftUI-000000?style=flat-square&logo=swift&logoColor=white">
  <img alt="Runs on Ollama" src="https://img.shields.io/badge/runs%20on-Ollama-000000?style=flat-square&logo=ollama&logoColor=white">
  <a href="LICENSE"><img alt="MIT licence" src="https://img.shields.io/badge/licence-MIT-000000?style=flat-square"></a>
</p>

<p align="center">
  <a href="#download"><strong>Download</strong></a> &nbsp;·&nbsp;
  <a href="#highlights">Highlights</a> &nbsp;·&nbsp;
  <a href="#how-clu-keeps-you-in-control">Safety</a> &nbsp;·&nbsp;
  <a href="#system-requirements">Requirements</a> &nbsp;·&nbsp;
  <a href="#build-from-source">Build</a> &nbsp;·&nbsp;
  <a href="https://oliver-litwin.github.io/CLU-Assistant/">Website</a>
</p>

<p align="center">
  <img src="docs/screenshots/demo.gif" alt="Asking CLU a question: the reply arrives from a local model and the chat is titled automatically" width="760">
</p>

CLU runs an AI model on your own Mac through [Ollama](https://ollama.com). Your chats and memory never leave the computer, and when you ask it to do something, it can actually do it: run the shell, Python or AppleScript it writes, with your approval, inside the macOS sandbox. It's a native SwiftUI app for macOS 26 Tahoe, with Liquid Glass, light and dark appearance, and VoiceOver, Reduce Motion and Reduce Transparency support.

No account. No cloud. No subscription.

## Highlights

<table>
  <tr>
    <td width="33%" valign="top">
      <sub><b>PRIVATE</b></sub><br>
      <b>Stays on your Mac</b><br>
      Chats, memory and style notes live in files only your account can read. Add AES-256 encryption with one switch.
    </td>
    <td width="33%" valign="top">
      <sub><b>⌥ SPACE</b></sub><br>
      <b>Ask from anywhere</b><br>
      Quick Ask floats over whatever you're doing. Select text in any app and choose <b>Services › Ask CLU</b>.
    </td>
    <td width="33%" valign="top">
      <sub><b>FILES</b></sub><br>
      <b>Chat with your documents</b><br>
      Drop in a folder of notes, PDFs or Word files and CLU answers from the passages that matter, citing the file.
    </td>
  </tr>
  <tr>
    <td valign="top">
      <sub><b>MEMORY</b></sub><br>
      <b>Remembers what matters</b><br>
      Save anything to memory. Smart recall brings it back when it's relevant, matched by meaning.
    </td>
    <td valign="top">
      <sub><b>STYLE</b></sub><br>
      <b>Writes like you</b><br>
      Paste a few emails and CLU drafts in your voice. Only the style notes are kept, never your samples.
    </td>
    <td valign="top">
      <sub><b>RUN</b></sub><br>
      <b>Does real work, safely</b><br>
      You approve exactly which folders, websites and apps each action can touch. macOS holds it to that.
    </td>
  </tr>
</table>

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

## How CLU keeps you in control

An assistant that runs code needs limits you can see and trust. CLU doesn't judge a command by how it looks. It works out what the command can **touch**, asks you for exactly that, and has macOS enforce it.

<p align="center">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="docs/assets/readme-flow-dark.png">
    <img alt="Five steps: the model writes code, CLU finds the scope, you approve it, macOS enforces it, and you see what ran. Every step goes into a hash-chained action log." src="docs/assets/readme-flow-light.png" width="880">
  </picture>
</p>

<details>
<summary>Text version of the diagram</summary>

```mermaid
flowchart TD
    A["Model writes code"] --> B["CLU works out<br>what it can touch"]
    B --> P{"Protected<br>place?"}
    P -- "yes" --> X["Not run"]
    P -- "no" --> C{"Allowed in<br>this chat?"}
    C -- "no" --> D["Approval sheet"]
    C -- "yes" --> E["macOS sandbox"]
    D -- "Allow" --> E
    D -- "Deny" --> X
    E --> R["Result card"]
    E -. "needs more" .-> D
```

</details>

- **You see the scope, not just the command.** The approval sheet says "Read files in ~/Projects/site" or "Connect to api.github.com" first, with the exact command underneath.
- **The kernel enforces it.** Every command runs under a sandbox profile built from your grant. Anything it starts inherits the same limits, so scripts calling scripts can't go further. Network traffic goes through a local proxy that only passes the hosts you allowed.
- **Grants expire.** Permission lasts for one chat and 30 minutes. "Remember for 30 days" is an explicit choice, and every remembered grant is listed in **Settings › Permissions**, where you can revoke it.
- **Some places are never reachable**, whatever you allow: SSH keys and credentials, shell startup files, Keychains, Mail, Messages, browser data and CLU's own files.
- **Untrusted content can't trigger anything.** Text from web pages, documents or other apps is fenced off, and nothing it says can run code without asking you.
- **Every step is recorded.** Proposals, approvals, denials, runs and grant changes go into an append-only action log, each entry hash-chained to the one before it. **Settings › Permissions › Action log** shows it in plain language and checks the chain for edits, deletions and reordering.
- **Escape attempts are tested for real.** On every push, CI runs path traversal, symlinks, network calls without a grant, AppleScript aimed at apps you didn't allow, subprocesses trying to exceed their parent, and log tampering, under the actual sandbox.

Read the full [security design and threat model](docs/SECURITY_DESIGN.md), and report vulnerabilities privately as described in [SECURITY.md](SECURITY.md).

## Download

Get **CLU-&lt;version&gt;-macOS-arm64.zip** from the [latest release](https://github.com/oliver-litwin/CLU-Assistant/releases/latest), unzip it and drag **CLU.app** to Applications.

The app is signed ad hoc, not notarized, so macOS blocks it the first time. To open it:

1. Open CLU once and dismiss the warning.
2. Go to **System Settings › Privacy & Security**, scroll down and click **Open Anyway** next to CLU.
3. Confirm with your password or Touch ID.

You'll also need [Ollama](https://ollama.com/download). On first launch CLU checks for it and offers to download a model sized for your Mac. If you'd rather not run an unsigned app, [build it from source](#build-from-source).

For the model CLU was tuned with, run `ollama pull cluassistant/clu` and select **cluassistant/clu** in Settings. It is based on Qwen2.5-VL 8.3B, is vision capable, and needs about 6 GB of memory.

## Features

- **Local and private.** Chats are stored in `~/Library/Application Support/CLU/`, readable only by you. Memory lives in `~/CLU-memory.md`. With the default settings, nothing is sent anywhere except to Ollama on your own Mac, and Settings warns you if you point CLU at a server elsewhere.
- **Ask from anywhere.** ⌥Space opens **Quick Ask**, a floating panel over whatever you're doing. Select text in any app and choose **Services › Ask CLU** to summarise, explain, reply to or rewrite it.
- **Chat with your files.** Drop a folder on the chat and CLU searches it (text, code, PDF and Word) for the passages that answer each message. With **Let CLU look at your files** on, it can also open folders, read documents and run Spotlight searches by itself: read-only, inside your home folder, never keys, passwords, mail or messages.
- **Memory.** Save any reply to memory, and manage everything it knows in **Settings › Persistent Memory › Manage**. Turn on **Smart recall** to match memories and documents by meaning using a small local embedding model (`nomic-embed-text`).
- **Writes like you.** Paste a few emails or messages and CLU learns your style for drafts you'll send as yourself.
- **Gets things done.** CLU runs the shell, Python, JavaScript and AppleScript it writes, after you approve what each action can touch. A line above the input shows what's running, and the result comes back as a card with the exit status, run time and output.
- **Honest about what ran.** The model only sees a result when code actually ran, and is told never to guess output. Declined or blocked actions are marked "Not run".
- **Optional encryption.** Encrypt chat history with AES-256, with the key kept in your Keychain.
- **Long chats.** History is trimmed to fit the model's context window, newest first, so instructions and memory are never the part that gets cut.
- **Web, when you want it.** Paste a link and CLU reads the page. Optional web search uses [Serper](https://serper.dev) with your own API key, stored in the Keychain. Search queries are the only thing sent to a third party, and only when search is set up.
- **Attention Board (optional).** Read-only Gmail and Drive triage using your own Google OAuth client.
- **Mac-native.** Settings window, menu bar extra (right-click for Quit), Dock menu, Services menu, `clu://ask` links for the Shortcuts app, and keyboard shortcuts for everything in the menus.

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

## Build from source

You'll need Xcode 26 or later and [Ollama](https://ollama.com/download).

```bash
git clone https://github.com/oliver-litwin/CLU-Assistant.git
cd CLU-Assistant
./build-app.command
```

The build script builds with Xcode's toolchain, packages `CLU.app`, signs it, installs it to `/Applications` and relaunches it. If the build fails, your installed copy is left untouched and the log is in `~/Library/Caches/CLU-build/clu_build_output.txt`. Build products live in that cache folder rather than next to the sources, so an iCloud-synced Desktop or Documents folder doesn't upload them.

| Script | What it does |
| --- | --- |
| `build-app.command` | Builds, installs and relaunches CLU |
| `run-tests.command` | Runs the unit tests |
| `package-release.command` | Builds a shareable zip in `dist/` without installing it or embedding any private config |
| `demo-mode.command` | Relaunches CLU with sample chats and sample memory, for screenshots. Your real data is untouched |

<details>
<summary><b>Environment variables</b></summary>

| Variable | Purpose |
| --- | --- |
| `CLU_SCRATCH_PATH` | Where build products go (default `~/Library/Caches/CLU-build`) |
| `CLU_LOG_DIR` | Where the build log is written (default: the build cache) |
| `CLU_GOOGLE_CONFIG` | Path to a Google OAuth config file (default `Config/google-oauth.env`) |
| `CLU_SIGN_IDENTITY` | Code-signing identity for local builds (default `CLU Developer`, falling back to ad hoc) |

To work in Xcode instead, open `Package.swift`, select the **CLU** scheme and press ⌘R. Notifications are disabled without a bundle identifier.

</details>

## Tests

```bash
./run-tests.command
```

Over 130 tests run on every push, on macOS, and CodeQL scans the code on every change to `main`. They cover:

- **The capability gate:** real sandbox escape attempts, capability inference, grant expiry, untrusted turns, and sandbox profiles that can't be injected through folder names;
- **The action log:** edits, re-hashed edits, deletions, reordering and truncation are all detected;
- **The risk rules:** prompt-injection scenarios, evasion cases and false alarms;
- **Everything else:** run results, code block parsing, memory editing and ranking, folder indexing and retrieval, the file-tool path policy, chat storage and encryption, private file writes, writing-style notes, context trimming and Ollama locality checks.

## Privacy summary

| Data | Where it goes |
| --- | --- |
| Chats | `~/Library/Application Support/CLU/sessions.json` (0600, optionally AES-256 encrypted) |
| Memory | `~/CLU-memory.md` (0600) and its smart-recall index next to the chats |
| Writing-style notes | `~/Library/Application Support/CLU/style.md` (0600). Your samples are never saved |
| Remembered permissions | `~/Library/Application Support/CLU/grants.json` (0600). Per-chat permissions are only held in memory |
| Action log | `~/Library/Logs/CLU/actions.log` (0600, append-only, hash-chained) |
| Folders you attach | Read on this Mac; passage index next to the chats |
| Prompts and replies | Ollama at the address in Settings (this Mac by default) |
| Web search queries | Serper, only if you add a key |
| Gmail and Drive | Read directly from Google, only if you sign in |

<details>
<summary><b>Attention Board setup (optional)</b></summary>

1. In [Google Cloud Console](https://console.cloud.google.com), create a project and enable the Gmail API and Google Drive API.
2. Configure the OAuth consent screen as **External** and add yourself as a test user.
3. Create an OAuth client ID of type **Desktop app**.
4. Paste the client ID and secret into **CLU › Settings › Attention Board**, or put them in `Config/google-oauth.env` so the build script embeds them:

```bash
GOOGLE_CLIENT_ID="...apps.googleusercontent.com"
GOOGLE_CLIENT_SECRET="..."
```

`Config/` and `*.env` are git-ignored. Never commit credentials.

</details>

<details>
<summary><b>Project layout</b></summary>

| Path | What it is |
| --- | --- |
| `Sources/CLUApp.swift` | App entry, menus, Settings scene, menu bar extra, Dock menu, global hotkey |
| `Sources/ContentView.swift` | Root view and window-level hooks |
| `Sources/SidebarView.swift`, `MainContentView.swift`, `MessageViews.swift` | Chat interface |
| `Sources/RunReport.swift`, `RunReportCard.swift`, `RunningIndicator.swift` | Run results and the running indicator |
| `Sources/SettingsView.swift`, `OnboardingView.swift` | Settings window and first-run welcome |
| `Sources/PermissionsSettingsView.swift`, `ActionLogView.swift` | Settings › Permissions and the action log viewer |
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
| `.github/workflows/` | Build and test on every push, CodeQL scanning, and release builds |
| `docs/` | Security design, setup notes, design notes, the website and screenshots |

</details>

## Contributing

Bug reports, ideas and pull requests are welcome. See [CONTRIBUTING.md](CONTRIBUTING.md) and the [roadmap](ROADMAP.md). Every release is described in the [changelog](CHANGELOG.md).

## Licence

MIT. See [LICENSE](LICENSE).

<p align="center"><sub>Built for the Mac, by <a href="https://github.com/oliver-litwin">Oliver Litwin</a>.</sub></p>
