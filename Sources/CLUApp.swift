import SwiftUI
import Carbon.HIToolbox

// MARK: - Global hotkey handler (C-compatible — no captures)

private func cluHotKeyHandler(
    _: EventHandlerCallRef?,
    _: EventRef?,
    _: UnsafeMutableRawPointer?
) -> OSStatus {
    Task { @MainActor in HotKeyAction.perform() }
    return noErr
}

// MARK: - Main window helper

/// Finds or recreates the chat window. Used by the hotkey, the menu bar icon
/// and the Dock menu, which used to do nothing once the window was closed.
enum MainWindow {
    static var window: NSWindow? {
        NSApp.windows.first { w in
            w.canBecomeKey
                && w.sheetParent == nil
                && !(w is NSPanel)
                && !(w.identifier?.rawValue.contains("Settings") ?? false)
                && !w.title.hasSuffix("Settings")
        }
    }

    static func show() {
        NSApp.activate()
        if let w = window {
            w.makeKeyAndOrderFront(nil)
        } else if let url = URL(string: "clu://show") {
            // No window left: an incoming URL makes SwiftUI open a fresh one.
            NSWorkspace.shared.open(url)
        }
    }
}

// MARK: - App

@main
struct CLUApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) var appDelegate
    /// One model for the chat window and the Settings window.
    @StateObject private var vm = ChatViewModel()

    var body: some Scene {
        WindowGroup {
            ContentView(vm: vm)
                .frame(minWidth: 900, minHeight: 560)
                .onOpenURL { url in
                    NotificationCenter.default.post(name: .cluOpenURL, object: url)
                }
        }
        .windowStyle(.hiddenTitleBar)
        .defaultSize(width: 1160, height: 740)
        .commands {
            CommandGroup(replacing: .newItem) {
                Button("New Chat") {
                    NotificationCenter.default.post(name: .cluNewChat, object: nil)
                }
                .keyboardShortcut("n", modifiers: .command)
            }
            CommandGroup(replacing: .sidebar) {
                Button("Toggle Sidebar") {
                    NotificationCenter.default.post(name: .cluToggleSidebar, object: nil)
                }
                .keyboardShortcut("b", modifiers: .command)
            }
            CommandGroup(after: .textEditing) {
                Button("Find in Chat") {
                    NotificationCenter.default.post(name: .cluToggleSearch, object: nil)
                }
                .keyboardShortcut("f", modifiers: .command)
            }
            CommandMenu("Chat") {
                Button("Search Chats") {
                    NotificationCenter.default.post(name: .cluFocusSearch, object: nil)
                }
                .keyboardShortcut("k", modifiers: .command)
                Divider()
                Button("Previous Chat") {
                    NotificationCenter.default.post(name: .cluPreviousChat, object: nil)
                }
                .keyboardShortcut("[", modifiers: .command)
                Button("Next Chat") {
                    NotificationCenter.default.post(name: .cluNextChat, object: nil)
                }
                .keyboardShortcut("]", modifiers: .command)
            }
        }

        // Standard Mac Settings window: C.L.U. > Settings… (⌘,).
        Settings {
            CLUSettingsView(vm: vm)
        }
    }
}

// MARK: - App Delegate

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    private var hotKeyRef: EventHotKeyRef?
    private var eventHandlerRef: EventHandlerRef?
    private var statusItem: NSStatusItem?
    private let serviceProvider = CLUServiceProvider()

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.regular)
        registerGlobalHotKey()
        setupMenuBarIcon()
        // "Ask C.L.U." in the Services menu of every app.
        NSApp.servicesProvider = serviceProvider
        NSUpdateDynamicServices()
    }

    // ⌥Space — Quick Ask (or the main window) from any app, no permissions needed
    private func registerGlobalHotKey() {
        var eventType = EventTypeSpec(
            eventClass: OSType(kEventClassKeyboard),
            eventKind: OSType(kEventHotKeyPressed)
        )
        InstallEventHandler(
            GetApplicationEventTarget(),
            cluHotKeyHandler,
            1,
            &eventType,
            nil as UnsafeMutableRawPointer?,
            &eventHandlerRef
        )
        var hotKeyID = EventHotKeyID()
        hotKeyID.signature = FourCharCode(0x434C_5548) // 'CLUH'
        hotKeyID.id = 1
        RegisterEventHotKey(49, 2048, hotKeyID, GetApplicationEventTarget(), 0, &hotKeyRef)
    }

    // Menu bar icon — click to show/hide CLU
    private func setupMenuBarIcon() {
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        if let button = statusItem?.button {
            // Menu bar extras use a template symbol so they adapt to light, dark and tinted menu bars.
            if let image = NSImage(systemSymbolName: "bubble.left.fill", accessibilityDescription: "C.L.U.") {
                image.isTemplate = true
                button.image = image
            } else {
                button.title = "C.L.U."
                button.font = NSFont.systemFont(ofSize: 12, weight: .medium)
            }
            button.toolTip = "Show or hide C.L.U."
            button.action = #selector(statusItemClicked)
            button.target = self
            button.sendAction(on: [.leftMouseUp, .rightMouseUp])
        }
    }

    @objc private func statusItemClicked() {
        if NSApp.currentEvent?.type == .rightMouseUp {
            showStatusMenu()
        } else {
            toggleWindow()
        }
    }

    // Menu bar extras should always offer a way to quit (HIG: The menu bar).
    private func showStatusMenu() {
        let menu = NSMenu()
        let show = menu.addItem(withTitle: "Show C.L.U.", action: #selector(showMainWindow), keyEquivalent: "")
        show.target = self
        let quick = menu.addItem(withTitle: "Quick Ask", action: #selector(showQuickAsk), keyEquivalent: " ")
        quick.keyEquivalentModifierMask = [.option]
        quick.target = self
        let settings = menu.addItem(withTitle: "Settings\u{2026}", action: #selector(openSettingsFromMenu), keyEquivalent: ",")
        settings.target = self
        menu.addItem(.separator())
        menu.addItem(withTitle: "Quit C.L.U.", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        statusItem?.menu = menu
        statusItem?.button?.performClick(nil)
        statusItem?.menu = nil
    }

    @objc private func showMainWindow() {
        MainWindow.show()
    }

    @objc private func showQuickAsk() {
        QuickAskController.shared.show()
    }

    @objc private func openSettingsFromMenu() {
        let hadWindow = MainWindow.window != nil
        MainWindow.show()
        DispatchQueue.main.asyncAfter(deadline: .now() + (hadWindow ? 0 : 0.4)) {
            NotificationCenter.default.post(name: .cluOpenSettings, object: nil)
        }
    }

    @objc private func toggleWindow() {
        if let window = MainWindow.window, window.isVisible, NSApp.isActive {
            NSApp.hide(nil)
        } else {
            MainWindow.show()
        }
    }

    // Dock menu (right-click the Dock icon).
    func applicationDockMenu(_ sender: NSApplication) -> NSMenu? {
        let menu = NSMenu()
        let item = menu.addItem(withTitle: "New Chat", action: #selector(newChatFromDock), keyEquivalent: "")
        item.target = self
        let quick = menu.addItem(withTitle: "Quick Ask", action: #selector(showQuickAsk), keyEquivalent: "")
        quick.target = self
        return menu
    }

    @objc private func newChatFromDock() {
        let hadWindow = MainWindow.window != nil
        MainWindow.show()
        DispatchQueue.main.asyncAfter(deadline: .now() + (hadWindow ? 0 : 0.4)) {
            NotificationCenter.default.post(name: .cluNewChat, object: nil)
        }
    }

    func applicationWillTerminate(_ notification: Notification) {
        if let ref = hotKeyRef { UnregisterEventHotKey(ref) }
        if let ref = eventHandlerRef { RemoveEventHandler(ref) }
    }

    // Keep alive in menu bar even when window is closed
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { false }
}

// MARK: - Notification names

extension Notification.Name {
    static let cluNewChat        = Notification.Name("clu.newChat")
    static let cluOpenSettings   = Notification.Name("clu.openSettings")
    static let cluOpenURL        = Notification.Name("clu.openURL")
    static let cluToggleSearch   = Notification.Name("clu.toggleSearch")
    static let cluToggleSidebar  = Notification.Name("clu.toggleSidebar")
    static let cluFocusSearch    = Notification.Name("clu.focusSearch")
    static let cluPreviousChat   = Notification.Name("clu.previousChat")
    static let cluNextChat       = Notification.Name("clu.nextChat")
}
