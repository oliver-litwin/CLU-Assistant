# Security design and threat model

This document explains what CLU protects, what it trusts, the attacks it is designed around, and its known limits. It describes the current `main` branch, including the capability-based gate listed under Unreleased in the changelog.

## What we protect

| Asset | Why it matters |
| --- | --- |
| Your Mac | CLU can run shell, Python, JavaScript and AppleScript, inside a sandbox limited to what you grant. |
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
| Text sent through Services > Ask CLU | No | It may come from any page or document. Marks the turn as untrusted. |
| Passages from an attached folder | No | A downloaded PDF can carry instructions as easily as a web page. Marks the turn as untrusted. |
| Files the model reads with its tools | No | Same reason. Any reply that used a tool is treated as untrusted for auto-run. |
| `clu://` links | No | Any app or website can open one. Marks the turn as untrusted. |
| Ollama on this Mac | Yes | Default `http://127.0.0.1:11434`. |
| Ollama elsewhere | Partly | Settings shows a warning that chats will leave the Mac. |

## Threats and mitigations

### 1. The model proposes harmful code

A wrong or manipulated reply could suggest code that deletes files, leaks data or changes system settings. CLU's answer is **capabilities**: each action may touch only what it declared and you granted, and macOS enforces that on the process and everything it starts. What the command text looks like is a second signal, not the control.

#### The capability model

There are four kinds of capability:

| Capability | Scope | Shown on the sheet as |
| --- | --- | --- |
| `filesystem` | One folder, read or read-and-write | "Read files in ~/Documents" / "Read and change files in ~/Projects/site" |
| `network` | One host: exact (`api.github.com`), subdomains (`*.github.com`) or host and port (`localhost:11434`). A plain host covers ports 80 and 443 only | "Connect to api.github.com" |
| `shell` | Running processes, with one working folder they may read and change | "Run commands in ~/Projects/site" or "…in a temporary workspace" |
| `appleScript` | Sending Apple Events to one app, by bundle ID | "Control Finder" |

Python and JavaScript run as processes, so they need a `shell` capability like any command. Keyboard and mouse automation counts as controlling System Events. It is approved one action at a time and never remembered.

Paths are compared the way the kernel sees them: absolute, with `..` removed and symlinks resolved. So `~/Projects/../.ssh`, and a symlink inside a granted folder that points out of it, are both outside the grant. Folder scopes match whole path components, so `~/Projects2` is not inside `~/Projects`.

#### 1. Declare

Before anything runs, `CapabilityInference` reads the action and declares what it needs:

- **Shell commands:** files from paths and redirections, read or write depending on the command and the argument's position; the working folder from a leading `cd`; hosts from URLs and package managers (pip, npm, brew, gem, cargo, go); nested `bash -c`, `eval`, `$(…)` and `osascript -e`.
- **Python and JavaScript:** path and URL literals, with writes recognised from the calls on the same line.
- **AppleScript:** `tell application …` targets resolved to installed apps; paths; `do shell script`, read as a shell command.

The default working folder is the folder attached to the chat. If there isn't one, it's a per-task temporary workspace.

Some things are refused outright and never reach the sheet:

- protected places (below);
- tools that open connections CLU can't limit to named hosts (`ssh`, `scp`, `nc`, `telnet`, `git@…` remotes);
- `open`, which would start apps outside the sandbox;
- AppleScript targeting an app that isn't installed.

#### 2. Decide

`DispatchManager.propose` remains the single gate. `DispatchManager.decide` is one tested function. An action runs without asking only when **all** of these hold:

- nothing rules it out;
- the turn is trusted;
- its risk is below high and within the caller's ceiling (Run button: normal; auto-run: normal, or nothing for untrusted turns);
- **every capability it needs is already granted for this task.**

Otherwise the approval sheet appears.

#### 3. Grant

The sheet lists the scope first, in plain language. Capabilities already granted are marked as such and broad ones are flagged. Then it says how long the grant lasts, and shows the exact command underneath.

- Approving grants the new capabilities **for this chat, for 30 minutes**. Task grants live in memory only, so quitting CLU ends them.
- **"Remember for 30 days"** is off by default. Remembered grants are saved owner-only, listed in **Settings > Permissions** with their expiry, and can be revoked one by one or all at once.
- Nothing is granted silently, and nothing is granted forever.

#### 4. Enforce

`SandboxRunner` starts every process action under `/usr/bin/sandbox-exec` with a Seatbelt profile built from the action's capabilities (`SandboxProfile`).

**Files**
- Everything is denied by default.
- Programs may run and read the system files they need. Home folders, external volumes and other temp files are unreadable.
- Granted folders are readable. Folders granted read-and-write, the working folder and the action's own temp folder are writable.
- **Protected places are denied last**, so no grant can reach them, not even a grant of the whole home folder:
  - credentials (`.ssh`, `.gnupg`, `.aws`, cloud CLI configs, `.netrc`, shell startup files, which often hold API keys);
  - Keychains, Mail, Messages, Safari, Contacts, Calendars;
  - CLU's own data and its action log.
- Places that would let a script run again later (`LaunchAgents`, `LaunchDaemons`, `Preferences`) and CLU's memory file are never writable.

**Child processes**
- The kernel applies the profile to every process the action starts: shells calling shells, interpreters started from scripts, `do shell script`. A child can add a stricter sandbox but never loosen this one; a nested `sandbox-exec` with `(allow default)` still can't write outside the grant.
- Opening apps (`lsopen`) is never allowed, so a command can't escape by launching something unsandboxed.

**Network**
- The profile allows outbound connections only to a local `EgressProxy` started for that action.
- The proxy passes HTTPS tunnels and plain HTTP requests to granted hosts only. It answers anything else with 403 and records the host.
- DNS isn't reachable either, so tools that ignore the proxy settings simply can't connect.

**Apple Events**
- Allowed only to the bundle IDs granted.

**Process setup**
- Each process gets a clean environment, so the app's own variables and any secrets in them aren't passed on.
- Shells start without startup files.
- Each action gets a fresh temp folder.
- Fail closed: if `sandbox-exec` is missing, nothing runs.

#### 5. Re-prompt or block

After a run, CLU looks for anything the sandbox refused:

- **Hosts:** exactly, from the proxy.
- **Paths:** best effort, from "Operation not permitted" messages.

If something was refused, the sheet appears again, explains what the action tried to reach, and asks for just that. If you allow it, the action **runs again from the start**. Protected places are never offered. This happens at most twice per action; after that, or if you deny, the result stands as blocked.

#### Risk classification, as a second signal

Each action is still classed as safe, normal or high risk from its text. High risk always asks, whatever is granted.

Before matching, shell commands are normalised the way a shell would read them: case, quotes, backslashes, line continuations, tabs, non-breaking and zero-width characters, and directory prefixes such as `/bin/` are all folded away. So `r"m"  -rf`, `/bin/rm -rf` and `rm\t-rf` all read as `rm -rf`.

High risk covers:
- deleting: `rm` with flags or wildcards, `find -delete`, `shred`;
- disks: `dd`, `mkfs`, `diskutil erase`;
- privilege: `sudo`, `doas`, `su`, setuid, `chmod 777`;
- persistence: `launchctl`, `crontab`;
- system settings: `defaults write`, `csrutil`, `tccutil`, `security`;
- network tools: `curl`, `wget`, `ssh`, `nc`;
- code the checker can't see: `| sh`, `bash -c`, `python -c`, `eval`, `base64 -d`, a command named by a variable;
- stopping things: `kill -9`, `killall`, `shutdown`;
- AppleScript that runs shell commands, deletes, logs out or **sends** mail or messages.

#### Action log

`~/Library/Logs/CLU/actions.log` is append-only, owner-only (`0600` in a `0700` folder) and one JSON object per line.

**What it records**
- every proposal, with its declared scope and risk;
- every automatic or manual approval, grant, denial, block, execution (scope and exit status, plus any refused hosts or paths), re-prompt, revocation and expiry;
- the model's file-tool reads.

**How tampering shows**
- Each entry stores the SHA-256 of the entry before it, and its own hash over the entry with keys sorted.
- Changing, deleting or reordering any entry breaks the chain from that point. Re-hashing an edited entry breaks the next link.
- The newest sequence number and hash are also stored outside the file, so cutting entries off the end, or deleting the file, is detected.
- **Settings > Permissions > Verify** walks the chain and says where it breaks.
- Sandboxed code can never write to the log.

#### Other limits

- **Bounded execution.** Each run has a 300-second timeout, and only one approval can be pending at a time.
- **Auto-run is off by default.**

### 1b. The model misreporting what ran

A model can describe output it never saw, which would make a blocked or declined action look done.

- Every result reaches the model as a fixed-format message: ✅ or ⚠️ when the code ran, with its exit status, run time and output; ⛔️ when it didn't, saying that nothing ran. The chat shows the same message as a card.
- The model's instructions, under every persona, say that only those messages mean something ran, and forbid predicting or describing output before it arrives.
- Declining a block leaves a "Not run" note in the chat without asking the model to reply.
- This lowers the risk; it can't remove it, because a local model can still ignore instructions. The card, not the model's prose, is the record of what happened, and so is the action log.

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
- **Off limits.** Hidden files and folders (`.ssh`, `.aws`, `.zshrc` and the like), Keychains, Mail, Messages, Safari and browser profiles, Contacts, Calendars, group containers, CLU's own data, and files that look like keys or passwords (`.pem`, `id_rsa`, names containing "credentials", "secret" or "password"). The tools also refuse every place the command sandbox protects, from the same list, so CLU's action log and shell startup files are closed to both.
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

- **Tests.** They run on every push.
  - `Tests/CLUTests/CLUSecurityTests.swift`:
    - evasion cases for each risk rule;
    - false-alarm checks for ordinary commands;
    - a prompt-injection scenario in which a web-influenced reply contains a `curl | sh` block with auto-run on;
    - checks that fences can't be closed from inside.
  - `CLUCapabilityTests.swift`, the capability gate:
    - **real escape attempts run under the sandbox on macOS:** writing and reading outside a granted folder, `../` traversal, a symlink out of the grant, Python and nested shells writing outside the parent's grant, a nested `sandbox-exec` trying to widen it, network calls with no grant, and a connection to a host that wasn't granted;
    - protected places under a whole-home grant;
    - environment hygiene;
    - coverage, inference and decision rules;
    - AppleScript targeting an app that wasn't granted;
    - profile generation, including attempts to inject rules through folder names;
    - **action-log tampering:** edits, re-hashed edits, deletions, reordering, truncation and a deleted file are all detected.
  - `CLURunReportTests.swift`: result messages round-trip for every outcome, older formats still read, not-run wording, the model's run rules, capability log forms, and the file tools refusing protected places.
  - `CLUDocumentTests.swift`: the file-tool path policy and folder indexing.
- **CodeQL** scans the Swift code on every change to `main`, on pull requests and weekly.

## Known limitations

These are deliberate trade-offs or open work, stated plainly:

- **`sandbox-exec` is deprecated.** Apple marks the command-line sandbox as deprecated, though it still works and other developer tools depend on it. If a future macOS removes it, CLU stops running commands (fail closed) until the enforcement moves to another mechanism. The roadmap tracks this.
- **Declared scope is a best reading.** CLU works out an action's needs from its text, so it can under-declare. That can only make an action fail and re-prompt; the sandbox never allows what wasn't granted. It can also over-declare, for example a whole folder when a script touches one file in it. Scopes are folders by design.
- **File re-prompts are best effort.** Hosts refused by the proxy are known exactly. Refused paths are recovered from error messages, so a program that hides its errors is simply blocked, with no offer to widen.
- **An app grant is that app's power.** Allowing AppleScript to control Safari or Mail lets the script do anything those apps can do, including Safari loading pages outside CLU's network scope. The sheet names the app, and System Events is flagged as broad.
- **Only HTTP and HTTPS reach the network.** SSH, raw sockets and other protocols are blocked rather than scoped.
- **Plain AppleScript dialogs and notifications** (`display dialog` outside a `tell` block) can't reach the window server from inside the sandbox. Tell an app to show them instead.
- **The log is tamper-evident, not tamper-proof.** A program running as you could rewrite the whole log and its stored head together. The chain catches edits, deletions, reordering and truncation. Anchoring the head outside the Mac is on the roadmap.
- **Risk patterns are a second signal.** Code can always be written to look harmless; the sandbox, not the pattern check, is what limits it.
- **Labels don't bind the model.** Fencing untrusted text makes injection much less likely to work, but a local model can still be talked into things. The approval gate, not the model, is what stops harm.
- **Encryption protects files at rest, not a running session.** Anything running as your user while CLU is open can ask the Keychain for the key (macOS asks you first). The memory file stays plain text so you can edit it.
- **Keychain prompts after rebuilds.** Ad hoc signatures change on every build, so macOS may ask again whether CLU can use its key. Signing builds with a self-signed certificate (see [SETUP.md](SETUP.md)) keeps the identity stable.
- **Releases are ad hoc signed, not notarized.** macOS will warn on first launch. Building from source is the most trustworthy way to run CLU

## Reporting

See [SECURITY.md](../SECURITY.md).
