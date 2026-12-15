import SwiftUI
import AppKit

// =============================================================================
//  QuickAsk.swift
//  ---------------------------------------------------------------------------
//  A Spotlight-style panel for quick questions from any app (⌥Space), and the
//  "Ask C.L.U." Services menu item, which opens the same panel with the
//  selected text attached. Every quick ask is saved as a normal chat, so
//  "Open in C.L.U." just brings the main window forward.
// =============================================================================

/// What ⌥Space does. Stored under `clu.hotkeyAction`.
@MainActor
enum HotKeyAction {
    static let key = "clu.hotkeyAction"
    static let quickAsk = "quick"
    static let mainWindow = "window"

    static func perform() {
        if UserDefaults.standard.string(forKey: key) == mainWindow {
            MainWindow.show()
        } else {
            QuickAskController.shared.toggle()
        }
    }
}

@MainActor
final class QuickAskState: ObservableObject {
    @Published var question = ""
    @Published var askedQuestion: String?
    @Published var selectedText: String?
    /// The chat this panel's answer lives in.
    @Published var sessionId: String?
    @Published var notice: String?

    func reset(selectedText: String? = nil) {
        question = ""
        askedQuestion = nil
        sessionId = nil
        notice = nil
        self.selectedText = selectedText
    }
}

@MainActor
final class QuickAskController {
    static let shared = QuickAskController()

    let state = QuickAskState()
    private weak var vm: ChatViewModel?
    private var panel: QuickAskPanel?

    static let width: CGFloat = 680

    func attach(_ vm: ChatViewModel) {
        self.vm = vm
    }

    var isVisible: Bool { panel?.isVisible ?? false }

    func toggle() {
        isVisible ? close() : show()
    }

    func show(selectedText: String? = nil) {
        guard let vm else { MainWindow.show(); return }
        let answering = vm.isStreaming && state.sessionId == vm.currentSessionId
        if selectedText != nil || !answering {
            state.reset(selectedText: selectedText.map { String($0.prefix(8000)) })
        }
        let panel = self.panel ?? makePanel(vm: vm)
        self.panel = panel
        place(panel)
        panel.makeKeyAndOrderFront(nil)
        NotificationCenter.default.post(name: .cluQuickAskShown, object: nil)
    }

    func close() {
        panel?.orderOut(nil)
    }

    func openInApp() {
        close()
        MainWindow.show()
    }

    func submit() {
        guard let vm else { return }
        let question = state.question.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !question.isEmpty else { return }
        guard !vm.isStreaming else {
            state.notice = "C.L.U. is still answering another message."
            return
        }
        vm.newChat()
        state.sessionId = vm.currentSessionId
        state.askedQuestion = question
        state.question = ""
        state.notice = nil
        if let selection = state.selectedText {
            // Selected text can come from any page or document, so the turn is
            // treated like web content: nothing in the reply runs unasked.
            let query = "\(question)\n\nSelected text:\n\"\"\"\n\(selection)\n\"\"\""
            vm.send(text: query, origin: .selectedText)
        } else {
            vm.send(text: question, origin: .typed)
        }
    }

    /// Keeps the top edge fixed while the answer grows.
    func fit(height: CGFloat) {
        guard let panel, height > 0 else { return }
        var frame = panel.frame
        let top = frame.maxY
        frame.size = NSSize(width: Self.width, height: ceil(height))
        frame.origin.y = top - frame.height
        panel.setFrame(frame, display: true)
    }

    private func makePanel(vm: ChatViewModel) -> QuickAskPanel {
        let root = QuickAskView(vm: vm, state: state, controller: self)
        let host = NSHostingView(rootView: root)
        host.sizingOptions = []
        let panel = QuickAskPanel(contentRect: NSRect(x: 0, y: 0, width: Self.width, height: 72))
        panel.contentView = host
        return panel
    }

    /// Centred on the screen with the pointer, a little above the middle.
    private func place(_ panel: QuickAskPanel) {
        let mouse = NSEvent.mouseLocation
        let screen = NSScreen.screens.first { NSMouseInRect(mouse, $0.frame, false) } ?? NSScreen.main
        guard let visible = screen?.visibleFrame else { return }
        let top = visible.maxY - visible.height * 0.2
        let height = panel.frame.height
        panel.setFrame(NSRect(x: visible.midX - Self.width / 2, y: top - height, width: Self.width, height: height),
                       display: false)
    }
}

final class QuickAskPanel: NSPanel {
    init(contentRect: NSRect) {
        super.init(contentRect: contentRect,
                   styleMask: [.borderless, .nonactivatingPanel, .fullSizeContentView],
                   backing: .buffered, defer: false)
        isFloatingPanel = true
        level = .floating
        hidesOnDeactivate = false
        isMovableByWindowBackground = true
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient]
        isOpaque = false
        backgroundColor = .clear
        hasShadow = true
        isReleasedWhenClosed = false
        animationBehavior = .utilityWindow
        title = "Quick Ask"
        setAccessibilityRole(.popover)
    }

    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }

    /// Escape closes, like Spotlight.
    override func cancelOperation(_ sender: Any?) {
        QuickAskController.shared.close()
    }

    /// Clicking anywhere else closes it. A reply keeps going in the chat.
    override func resignKey() {
        super.resignKey()
        QuickAskController.shared.close()
    }
}

// MARK: - View

struct QuickAskView: View {
    @ObservedObject var vm: ChatViewModel
    @ObservedObject var state: QuickAskState
    let controller: QuickAskController

    @FocusState private var fieldFocused: Bool
    @State private var answerHeight: CGFloat = 0

    private static let suggestions = ["Summarise this", "Explain this", "Draft a reply", "Fix the grammar", "Translate into Polish"]

    private var answer: ChatMessage? {
        guard let id = state.sessionId, vm.currentSessionId == id else { return nil }
        return vm.messages.last { $0.role == .assistant }
    }

    var body: some View {
        VStack(spacing: 0) {
            panelBody
                .fixedSize(horizontal: false, vertical: true)
                .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { controller.fit(height: $0) }
            Spacer(minLength: 0)
        }
        .frame(width: QuickAskController.width)
        .onAppear { fieldFocused = true }
        .onReceive(NotificationCenter.default.publisher(for: .cluQuickAskShown)) { _ in fieldFocused = true }
    }

    private var panelBody: some View {
        VStack(alignment: .leading, spacing: 0) {
            if let selection = state.selectedText {
                HStack(alignment: .top, spacing: 8) {
                    Image(systemName: "text.quote")
                        .font(.callout).foregroundColor(.cluMuted)
                        .accessibilityHidden(true)
                    Text(selection)
                        .font(.callout).foregroundColor(.cluMuted)
                        .lineLimit(2)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    Button { state.selectedText = nil } label: {
                        Image(systemName: "xmark.circle.fill").foregroundColor(.cluMuted)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Remove selected text")
                }
                .padding(.horizontal, 20).padding(.top, 14)
                .accessibilityElement(children: .combine)
                .accessibilityLabel("Selected text: \(selection.prefix(200))")
            }

            HStack(spacing: 12) {
                Image(systemName: "sparkle")
                    .font(.system(size: 20, weight: .medium)).foregroundColor(.cluInk)
                    .accessibilityHidden(true)
                TextField(state.selectedText == nil ? "Ask C.L.U." : "What should C.L.U. do with this?",
                          text: $state.question)
                    .textFieldStyle(.plain)
                    .font(.system(size: 22))
                    .foregroundColor(.cluInk)
                    .focused($fieldFocused)
                    .onSubmit { controller.submit() }
                    .accessibilityLabel("Question for C.L.U.")
                if vm.isStreaming && answer != nil {
                    ProgressView().controlSize(.small)
                }
            }
            .padding(.horizontal, 20)
            .frame(height: 64)

            if state.selectedText != nil && state.askedQuestion == nil && state.question.isEmpty {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 6) {
                        ForEach(Self.suggestions, id: \.self) { suggestion in
                            Button(suggestion) {
                                state.question = suggestion
                                controller.submit()
                            }
                            .buttonStyle(CLUSecondaryButtonStyle())
                        }
                    }
                    .padding(.horizontal, 20)
                }
                .padding(.bottom, 14)
            }

            if let notice = state.notice {
                Text(notice)
                    .font(.callout).foregroundColor(.cluMuted)
                    .padding(.horizontal, 20).padding(.bottom, 14)
            }

            if let answer {
                Divider().background(Color.cluInk.opacity(0.08))
                ScrollView {
                    Text(Self.render(answer.content.isEmpty ? "\u{2026}" : answer.content))
                        .font(.body)
                        .foregroundColor(.cluInk)
                        .textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.horizontal, 20).padding(.vertical, 14)
                        .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { answerHeight = $0 }
                }
                .frame(height: min(max(answerHeight, 44), 380))

                Divider().background(Color.cluInk.opacity(0.08))
                HStack(spacing: 8) {
                    if let asked = state.askedQuestion {
                        Text(asked)
                            .font(.caption).foregroundColor(.cluMuted)
                            .lineLimit(1)
                    }
                    Spacer()
                    Button("Copy") {
                        NSPasteboard.general.clearContents()
                        NSPasteboard.general.setString(answer.content, forType: .string)
                    }
                    .buttonStyle(CLUSecondaryButtonStyle())
                    .disabled(answer.isStreaming)
                    Button("Open in C.L.U.") { controller.openInApp() }
                        .buttonStyle(CLUSecondaryButtonStyle())
                        .keyboardShortcut("o", modifiers: .command)
                        .help("Continue this chat in the main window (\u{2318}O)")
                }
                .padding(.horizontal, 16).padding(.vertical, 10)
            }
        }
        .background(Color.cluPaper.opacity(0.35))
        .glassEffect(.regular, in: RoundedRectangle(cornerRadius: 22, style: .continuous))
        .clipShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 22, style: .continuous).strokeBorder(Color.cluInk.opacity(0.10)))
    }

    private static func render(_ markdown: String) -> AttributedString {
        let options = AttributedString.MarkdownParsingOptions(interpretedSyntax: .inlineOnlyPreservingWhitespace)
        return (try? AttributedString(markdown: markdown, options: options)) ?? AttributedString(markdown)
    }
}

// MARK: - Services menu

/// "Ask C.L.U." in every app's Services menu (and the right-click menu for
/// selected text). Declared under NSServices in Info.plist.
@MainActor
final class CLUServiceProvider: NSObject {
    @objc func askCLU(_ pboard: NSPasteboard, userData: String?, error: AutoreleasingUnsafeMutablePointer<NSString?>) {
        let text = pboard.string(forType: .string)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        guard !text.isEmpty else {
            error.pointee = "Select some text first." as NSString
            return
        }
        QuickAskController.shared.show(selectedText: text)
    }
}

extension Notification.Name {
    static let cluQuickAskShown = Notification.Name("clu.quickAskShown")
}
