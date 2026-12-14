# CLU — Swift Setup

## Build & install (normal path)

Double-click `build-app.command` in the project folder (on this Mac, `~/Desktop/C.L.U./Scripts/build-clu-app.command` still works and calls it).
It compiles with Xcode's toolchain, packages `C.L.U..app`, installs it to
`/Applications`, and relaunches. If the build fails, the installed app is left
untouched and the full log is at `~/Desktop/C.L.U./Logs/clu_build_output.txt`.

## Tests

Double-click `run-tests.command` in the project folder, or:

```bash
DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer swift test
```

## Open in Xcode

Double-click `Package.swift`, select the **CLU** scheme, ⌘R.
(Running this way has no bundle identifier, so notifications are disabled.)

## Requirements

- macOS 26+ (Tahoe) — the UI uses Liquid Glass APIs
- Xcode 26+
- Ollama (`brew install ollama` or Ollama.app). C.L.U. starts `ollama serve`
  if it isn't already running, and only stops it on quit if it started it.

## Settings (⌘,)

- **Ollama URL** — default `http://127.0.0.1:11434`
- **Model** — default `clu`
- **Web Search** — paste a Serper.dev API key (stored in the Keychain)

## Keyboard shortcuts

⌘N new chat · ⌘B sidebar · ⌘K search chats · ⌘F find in chat ·
⌘[ / ⌘] previous/next chat · ⌘, settings · ⌥Space summon from anywhere ·
Return send · ↑/↓ input history (single-line drafts)
