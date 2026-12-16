# Roadmap

What's planned for CLU, roughly in order. Ideas and pull requests are welcome; open an issue to discuss bigger changes first.

## Next

- **Developer ID signing and notarization**, so releases open without a Gatekeeper warning and Keychain access stays stable across updates.
- **Shortcuts actions** through App Intents ("Ask CLU", "Add to memory") once the build moves to an Xcode project, which App Intents metadata needs. Until then, `clu://ask?q=` links work from Shortcuts.
- **Approval sheet diff view** for scripts that change files, showing what would change before you approve.
- **File tools on the capability model.** The model's read-only file tools still use their own home-folder policy. Next, they read only folders granted to the task, through the same grants and log as commands.
- **Choose the working folder on the approval sheet**, and narrow a declared scope before approving it.
- **Log anchoring outside the Mac**: optionally record the action log's head hash somewhere a local program can't rewrite, such as a signed note in iCloud or a printed checksum.
- **Successor to `sandbox-exec`.** Track Apple's deprecation and move enforcement to an Endpoint Security or App Sandbox helper if the command-line tool goes away. Until then CLU fails closed if it's missing.

## Later

- **Images in chat** with vision models such as `qwen2.5vl`, alongside the existing on-device text recognition.
- **Calendar and Reminders** through EventKit, read-only first.
- **Conversation search by meaning** across all chats, using the same local embeddings as Smart recall.
- **iPhone companion** that talks to CLU on your Mac over your own network, with pairing and end-to-end encryption, never through a server.

## Done in 2.3

- **Capability-based approval gate.** Actions declare the folders, hosts, working folder and apps they need. You grant them per chat for 30 minutes, or remember them for 30 days. The macOS sandbox enforces them on every process and child process, with a host-filtering proxy for the network.
- **Hash-chained action log** with a plain-language viewer in Settings.
- **Run results as cards**, a running indicator, and model instructions that rule out describing output from code that hasn't run.
- File tools refuse the same protected places as the sandbox.

## Done in 2.2

- Quick Ask panel and the Services menu item
- Chat with a folder by retrieval, with PDF and Word support
- Read-only file tools through Ollama tool calling
- Write Like Me and the memory manager
- Optional chat encryption
- Hardened approval gate with prompt-injection tests, and CodeQL scanning
