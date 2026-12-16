import SwiftUI
import AppKit
import UniformTypeIdentifiers

// Main pane: welcome screen, message list, input bar, toolbar and drag-and-drop.

// MARK: - Main Content

struct MainContentView: View {
    @ObservedObject var vm: ChatViewModel
    @Binding var sidebarVisible: Bool
    @FocusState private var inputFocused: Bool
    @State private var autoRunHovered = false
    @State private var isDragTargeted = false
    @State private var showInlineSearch = false
    @State private var showAttachMenu = false
    @FocusState private var inlineSearchFocused: Bool
    @State private var showRenameChat = false
    @State private var renameChatText = ""

    private let maxContentWidth: CGFloat = 760

    private func greet(_ phrase: String, _ end: String) -> String {
        let name = vm.firstName
        return name.isEmpty ? phrase + end : "\(phrase), \(name)\(end)"
    }

    private var greetingText: String {
        let h = Calendar.current.component(.hour, from: Date())
        if h < 5  { return greet("Up late", "?") }
        if h < 12 { return greet("Good morning", ".") }
        if h < 17 { return greet("Good afternoon", ".") }
        if h < 21 { return greet("Good evening", ".") }
        return greet("Still going", "?")
    }

    var body: some View {
        ZStack {
            // Transparent — the window-wide glass backdrop shows through
            Color.clear

            if !vm.messages.isEmpty {
                VStack(spacing: 0) {
                    // ⌘F inline search bar
                    if showInlineSearch {
                        HStack(spacing: 8) {
                            Image(systemName: "magnifyingglass")
                                .font(.callout).foregroundColor(.cluMuted)
                            TextField("Search messages…", text: $vm.inlineSearchQuery)
                                .textFieldStyle(.plain)
                                .font(.body)
                                .foregroundColor(.cluText)
                                .focused($inlineSearchFocused)
                                .onSubmit { /* keep open */ }
                            if !vm.inlineSearchQuery.isEmpty {
                                let matchCount = vm.messages.filter {
                                    $0.content.localizedCaseInsensitiveContains(vm.inlineSearchQuery)
                                }.count
                                Text("\(matchCount) result\(matchCount == 1 ? "" : "s")")
                                    .font(.subheadline)
                                    .foregroundColor(.cluMuted)
                            }
                            Button {
                                showInlineSearch = false
                                vm.inlineSearchQuery = ""
                            } label: {
                                Image(systemName: "xmark")
                                    .font(.subheadline.weight(.medium))
                                    .foregroundColor(.cluMuted)
                            }
                            .buttonStyle(.plain)
                            .keyboardShortcut(.escape, modifiers: [])
                        }
                        .padding(.horizontal, 14)
                        .padding(.vertical, 8)
                        .glassEffect(.regular, in: Capsule(style: .continuous))
                        .frame(maxWidth: 420)
                        .padding(.top, 44)
                        .padding(.bottom, 4)
                        .transition(.move(edge: .top).combined(with: .opacity))
                    }

                    // Chat scrolls edge-to-edge; the glass input FLOATS over it
                    // so content slides beneath the pill — the Liquid Glass moment.
                    ZStack(alignment: .bottom) {
                        chatView

                        VStack(spacing: 0) {
                            // Context meter — thin capsule above the floating input
                            let ctxFraction = vm.contextUsageFraction
                            if ctxFraction > 0.1 {
                                GeometryReader { geo in
                                    ZStack(alignment: .leading) {
                                        Capsule().fill(Color.cluInk.opacity(0.08))
                                        Capsule()
                                            .fill(ctxFraction > 0.85 ? Color.cluInk.opacity(0.55) : Color.cluInk.opacity(0.30))
                                            .frame(width: geo.size.width * ctxFraction)
                                    }
                                }
                                .frame(height: 3)
                                .frame(maxWidth: maxContentWidth)
                                .padding(.horizontal, 16)
                                .padding(.bottom, 8)
                                .animation(.linear(duration: 0.3), value: ctxFraction)
                            }

                            RunningIndicator(dispatch: vm.dispatch)
                                .frame(maxWidth: maxContentWidth)
                                .padding(.horizontal, 16)
                                .padding(.bottom, vm.dispatch.running == nil ? 0 : 8)

                            HStack {
                                Spacer(minLength: 0)
                                inputBar.frame(maxWidth: maxContentWidth)
                                Spacer(minLength: 0)
                            }
                            .padding(.horizontal, 16)

                            // Gemini-style disclaimer under the input
                            Text("CLU can make mistakes, so double-check it")
                                .font(.subheadline)
                                .foregroundColor(Color.cluInk.opacity(0.55))
                                .frame(maxWidth: .infinity)
                                .padding(.top, 8)
                                .padding(.bottom, 10)
                        }
                    }
                }
                .transition(.opacity)
            } else {
                splashWithCenteredInput
                    .transition(.opacity)
            }
        }
        .animation(.easeInOut(duration: 0.22), value: vm.messages.isEmpty)
        .animation(.easeInOut(duration: 0.18), value: showInlineSearch)
        .onReceive(NotificationCenter.default.publisher(for: .cluToggleSearch)) { _ in
            guard !vm.messages.isEmpty else { return }
            showInlineSearch.toggle()
            if showInlineSearch { inlineSearchFocused = true }
            else { vm.inlineSearchQuery = "" }
        }
        // Drag & drop files OR folders onto CLU
        .onDrop(of: [UTType.fileURL], isTargeted: $isDragTargeted) { providers in
            guard let provider = providers.first else { return false }
            provider.loadItem(forTypeIdentifier: UTType.fileURL.identifier, options: nil) { item, _ in
                var url: URL?
                if let data = item as? Data {
                    url = URL(dataRepresentation: data, relativeTo: nil)
                } else if let u = item as? URL {
                    url = u
                }
                guard let url = url else { return }
                DispatchQueue.main.async {
                    var isDir: ObjCBool = false
                    FileManager.default.fileExists(atPath: url.path, isDirectory: &isDir)
                    if isDir.boolValue {
                        vm.indexFolder(url: url)
                    } else {
                        vm.attachFile(url: url)
                    }
                }
            }
            return true
        }
        // Drag target highlight border
        .overlay(
            RoundedRectangle(cornerRadius: 0)
                .strokeBorder(Color.cluInk.opacity(isDragTargeted ? 0.30 : 0), lineWidth: 2)
                .animation(.easeInOut(duration: 0.15), value: isDragTargeted)
        )
        // Sidebar expand button — only visible when sidebar is hidden
        // Sidebar toggle lives only in the top-right toolbar — no leading button
        // Top-right toolbar
        .overlay(alignment: .topTrailing) {
            if !vm.messages.isEmpty {
                // Active chat: grouped pill (pencil | export | ...)
                HStack(spacing: 0) {
                    // Rename
                    Button {
                        let current = vm.sessions.first { $0.id == vm.currentSessionId }
                        renameChatText = current?.title ?? ""
                        showRenameChat = true
                    } label: {
                        Image(systemName: "pencil")
                            .font(.callout)
                            .foregroundColor(.cluMuted)
                            .frame(width: 34, height: 30)
                    }
                    .buttonStyle(.plain)
                    .help("Rename chat")
                    .accessibilityLabel("Rename chat")

                    Rectangle().fill(Color.cluInk.opacity(0.08)).frame(width: 1, height: 18)

                    // Export
                    Menu {
                        Button("Export as Markdown…") { vm.exportCurrentChat() }
                        Button("Export as HTML…")    { vm.exportCurrentChatAsHTML() }
                    } label: {
                        Image(systemName: "square.and.arrow.up")
                            .font(.callout)
                            .foregroundColor(.cluMuted)
                            .frame(width: 34, height: 30)
                    }
                    .menuStyle(.borderlessButton)
                    .help("Export chat")
                    .accessibilityLabel("Export chat")

                    Rectangle().fill(Color.cluInk.opacity(0.08)).frame(width: 1, height: 18)

                    // More
                    Menu {
                        Button("New Chat") { vm.newChat() }
                        Button("Toggle Search") {
                            NotificationCenter.default.post(name: .cluToggleSearch, object: nil)
                        }
                        Divider()
                        Button("Settings…") { vm.showSettings = true }
                    } label: {
                        Image(systemName: "ellipsis")
                            .font(.callout)
                            .foregroundColor(.cluMuted)
                            .frame(width: 34, height: 30)
                    }
                    .menuStyle(.borderlessButton)
                    .help("More")
                    .accessibilityLabel("More")

                }
                .modifier(NativeGlassModifier(cornerRadius: 15))
                .padding(.trailing, 16)
                .padding(.top, 14)
                .transition(.opacity)
            }
        }
        .sheet(isPresented: $showRenameChat) {
            VStack(spacing: 16) {
                Text("Rename chat")
                    .font(.body.weight(.medium))
                    .foregroundColor(.cluInk)
                TextField("Chat name", text: $renameChatText)
                    .textFieldStyle(.plain)
                    .font(.body)
                    .foregroundColor(.cluInk)
                    .padding(9)
                    .background(
                        RoundedRectangle(cornerRadius: 7).fill(Color.clear)
                            .background(VisualEffectView(material: .popover, blendingMode: .behindWindow).clipShape(RoundedRectangle(cornerRadius: 7)))
                            .overlay(RoundedRectangle(cornerRadius: 7).fill(Color.cluInk.opacity(0.04)))
                            .overlay(RoundedRectangle(cornerRadius: 7).strokeBorder(Color.cluInk.opacity(0.14)))
                    )
                    .onSubmit {
                        if let s = vm.sessions.first(where: { $0.id == vm.currentSessionId }) {
                            vm.renameSession(s, to: renameChatText)
                        }
                        showRenameChat = false
                    }
                HStack {
                    Button("Cancel") { showRenameChat = false }.buttonStyle(CLUSecondaryButtonStyle())
                    Spacer()
                    Button("Rename") {
                        if let s = vm.sessions.first(where: { $0.id == vm.currentSessionId }) {
                            vm.renameSession(s, to: renameChatText)
                        }
                        showRenameChat = false
                    }.buttonStyle(CLUPrimaryButtonStyle())
                }
            }
            .padding(24)
            .frame(width: 300)
            .background(
                VisualEffectView(material: .popover, blendingMode: .behindWindow)
                    .overlay(Color.cluPaper.opacity(0.50))
            )
        }
        .onAppear { inputFocused = true }
    }

    // MARK: Splash

    private var splashWithCenteredInput: some View {
        ZStack {
            VStack(spacing: 0) {
                Spacer()

                VStack(spacing: 0) {
                    CLULogoView(size: 80)
                        .padding(.bottom, 28)

                    Text(greetingText)
                        .font(.system(size: 34, weight: .semibold))
                        .foregroundColor(.cluInk)
                        .multilineTextAlignment(.center)
                        .padding(.bottom, 10)

                    Text("What's on your mind?")
                        .font(.title2.weight(.regular))
                        .foregroundColor(Color.cluInk.opacity(0.55))
                        .multilineTextAlignment(.center)

                    SuggestionChips { prompt in
                        vm.inputText = prompt
                        inputFocused = true
                    }
                    .padding(.top, 26)
                }
                .offset(y: vm.inputText.isEmpty ? 0 : -40)
                .opacity(vm.inputText.isEmpty ? 1 : 0)
                .frame(height: vm.inputText.isEmpty ? nil : 0)
                .padding(.bottom, vm.inputText.isEmpty ? 32 : 0)
                .animation(
                    vm.inputText.isEmpty
                        ? .spring(response: 0.42, dampingFraction: 0.82)
                        : .easeOut(duration: 0.20),
                    value: vm.inputText.isEmpty
                )

                // Attachment badges row
                let hasAttachment = vm.attachedFileName != nil || vm.indexedFolderName != nil
                if hasAttachment {
                    HStack(spacing: 8) {
                        Spacer(minLength: 0)

                        if let fname = vm.attachedFileName {
                            HStack(spacing: 6) {
                                Image(systemName: vm.attachmentIsScreenshot ? "camera.viewfinder" : "doc.fill")
                                    .font(.subheadline).foregroundColor(.cluMuted)
                                Text(fname)
                                    .font(.subheadline).foregroundColor(.cluMuted).lineLimit(1)
                                Button { vm.clearAttachment() } label: {
                                    Image(systemName: "xmark").font(.caption).foregroundColor(.cluMuted)
                                }.buttonStyle(.plain)
                            }
                            .padding(.horizontal, 12).padding(.vertical, 6)
                            .glassEffect(.regular, in: Capsule(style: .continuous))
                        }

                        if let folderName = vm.indexedFolderName {
                            HStack(spacing: 6) {
                                Image(systemName: vm.indexedFolderReady ? "folder.fill" : "folder.badge.plus")
                                    .font(.subheadline).foregroundColor(.cluMuted)
                                Text(folderName)
                                    .font(.subheadline).foregroundColor(.cluMuted).lineLimit(1)
                                if !vm.indexedFolderReady {
                                    ProgressView().scaleEffect(0.6)
                                }
                                Button { vm.clearFolderIndex() } label: {
                                    Image(systemName: "xmark").font(.caption).foregroundColor(.cluMuted)
                                }.buttonStyle(.plain)
                                .accessibilityLabel("Remove folder")
                            }
                            .padding(.horizontal, 12).padding(.vertical, 6)
                            .glassEffect(.regular, in: Capsule(style: .continuous))
                            .help(vm.libraryStatus ?? folderName)
                        }

                        Spacer(minLength: 0)
                    }
                    .frame(maxWidth: maxContentWidth)
                    .padding(.horizontal, 16)
                    .padding(.bottom, 6)
                    .transition(.opacity)
                }

                HStack(spacing: 0) {
                    Spacer(minLength: 0)
                    inputBar.frame(maxWidth: maxContentWidth)
                    Spacer(minLength: 0)
                }
                .padding(.horizontal, 16)
                .padding(.bottom, vm.inputText.isEmpty ? 0 : 20)


                if vm.inputText.isEmpty { Spacer() }
            }
            .animation(.spring(response: 0.44, dampingFraction: 0.80), value: vm.inputText.isEmpty)
        }
    }

    // MARK: Chat scroll view

    private var chatView: some View {
        ScrollViewReader { proxy in
            ScrollView {
                HStack(spacing: 0) {
                    Spacer(minLength: 0)
                    LazyVStack(alignment: .leading, spacing: 0) {
                        ForEach(vm.messages) { msg in
                            MessageRow(message: msg, vm: vm, isLast: msg.id == vm.messages.last?.id)
                                .id(msg.id)
                                .padding(.bottom, msg.role == .user ? 20 : 36)
                        }
                        // Tall anchor so the last message clears the floating glass input
                        Color.clear.frame(height: 130).id("bottom")
                    }
                    .frame(maxWidth: maxContentWidth)
                    Spacer(minLength: 0)
                }
                .padding(.horizontal, 28)
                .padding(.top, 54)   // clears the chat toolbar pill
                .padding(.bottom, 8)
            }
            .onChange(of: vm.messages.count) {
                withAnimation(.easeOut(duration: 0.15)) { proxy.scrollTo("bottom") }
            }
            .onChange(of: vm.messages.last?.content) {
                proxy.scrollTo("bottom")
            }
        }
    }

    // MARK: Input bar

    private var inputBar: some View {
        VStack(spacing: 0) {
            // Attachment badges inside input bar when in chat mode
            if !vm.messages.isEmpty && (vm.attachedFileName != nil || vm.indexedFolderName != nil) {
                HStack(spacing: 8) {
                    if let fname = vm.attachedFileName {
                        Image(systemName: vm.attachmentIsScreenshot ? "camera.viewfinder" : "doc.fill")
                            .font(.caption).foregroundColor(.cluMuted)
                        Text(fname)
                            .font(.subheadline).foregroundColor(.cluMuted).lineLimit(1)
                        Button { vm.clearAttachment() } label: {
                            Image(systemName: "xmark").font(.caption).foregroundColor(.cluMuted)
                        }.buttonStyle(.plain)
                    }
                    if let folderName = vm.indexedFolderName {
                        Image(systemName: "folder.fill").font(.caption).foregroundColor(.cluMuted)
                        Text(folderName).font(.subheadline).foregroundColor(.cluMuted).lineLimit(1)
                        if !vm.indexedFolderReady { ProgressView().scaleEffect(0.55) }
                        Button { vm.clearFolderIndex() } label: {
                            Image(systemName: "xmark").font(.caption).foregroundColor(.cluMuted)
                        }.buttonStyle(.plain)
                    }
                    Spacer()
                }
                .padding(.horizontal, 16)
                .padding(.top, 10)
                .padding(.bottom, 4)
                .transition(.opacity)
            }

            HStack(alignment: .center, spacing: 0) {

                // ── + button (left) ───────────────────────────────────
                let hasAttach = vm.attachedFileName != nil || vm.isRecording
                Button { showAttachMenu.toggle() } label: {
                    ZStack {
                        Circle()
                            .fill(hasAttach ? Color.cluInk.opacity(0.15) : Color.cluInk.opacity(showAttachMenu ? 0.10 : 0))
                            .frame(width: 32, height: 32)
                        Image(systemName: showAttachMenu ? "xmark" : "plus")
                            .font(.body.weight(.semibold))
                            .foregroundColor(hasAttach ? .cluInk : Color.cluInk.opacity(0.55))
                            .rotationEffect(.degrees(showAttachMenu ? 45 : 0))
                            .animation(.spring(response: 0.22, dampingFraction: 0.7), value: showAttachMenu)
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .padding(.leading, 12)
                .help("Attach…")
                .accessibilityLabel("Attach…")
                .popover(isPresented: $showAttachMenu, arrowEdge: .bottom) {
                    attachMenu
                }

                // ── text field ────────────────────────────────────────
                TextField("Ask CLU", text: $vm.inputText, axis: .vertical)
                    .textFieldStyle(.plain)
                    .font(.title3)
                    .foregroundColor(.cluText)
                    .lineLimit(1...6)
                    .focused($inputFocused)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 13)
                    .onSubmit {
                        guard !vm.inputText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
                        vm.send()
                    }
                    // History only for single-line input — in a multi-line
                    // draft the arrows must keep moving the caret.
                    .onKeyPress(.upArrow) {
                        guard !vm.inputText.contains("\n") else { return .ignored }
                        vm.historyUp()
                        return .handled
                    }
                    .onKeyPress(.downArrow) {
                        guard !vm.inputText.contains("\n") else { return .ignored }
                        vm.historyDown()
                        return .handled
                    }

                // ── right controls ────────────────────────────────────
                HStack(alignment: .center, spacing: 2) {

                    // Auto-run toggle ⚡
                    Button { vm.autoRun.toggle() } label: {
                        Image(systemName: "bolt.fill")
                            .font(.body.weight(.semibold))
                            .foregroundColor(vm.autoRun ? .cluInk : (autoRunHovered ? Color.cluInk.opacity(0.75) : Color.cluInk.opacity(0.28)))
                            .frame(width: 32, height: 32)
                            .contentShape(Rectangle())
                            .background(
                                Circle().fill(vm.autoRun ? Color.cluInk.opacity(0.15) : Color.cluInk.opacity(autoRunHovered ? 0.07 : 0)).padding(2)
                            )
                    }
                    .buttonStyle(.plain)
                    .onHover { autoRunHovered = $0 }
                    .animation(.easeInOut(duration: 0.12), value: vm.autoRun)
                    .help(vm.autoRun
                          ? "Auto-run: ON — risky commands and web-sourced replies still ask first"
                          : "Auto-run: OFF")

                    // Word count (only when there's enough text to be useful)
                    let wordCount = vm.inputText.split(whereSeparator: \.isWhitespace).count
                    if wordCount > 4 {
                        Text("\(wordCount)w")
                            .font(.system(size: 10, design: .monospaced))
                            .foregroundColor(Color.cluInk.opacity(0.55))
                            .padding(.trailing, 4)
                    }

                    // Send / Stop
                    let canSend = !vm.inputText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                    Button { vm.isStreaming ? vm.stop() : vm.send() } label: {
                        Image(systemName: vm.isStreaming ? "stop.fill" : "arrow.up")
                            .font(.callout.weight(.bold))
                            .foregroundColor(canSend || vm.isStreaming ? .cluPaper : Color.cluInk.opacity(0.25))
                            .frame(width: 32, height: 32)
                            .background(
                                Circle().fill(canSend || vm.isStreaming
                                              ? Color.cluInk
                                              : Color.cluInk.opacity(0.12))
                            )
                    }
                    .buttonStyle(.plain)
                    .disabled(!canSend && !vm.isStreaming)
                    .animation(.easeInOut(duration: 0.15), value: canSend)
                }
                .padding(.leading, 4)
                .padding(.trailing, 10)
                .padding(.vertical, 8)
            }
        }
        // Native Liquid Glass pill — chat content refracts through it as it scrolls
        .background(
            RoundedRectangle(cornerRadius: 26, style: .continuous)
                .fill(Color.cluInk.opacity(0.06))
                .overlay(
                    RoundedRectangle(cornerRadius: 26, style: .continuous)
                        .strokeBorder(Color.cluInk.opacity(0.14), lineWidth: 1)
                )
        )
        .glassEffect(.regular, in: RoundedRectangle(cornerRadius: 26, style: .continuous))
    }

    // MARK: Attach menu (popover)

    private var attachMenu: some View {
        VStack(alignment: .leading, spacing: 2) {
            attachMenuItem(icon: "paperclip", label: "Attach file",
                           detail: vm.attachedFileName != nil && !vm.attachmentIsScreenshot ? vm.attachedFileName! : nil) {
                showAttachMenu = false
                openFilePicker()
            }
            attachMenuItem(icon: "doc.on.clipboard", label: "Paste clipboard") {
                showAttachMenu = false
                vm.pasteClipboard()
            }
            attachMenuItem(icon: vm.isCapturingScreenshot ? "camera.fill" : "camera",
                           label: vm.isCapturingScreenshot ? "Capturing…" : "Take screenshot",
                           detail: vm.attachmentIsScreenshot ? "attached" : nil,
                           disabled: vm.isCapturingScreenshot) {
                showAttachMenu = false
                vm.attachScreenshot()
            }
            attachMenuItem(icon: vm.isRecording ? "waveform" : "mic",
                           label: vm.isRecording ? "Stop recording" : "Voice input",
                           active: vm.isRecording) {
                showAttachMenu = false
                vm.toggleRecording()
            }
        }
        .padding(8)
        .frame(width: 200)
        .background(
            VisualEffectView(material: .menu, blendingMode: .behindWindow)
                .overlay(Color.cluPaper.opacity(0.30))
        )
    }

    @ViewBuilder
    private func attachMenuItem(
        icon: String,
        label: String,
        detail: String? = nil,
        active: Bool = false,
        disabled: Bool = false,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            HStack(spacing: 10) {
                Image(systemName: icon)
                    .font(.body)
                    .foregroundColor(active ? .cluInk : Color.cluInk.opacity(0.65))
                    .frame(width: 20)
                VStack(alignment: .leading, spacing: 1) {
                    Text(label)
                        .font(.body)
                        .foregroundColor(active ? .cluInk : Color.cluInk.opacity(0.85))
                    if let detail = detail {
                        Text(detail)
                            .font(.caption)
                            .foregroundColor(Color.cluInk.opacity(0.55))
                            .lineLimit(1).truncationMode(.middle)
                    }
                }
                Spacer()
                if active {
                    Circle().fill(Color.cluInk).frame(width: 6, height: 6)
                }
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 7)
            .background(
                RoundedRectangle(cornerRadius: 7)
                    .fill(active ? Color.cluInk.opacity(0.10) : Color.clear)
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(disabled)
        .opacity(disabled ? 0.4 : 1)
    }

    // MARK: File picker

    private func openFilePicker() {
        let panel = NSOpenPanel()
        panel.allowsMultipleSelection = false
        panel.canChooseDirectories = true
        panel.canChooseFiles = true
        panel.title = "Attach a file or index a folder"
        panel.prompt = "Attach"
        if panel.runModal() == .OK, let url = panel.url {
            var isDir: ObjCBool = false
            FileManager.default.fileExists(atPath: url.path, isDirectory: &isDir)
            if isDir.boolValue {
                vm.indexFolder(url: url)
            } else {
                vm.attachFile(url: url)
            }
        }
    }

}
