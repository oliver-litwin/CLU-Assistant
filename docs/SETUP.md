# C.L.U. setup

## Build & install (normal path)

Double-click `build-app.command` in the project folder (on this Mac, `~/Desktop/C.L.U./Scripts/build-clu-app.command` still works and calls it).
It compiles with Xcode's toolchain, packages `C.L.U..app`, installs it to
`/Applications`, and relaunches. If the build fails, the installed app is left
untouched and the full log is at `~/Desktop/C.L.U./Logs/clu_build_output.txt`.

## Stable signing (optional, recommended if you rebuild often)

Every ad hoc build has a new identity, so macOS asks again whether C.L.U. may use its Keychain items (the search key, the Google token and the chat encryption key). A free self-signed certificate fixes that:

1. Open **Keychain Access** and choose **Keychain Access > Certificate Assistant > Create a Certificate…**
2. Name it exactly `C.L.U. Developer`, set **Identity Type** to *Self Signed Root* and **Certificate Type** to *Code Signing*, then click **Create**.
3. Run `build-app.command` again. It finds the certificate and signs with it. The first time, macOS asks to use the certificate's key: choose **Always Allow**.

Set `CLU_SIGN_IDENTITY` to use a different certificate name. Release zips are always signed ad hoc.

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
- **Quick Ask** — what ⌥Space opens: the floating panel (default) or the main window
- **Writing Style** — teach C.L.U. how you write
- **Persistent Memory > Manage** — browse and edit memories
- **Files and Code** — whether the model may look at your files (read-only)
- **Privacy** — encrypt chat history

## Shortcuts app and other automation

C.L.U. answers `clu://ask?q=` links. In the Shortcuts app, add **URL** with `clu://ask?q=` followed by your question (use **URL Encode** on any text you pass in), then **Open URLs**. The question opens as a new chat. Questions that arrive this way are treated as untrusted, so nothing in the reply runs without asking.

## Services menu

Select text in any app, then right-click and choose **Services > Ask C.L.U.** (or use the app menu > Services). If it doesn't appear, open C.L.U. once from `/Applications`, or turn it on in **System Settings > Keyboard > Keyboard Shortcuts > Services > Text**.

## Keyboard shortcuts

⌘N new chat · ⌘B sidebar · ⌘K search chats · ⌘F find in chat ·
⌘[ / ⌘] previous/next chat · ⌘, settings · ⌥Space Quick Ask from anywhere ·
⌘O in Quick Ask continues in the main window ·
Return send · ↑/↓ input history (single-line drafts)
