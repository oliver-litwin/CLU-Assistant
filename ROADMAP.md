# Roadmap

What's planned for C.L.U., roughly in order. Ideas and pull requests are welcome; open an issue to discuss bigger changes first.

## Next

- **Developer ID signing and notarization**, so releases open without a Gatekeeper warning and Keychain access stays stable across updates.
- **Shortcuts actions** through App Intents ("Ask C.L.U.", "Add to memory") once the build moves to an Xcode project, which App Intents metadata needs. Until then, `clu://ask?q=` links work from Shortcuts.
- **Approval sheet diff view** for scripts that change files, showing what would change before you approve.
- **Per-folder permissions** for the file tools, so you can limit them to the folders you choose.

## Later

- **Images in chat** with vision models such as `qwen2.5vl`, alongside the existing on-device text recognition.
- **Calendar and Reminders** through EventKit, read-only first.
- **Conversation search by meaning** across all chats, using the same local embeddings as Smart recall.
- **iPhone companion** that talks to C.L.U. on your Mac over your own network, with pairing and end-to-end encryption, never through a server.

## Done in 2.2

- Quick Ask panel and the Services menu item
- Chat with a folder by retrieval, with PDF and Word support
- Read-only file tools through Ollama tool calling
- Write Like Me and the memory manager
- Optional chat encryption
- Hardened approval gate with prompt-injection tests, and CodeQL scanning
