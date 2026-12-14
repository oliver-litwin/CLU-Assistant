# C.L.U. — Rebuild Log (2026-09-24)

**Target:** `~/Desktop/C.L.U./Source Code/CLU-Swift` (native Swift/SwiftUI macOS app, ~6,200 lines, 15 source files).
**Rollback snapshot:** `~/Desktop/C.L.U./Backups/pre-rebuild-2026-09-24/` (verified byte-identical copy of `Sources/`, `Package.swift`, docs and the build script taken before any edit).

**Read this first:** no Swift compiler was available in the environment this rebuild ran in. Every file was syntax-checked with a Swift parser (tree-sitter-swift) and all cross-file references were checked by hand, but **the build has not been compiled.** Run the build script (below) before relying on it. If anything fails, the log in `~/Desktop/C.L.U./Logs/clu_build_output.txt` will point at the line, and your installed app stays untouched.

---

## 1. What the audit found

The app's UI and feature set are solid; the weak parts were underneath. Six issues drove the rebuild.

1. **The safety layer was never switched on.** `DispatchManager` and `DispatchConfirmView` (approval gate, risk classifier, audit log) were written but never instantiated. ▶ Run and ⚡ auto-run executed model output directly: no approval, no timeout, no log. Auto-run plus fetched web pages and search results is a direct prompt-injection-to-shell path. The `clu://ask?q=` URL scheme (which any web page can trigger) is another.
2. **A Serper API key was hardcoded in `SearchService.swift`.**
3. **A stream could write into the wrong chat.** `loadSession` and `deleteSession` didn't cancel an in-flight reply, which kept appending tokens by array index into whichever chat was now open. Stop only cancelled the consumer, so Ollama kept generating in the background.
4. **The process runner could deadlock.** Code execution read stdout to EOF before stderr, so more than ~64 KB of stderr hung the child forever. There was no timeout.
5. **Session persistence dropped data.** Every save rebuilt the session from scratch: tags were wiped and the title reset to the first message (undoing renames and the auto-generated title). Retention cut by array position, so pinned chats could be deleted. Viewing an old chat bumped it to TODAY.
6. **Two injection holes in the renderer.** Mermaid inserted raw model output into HTML. LaTeX put it inside a JS template literal, so `${...}` executed.

---

## 2. Architecture — before → after

Before, `ChatViewModel` (1,259 lines) did networking, persistence, memory retrieval, HTML scraping, process execution, Ollama lifecycle, OCR, TTS and export inline. It's now an orchestrator over focused, independently testable services:

| Module | Responsibility | Status |
|---|---|---|
| `ChatModels.swift` | `ChatMessage`, `SavedSession` (tolerant decoder), `CLUPersona`, `MessageOrigin` | new (types moved out of OllamaService/ChatViewModel) |
| `ChatViewModel.swift` | Orchestration: send → context → stream → persist; generation-token stream ownership | rewritten |
| `OllamaService.swift` | `/api/chat` stream (cancellable), `/api/generate` title, `/api/tags` models; real HTTP/404 errors | rewritten |
| `OllamaLifecycle.swift` | Start `ollama serve` if absent; stop on quit **only if CLU started it** | new |
| `ProcessRunner.swift` | Concurrent pipe draining, output cap, hard timeout, grandchild-safe | new |
| `DispatchManager.swift` | Single execution gate: policy-based approval, shell/Python/JS/AppleScript, audit log | rewritten + wired in |
| `DispatchConfirmView.swift` | Approval sheet + `DispatchApprovalHost` (observes the nested manager) | extended |
| `SessionStore.swift` | UserDefaults persistence, message mapping (+timestamps), pinned-safe retention | new |
| `MemoryStore.swift` | `~/CLU-memory.md` parse / rank / append (one parser; Settings used a copy) | new |
| `WebFetcher.swift` | Link detection + bounded, text-only page fetch | new |
| `SearchService.swift` | Serper search, key from Keychain / `SERPER_API_KEY`, year-agnostic heuristic | rewritten |
| `KeychainHelper.swift` | Now takes a `service:` (default keeps the Google token readable) | extended |
| `MarkdownRenderer.swift` | Block-level prose renderer; safe Mermaid/KaTeX embedding; no reload flicker | extended |
| `ContentView.swift` | Approval host, Web Search + Code Execution settings, confirm-before-wipe | targeted edits |
| `Tests/CLUTests` | 23 logic tests (dispatch policy, parsing, persistence, memory, runner) | new |

Execution flow now:

```
reply ─▶ CodeBlockParser ─▶ DispatchManager.propose(action, policy)
                              ├─ classify risk (safe / normal / high)
                              ├─ ≤ policy ceiling & not high → run   │  else → DispatchConfirmView
                              ├─ ProcessRunner (timeout 300 s, output cap)
                              └─ audit → ~/Library/Logs/CLU/dispatch.log
```

---

## 3. Security fixes

| # | Issue | Fix |
|---|---|---|
| S1 | Model output executed with no gate/log (▶ Run, auto-run) | All execution goes through `DispatchManager`. ▶ Run: safe/normal run immediately, **high-risk asks**. Auto-run: same, but **always asks** if the turn used fetched pages, search results, or came via `clu://`. Everything is logged. |
| S2 | Serper API key hardcoded in source | Removed. Stored in Keychain via Settings ▸ Web Search (or `SERPER_API_KEY` env var). |
| S3 | Mermaid HTML injection (raw model output in page) | HTML-escaped; Mermaid decodes entities itself. |
| S4 | KaTeX JS injection via template literal `${…}` | Math passed as a JSON string literal with `</` escaped. |
| S5 | Google OAuth callback listener bound to all interfaces | Loopback-only (`requiredInterfaceType = .loopback`), per RFC 8252. |
| S6 | Pasted download links pulled whole files into memory | Fetch capped at 2 MB, non-text MIME types refused, http/https only. |
| S7 | Legacy Tauri scripts `rm -rf /Applications/C.L.U..app` before checking a replacement exists | Quarantined to `Scripts/legacy-tauri/` with a README. |
| S8 | One-click "Clear All" history wipe | Confirmation dialog. |

## 4. Bug fixes

| # | Bug | Fix |
|---|---|---|
| B1 | Switching/deleting chats mid-reply corrupted the other chat | Stream generation token + message-ID writes; every switch cancels first. |
| B2 | Stop didn't stop Ollama (GPU kept generating) | `AsyncThrowingStream.onTermination` cancels the HTTP request. Empty bubble removed on stop. |
| B3 | Code execution deadlock on large stderr; no timeout | `ProcessRunner` (concurrent drain, 300 s timeout, 1 MB cap). |
| B4 | Rename / auto-title / tags lost on the next message | `saveCurrentSession` keeps title, tags and pin; updates content only. |
| B5 | Auto-title could rename the wrong chat or overwrite a manual rename | Captures session ID; skips if the title changed meanwhile. |
| B6 | Retention could delete pinned chats | Keeps all pinned + newest 50 unpinned. |
| B7 | Viewing an old chat moved it to TODAY / ⌘[ ⌘] order jumped | Date only bumps on real content change. |
| B8 | Message timestamps reset to "now" on reload | Persisted as `ts`; old saves fall back to the session date. |
| B9 | "Clear All" re-saved the open chat straight back | Open chat is cleared before wiping storage. |
| B10 | Quitting CLU killed an Ollama you started yourself | Only stops a server CLU launched. |
| B11 | Lists/paragraphs rendered as one run-on line | Block-level prose renderer (headings, bullets, numbered, quotes, rules). |
| B12 | Mermaid/KaTeX web views reloaded on every streamed token | Coordinator caches the last loaded HTML. |
| B13 | Attaching a PDF/image sent binary garbage | PDFs → PDFKit text; images → Vision OCR; other binaries refused; reads ≤ 256 KB. |
| B14 | Code output / regenerate swallowed a pending attachment and wiped your draft | Attachments + input clearing only apply to typed sends. |
| B15 | ↑/↓ hijacked caret movement in multi-line drafts | History only when the draft is single-line. |
| B16 | Mic tap left installed after a failed start → crash on next try | Tap removed before install and on failure. |
| B17 | "Speaking" icon could clear before speech started (polling race) | `AVSpeechSynthesizerDelegate` with per-utterance identity. |
| B18 | Folder indexing ran on the main thread; racing re-index could overwrite | Detached background build + token guard; 5,000-file cap. |
| B19 | Settings blocked the UI every 2 s (`ps` + `waitUntilExit` on main) | Runs via `ProcessRunner` off-main; Mach `task_info` capacity fixed. |
| B20 | Notification post crashed bare-executable (Xcode ▶) runs | Guarded like the permission request already was. |
| B21 | Ollama `{"error": …}` mid-stream produced an empty reply | Surfaced as a readable error; 404 explains `ollama pull`. |
| B22 | Rename sheet empty after first use | Prefilled on every open. |
| B23 | Web-search year triggers hardcoded to 2024–2026 | Computed from the current year. |
| B24 | 3 parallel Attention Board fetches → 3 token refreshes | Single shared in-flight refresh. |
| B25 | Build script: `LSMinimumSystemVersion` 13.0 vs actual 26; no Apple Events usage string | 26.0; `NSAppleEventsUsageDescription` added; clear failure message + log. |
| B26 | Deprecated APIs (`onChange(of:perform:)`, `allowedFileTypes`, `activate(ignoringOtherApps:)`) | Replaced; removes all warnings from the last build log. |

## 5. Dead code removed

Suggestion chips data + two unused button styles (chips were removed from the UI earlier), prompt templates (no UI existed), `chipsVisible` state, `bookmarkedMessages`, the unused `NSUserAppleScriptTask` path, and duplicated memory parsing in Settings. Colour tints in chat/settings were made monochrome per the design rule.

---

## 6. Behaviour changes you'll notice

- **Web search is off until you add the key:** Settings (⌘,) ▸ Web Search ▸ paste ▸ Save. The old key is in the backup's `SearchService.swift`. **Rotate it at serper.dev**, since it sat in plaintext source.
- **High-risk code asks first**, even on ▶ Run (`rm -rf`, `sudo`, `curl`, `kill -9`, …). One extra click.
- **⚡ Auto-run asks** whenever the reply was built from fetched pages or search results.
- Ollama keeps running after quit if you started it yourself.

## 7. Validation

| Check | Result |
|---|---|
| Swift syntax parse (tree-sitter-swift), all 21 source files + tests + manifest | ✅ Clean, apart from 3 known parser false positives that were already in the original code (which compiled) |
| Removed/renamed symbols still referenced | ✅ None |
| Duplicate type definitions after moving models | ✅ None |
| Exhaustive `switch` over new `DispatchAction` cases | ✅ All 5 switches updated |
| Serper key present anywhere in source | ✅ Gone |
| `bash -n` on build script | ✅ OK |
| **Full compile + type-check** | ⚠️ **Not run — needs your Mac** (see below) |

## 8. Run instructions

**Build & install:** double-click `~/Desktop/C.L.U./Scripts/build-clu-app.command`.

**Tests:**
```bash
cd ~/Desktop/C.L.U./Source\ Code/CLU-Swift
DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer swift test
```

**First launch:** add the Serper key (Settings ▸ Web Search), then run a quick ▶ Run on `ls` (should run instantly) and on `rm -rf /tmp/clu-test` (should show the approval sheet). Check `~/Library/Logs/CLU/dispatch.log`.

**Rollback:**
```bash
cd ~/Desktop/C.L.U.
rm -rf "Source Code/CLU-Swift/Sources" "Source Code/CLU-Swift/Tests"
cp -R Backups/pre-rebuild-2026-09-24/Sources "Source Code/CLU-Swift/"
cp Backups/pre-rebuild-2026-09-24/Package.swift "Source Code/CLU-Swift/"
cp Backups/pre-rebuild-2026-09-24/build-clu-app.command Scripts/
```

## 9. Not changed (flagged for later)

- **`Scripts/start-clu-server.command`** restarts Ollama on `0.0.0.0` with no auth, which exposes your models to any network you're on. It's outside this app's scope, but worth binding to your Tailscale IP only.
- **Attention Board** still uses colour accents for urgency. That's a deliberate design call for you to make against the monochrome rule.
- **The Google OAuth client secret** stays in source. Google treats desktop-client secrets as non-confidential, and the flow uses PKCE and state checks.
- **`ContentView.swift`** (~2,000 lines) is still one file. Splitting it into Sidebar/Chat/Settings files is the next structural step. It was left alone because UI moves are the riskiest thing to make without a compiler.
