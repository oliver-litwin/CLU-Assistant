# Changelog

All notable changes to C.L.U. are listed here.

## 2.1 (December 2026)

### Added
- First-run welcome: explains C.L.U., asks what to call you, checks Ollama and offers a one-click download of a model sized for your Mac.
- Settings window (C.L.U. > Settings…, ⌘,) with name, appearance (System, Light, Dark), model picker, Attention Board credentials and Smart recall.
- Smart recall: finds memories by meaning using a local embedding model, with keyword matching as a fallback.
- Light appearance support across the app.
- Starter suggestions on the empty chat screen.
- Menu bar menu (Show, Settings, Quit), Dock menu (New Chat), and a Chat menu with Search Chats, Previous Chat and Next Chat.
- Demo mode (`demo-mode.command`) with sample chats for screenshots.
- Release packager (`package-release.command`), test runner (`run-tests.command`), CI on GitHub Actions.
- Unit tests for context trimming, smart recall, storage and network locality.
- New app icon.

### Changed
- Long chats are trimmed to fit the model's context window, oldest first, so instructions and memory are never cut. Macs with 16 GB or more get a 16K context window.
- Chats moved from the preferences file to a private file in Application Support.
- The menu bar icon, ⌥Space and the Dock now reopen the window after it has been closed.
- No hard-coded user name: the greeting and the model's instructions use the name you set.
- Text uses system text styles; muted text meets WCAG AA contrast; minimum text size is 10 pt.

### Security
- Google OAuth credentials removed from source code; supplied through Settings or a git-ignored config file.
- App Transport Security limited to local networking; everything else requires HTTPS.
- Warning when the Ollama server is not on this Mac.
- Memory file and chat storage created readable by your user only.

### Accessibility
- Reduce Transparency and Reduce Motion respected.
- VoiceOver labels on all icon-only buttons.

## 2.0

- Native SwiftUI rebuild for macOS 26 with Liquid Glass.
