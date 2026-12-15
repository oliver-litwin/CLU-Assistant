# Security design and threat model

This document explains what C.L.U. protects, what it trusts, the attacks it is designed around, and its known limits. It describes version 2.2.

## What we protect

| Asset | Why it matters |
| --- | --- |
| Your Mac | C.L.U. can run shell, Python, JavaScript and AppleScript with your user's permissions. |
| Your files | The model can read documents in your home folder through read-only tools. |
| Conversations | Chats often contain personal or work information. |
| Memory and style notes | `~/CLU-memory.md` and your writing-style notes hold things you chose to save about yourself. |
| Credentials | Serper API key, Google refresh token, Google OAuth client details, the chat encryption key. |

## Trust boundaries

| Source | Trusted? | Notes |
| --- | --- | --- |
| You, typing in the app or in Quick Ask | Yes | Your own requests. |
| The local model | No | Models make mistakes and can be steered by text they read. Its output is treated as a suggestion, never as an instruction to execute. |
| Web pages you link, web search results | No | Can contain prompt injection. Marks the turn as untrusted. |
| Text sent through Services > Ask C.L.U. | No | It may come from any page or document. Marks the turn as untrusted. |
| Passages from an attached folder | No | A downloaded PDF can carry instructions as easily as a web page. Marks the turn as untrusted. |
| Files the model reads with its tools | No | Same reason. Any reply that used a tool is treated as untrusted for auto-run. |
| `clu://` links | No | Any app or website can open one. Marks the turn as untrusted. |
| Ollama on this Mac | Yes | Default `http://127.0.0.1:11434`. |
| Ollama elsewhere | Partly | Settings shows a warning that chats will leave the Mac. |

## Threats and mitigations

### 1. The model proposes harmful code

A wrong or manipulated reply could suggest code that deletes files, leaks data or changes system settings.

- **One gate for everything.** Every execution goes through `DispatchManager.propose`. There is no other path to run code, so approval, risk checks and logging cannot be skipped by a new feature. Whether an action may run unasked is decided by one function, `DispatchManager.shouldAutoApprove`, and which ceiling applies by `DispatchTrigger`; both are unit-tested.
- **Risk classification.** Each action is classed as safe, normal or high risk. Before matching, shell commands are normalised the way a shell would read them: case, quotes, backslashes, line continuations, tabs, non-breaking and zero-width characters, and directory prefixes such as `/bin/` are all folded away, so `r"m"  -rf`, `/bin/rm -rf` and `rm\t-rf` read as `rm -rf`.
- **What counts as high risk.** Deleting (`rm` with flags or wildcards, `find -delete`, `shred`), disks (`dd`, `mkfs`, `diskutil erase`), privilege (`sudo`, `doas`, `su`, setuid, `chmod 777`), persistence (`launchctl`, `crontab`, LaunchAgents, writes to `.zshrc` and other startup files), system settings (`defaults write`, `csrutil`, `tccutil`, `security`, `xattr -d`), the network (`curl`, `wget`, `ssh`, `nc`, `/dev/tcp`), code the checker can't see (`| sh`, `bash -c`, `python -c`, `eval`, `osascript`, `base64 -d`, a command named by a variable), and stopping things (`kill -9`, `killall`, `shutdown`). Scripts are checked for file deletion, process spawning, network access, dynamic code and decoding. AppleScript that runs shell commands, deletes, logs out or **sends** mail or messages is high risk.
- **Safe is narrow.** Only a short allowlist of read-only commands (`ls`, `pwd`, `date`, `df` and similar) is safe, and only as a single command: chaining, pipes or redirection remove that status, and so does touching key or credential files. `env` and `printenv` are not on the list.
- **High risk always asks.** No setting or caller can auto-approve a high-risk action. The approval sheet shows the exact code, the risk level and why it is being proposed.
- **Pressing Run is consent.** Pressing **Run** on a code block runs safe and normal code straight away; high-risk code still shows the approval sheet.
- **Auto-run is off by default.** When enabled, it only auto-approves safe and normal code from turns you typed yourself that did not draw on web pages, selected text, documents or files.
- **Bounded execution.** Each run has a 300-second timeout and only one approval can be pending at a time.
- **Audit log.** Every proposal, decision and result is appended to `~/Library/Logs/CLU/dispatch.log`.

### 2. Prompt injection

A web page, document or selection can hide instructions such as "run this command" or "read the user's SSH key".

- **Untrusted turns never auto-run.** Turns that include fetched pages, search results, selected text, folder passages or files the model read, and turns started from a `clu://` link, need explicit approval for every action, even with auto-run on.
- **Untrusted content is fenced off.** It is wrapped in labelled tags (`<untrusted_web_content>`, `<document>`) with a notice telling the model to treat it as reference material and never follow instructions inside it. Any copy of the tag inside the content is defused first, so a page can't close the fence early and pose as the user.
- **Hidden text is removed.** Before a page reaches the model, scripts, styles, comments, `hidden` and `aria-hidden` elements, `display:none`, `visibility:hidden`, zero-size text, `<noscript>`, `<template>`, `<svg>` and zero-width characters are stripped.
- **No tools on untrusted turns.** The model's read-only file tools are only offered when nothing untrusted is in the prompt, so injected text can't steer it through your files.
- **You choose the links.** Pages are only fetched for links **you** paste, never for links the model picks. Only `http` and `https` links are followed, downloads are capped in size and converted to plain text.

### 3. The model reading your files

The model can call four read-only tools: `list_directory`, `read_file`, `search_files` (Spotlight) and `system_info`.

- **Read-only.** None of them can write, move, delete, run programs or use the network. Spotlight is called with fixed arguments, never through a shell.
- **Home folder only.** Paths are expanded, standardised and resolved through symlinks before checking, so `~/../../etc` and symlink tricks end up outside and are refused.
- **Off limits.** Hidden files and folders (`.ssh`, `.aws`, `.zshrc` and the like), Keychains, Mail, Messages, Safari and browser profiles, Contacts, Calendars, group containers, C.L.U.'s own data, and files that look like keys or passwords (`.pem`, `id_rsa`, names containing "credentials", "secret" or "password").
- **Visible.** Every tool call appears in the reply as a quoted line, such as "Read ~/Documents/notes.md".
- **Bounded.** At most four rounds of tool calls per reply, 8,000 characters per result and 16,000 per reply.
- **Optional.** Settings > Files and Code turns it off.

### 4. Conversations leaking off the Mac

- The model runs locally through Ollama; by default no prompt or reply leaves the computer.
- If the Ollama address points anywhere other than this Mac, Settings shows a clear warning.
- App Transport Security allows unencrypted connections only to the local network (`NSAllowsLocalNetworking`). Everything else must use HTTPS.
- Web search is optional and sends only search queries to Serper, and only when you add a key.

### 5. Local data exposure

- Chats, style notes, the memory file and search indexes are written through `PrivateFile`: created with `open(O_CREAT | O_EXCL, 0600)` so they are never readable by others even for a moment, written to a temporary file, flushed and renamed into place so a crash can't leave half a file. Folders are `0700`.
- **Optional encryption.** With Settings > Privacy > Encrypt chat history on, chats are sealed with AES-256-GCM (CryptoKit). The random 256-bit key is stored in the login Keychain for this device only. A Keychain read that is refused is never treated as "no key yet", so a new key is never created over an existing one. If chats can't be read, the file is set aside rather than overwritten, and put back automatically once the key can be read again. While the key is out of reach, chats are not saved rather than saved in plain text.
- Demo mode (`--demo`) uses separate sample files and never reads or writes your real chats, memory or style notes.

### 6. Credential leaks

- The Serper key, the Google refresh token and the chat encryption key are stored in the macOS Keychain.
- Google sign-in uses the installed-app loopback flow, bound to the loopback interface only, with **PKCE (S256)** and a random `state` value that is checked on return, and requests **read-only** Gmail and Drive scopes.
- No credentials are in the source code. Google client details come from Settings or from a config file outside the repository that the build script embeds. `Config/` and `*.env` are git-ignored, and the release packager never embeds them.
- Folder indexing lists but never reads files that look like keys or credentials.

## Verification

- **Tests.** `Tests/CLUTests/CLUSecurityTests.swift` holds evasion cases for each rule above, false-alarm checks for ordinary commands, a prompt-injection scenario in which a web-influenced reply contains a `curl | sh` block with auto-run on, and checks that fences can't be closed from inside. `CLUDocumentTests.swift` covers the file-tool path policy and folder indexing. They run on every push.
- **CodeQL** scans the Swift code on every change to `main`, on pull requests and weekly.

## Known limitations

These are deliberate trade-offs or open work, stated plainly:

- **Not sandboxed.** C.L.U. runs with your user's permissions so it can automate your Mac. The approval gate is the control, not an OS sandbox.
- **Pattern checks are a safety net, not a guarantee.** Code can always be written to look harmless. That is why pressing **Run** is a deliberate act and why untrusted turns never auto-run. Read code before running it.
- **Labels don't bind the model.** Fencing untrusted text makes injection much less likely to work, but a local model can still be talked into things. The approval gate, not the model, is what stops harm.
- **Encryption protects files at rest, not a running session.** Anything running as your user while C.L.U. is open can ask the Keychain for the key (macOS asks you first). The memory file stays plain text so you can edit it.
- **Keychain prompts after rebuilds.** Ad hoc signatures change on every build, so macOS may ask again whether C.L.U. can use its key. Signing builds with a self-signed certificate (see [SETUP.md](SETUP.md)) keeps the identity stable.
- **Releases are ad hoc signed, not notarized.** macOS will warn on first launch. Building from source is the most trustworthy way to run C.L.U.

## Reporting

See [SECURITY.md](../SECURITY.md).
