# Contributing to C.L.U.

Thanks for helping. C.L.U. is a native macOS app, so most work is Swift and SwiftUI.

## Getting set up

You need macOS 26, Xcode 26 and [Ollama](https://ollama.com/download).

```bash
git clone https://github.com/oliver-litwin/C.L.U.-Assistant.git
cd C.L.U.-Assistant
./run-tests.command      # unit tests
./build-app.command      # build, install to /Applications and launch
./demo-mode.command      # launch with sample data, leaving your real chats alone
```

To work in Xcode, open `Package.swift` and run the **CLU** scheme.

## Before you open a pull request

- Run `./run-tests.command`. CI runs the same tests on every push and pull request.
- Add tests for logic you change. Anything to do with running code, reading files or handling web content needs tests that try to break it, like the ones in `Tests/CLUTests/CLUSecurityTests.swift`.
- Keep the build free of new warnings. The code builds under Swift 6 strict concurrency checking.
- Check both light and dark appearance, and VoiceOver labels on anything icon-only.
- Use demo mode for screenshots. Never commit real chats, memory or credentials.

## Ground rules for safety

These hold for every change:

1. **One gate.** Code only runs through `DispatchManager.propose`. Don't add another path.
2. **High risk always asks.** No setting or caller may auto-approve a high-risk action.
3. **Untrusted stays untrusted.** Web pages, search results, selected text, folder passages and anything read by a tool must mark the turn untrusted and be wrapped with `UntrustedContent.wrap`.
4. **Read-only tools stay read-only.** New tools for the model must not write, delete, run programs or use the network, and must go through `LocalTools.check` for paths.
5. **Personal data is private.** Write it with `PrivateFile.write` (owner-only, atomic). No secrets in source; use the Keychain.
6. **Local by default.** Nothing leaves the Mac unless the person set it up (a remote Ollama, web search, Google sign-in).

Changes to these areas get extra review. Please describe the threat you considered in the pull request.

## Style

- Follow the existing code: small files by feature, comments that explain why, not what.
- UI copy is short, plain and in sentence case. Use the system text styles from `Theme.swift`.
- Follow Apple's Human Interface Guidelines for layout, controls and accessibility.

## Reporting security problems

Please don't open a public issue. Use private vulnerability reporting as described in [SECURITY.md](SECURITY.md).
