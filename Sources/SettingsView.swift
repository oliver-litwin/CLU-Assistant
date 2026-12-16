import SwiftUI
import AppKit
import UniformTypeIdentifiers

// The Settings window (CLU > Settings…).

// MARK: - Settings View

struct CLUSettingsView: View {
    @ObservedObject var vm: ChatViewModel
    @Environment(\.dismiss) private var dismiss
    @AppStorage(GoogleOAuthConfig.clientIDKey) private var googleClientID = ""
    @AppStorage(GoogleOAuthConfig.clientSecretKey) private var googleClientSecret = ""

    @State private var cluMemMB:    Double = 0
    @State private var cluCPU:      Double = 0
    @State private var memExists:   Bool   = false
    @State private var memEntries:  Int    = 0
    @State private var ollamaOK:    Bool?  = nil
    @State private var testingConn: Bool   = false
    @State private var searchKeyInput: String = ""
    @State private var searchConfigured: Bool = SearchService.shared.isConfigured
    @State private var showClearConfirm: Bool = false
    @State private var showMemoryManager: Bool = false
    @State private var showWritingStyle: Bool = false
    @AppStorage(HotKeyAction.key) private var hotkeyAction = HotKeyAction.quickAsk
    @AppStorage(AtRestCrypto.enabledKey) private var encryptChats = false
    @State private var saveProblem: String? = nil

    private let totalRAMGB = Double(ProcessInfo.processInfo.physicalMemory) / 1_073_741_824
    private let appVersion = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "2.0"

    var body: some View {
        VStack(spacing: 0) {

            // ── Header ────────────────────────────────────────────────
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Settings")
                        .font(.title2.weight(.semibold)).foregroundColor(.cluInk)
                    Text("CLU v\(appVersion)")
                        .font(.subheadline).foregroundColor(Color.cluInk.opacity(0.55))
                }
                Spacer()
            }
            .padding(.horizontal, 28).padding(.top, 24).padding(.bottom, 16)

            Divider().background(Color.cluInk.opacity(0.07))

            ScrollView {
                VStack(alignment: .leading, spacing: 0) {

                    // ── Process stats ─────────────────────────────────
                    settingSection("CLU PROCESS") {
                        HStack(spacing: 10) {
                            statTile("MEMORY",     String(format: "%.0f MB",  cluMemMB),    "resident")
                            statTile("CPU",        String(format: "%.1f%%",   cluCPU),      "live")
                            statTile("SYSTEM RAM", String(format: "%.0f GB",  totalRAMGB),  "installed")
                            statTile("CHATS",      "\(vm.sessions.count)",                  "saved")
                        }
                    }

                    // ── You ───────────────────────────────────────────
                    settingSection("YOU") {
                        CLUFormField(label: "Your name", placeholder: "What should CLU call you?", value: $vm.userName)
                    }

                    // ── Writing style ─────────────────────────────────
                    settingSection("WRITING STYLE") {
                        HStack(spacing: 12) {
                            Image(systemName: "pencil.line")
                                .font(.system(size: 14))
                                .foregroundColor(Color.cluInk.opacity(vm.styleGuide != nil && vm.writingStyleOn ? 0.80 : 0.40))
                                .accessibilityHidden(true)
                            VStack(alignment: .leading, spacing: 3) {
                                Text(vm.styleGuide == nil ? "Write like me"
                                     : (vm.writingStyleOn ? "On: drafts sound like you" : "Off"))
                                    .font(.callout.weight(.medium)).foregroundColor(.cluInk)
                                Text("Learns from a few things you\u{2019}ve written, then drafts emails and messages in your voice.")
                                    .font(.subheadline).foregroundColor(Color.cluInk.opacity(0.55))
                                    .fixedSize(horizontal: false, vertical: true)
                            }
                            Spacer(minLength: 8)
                            if vm.styleGuide != nil {
                                Toggle("Use my writing style", isOn: $vm.writingStyleOn)
                                    .toggleStyle(.switch).labelsHidden().controlSize(.small)
                            }
                            Button(vm.styleGuide == nil ? "Set Up\u{2026}" : "Edit\u{2026}") { showWritingStyle = true }
                                .buttonStyle(CLUSecondaryButtonStyle())
                        }
                        .padding(12)
                        .background(RoundedRectangle(cornerRadius: 9).fill(Color.cluInk.opacity(0.04))
                            .overlay(RoundedRectangle(cornerRadius: 9).strokeBorder(Color.cluInk.opacity(0.09))))
                        .sheet(isPresented: $showWritingStyle) { WritingStyleView(vm: vm) }
                    }

                    // ── Appearance ────────────────────────────────────
                    settingSection("APPEARANCE") {
                        Picker("Appearance", selection: $vm.appearance) {
                            Text("System").tag("system")
                            Text("Light").tag("light")
                            Text("Dark").tag("dark")
                        }
                        .pickerStyle(.segmented)
                        .labelsHidden()
                        .frame(maxWidth: 280, alignment: .leading)
                    }

                    // ── Quick Ask ─────────────────────────────────────
                    settingSection("QUICK ASK") {
                        VStack(alignment: .leading, spacing: 8) {
                            HStack {
                                Text("\u{2325}Space opens")
                                    .font(.callout).foregroundColor(.cluInk)
                                Spacer()
                                Picker("\u{2325}Space opens", selection: $hotkeyAction) {
                                    Text("Quick Ask").tag(HotKeyAction.quickAsk)
                                    Text("Main Window").tag(HotKeyAction.mainWindow)
                                }
                                .pickerStyle(.segmented).labelsHidden()
                                .frame(width: 220)
                            }
                            Text("Quick Ask floats over any app. Select text anywhere and choose Services \u{203A} Ask CLU to ask about it. Answers are saved to your chats.")
                                .font(.subheadline).foregroundColor(Color.cluInk.opacity(0.55))
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }

                    // ── Model ─────────────────────────────────────────
                    settingSection("MODEL") {
                        VStack(spacing: 10) {
                            CLUFormField(label: "Ollama URL", placeholder: "http://127.0.0.1:11434", value: $vm.ollamaURL)
                            if !vm.ollamaIsLocal {
                                Label("This server isn't on this Mac, so your chats will be sent to it over the network.",
                                      systemImage: "exclamationmark.triangle.fill")
                                    .font(.callout)
                                    .foregroundColor(.cluInk)
                                    .fixedSize(horizontal: false, vertical: true)
                                    .frame(maxWidth: .infinity, alignment: .leading)
                            }

                            // Model name — dropdown when models are available, text field as fallback
                            VStack(alignment: .leading, spacing: 6) {
                                Text("MODEL NAME")
                                    .font(.subheadline.weight(.medium))
                                    .foregroundColor(.cluMuted)
                                    .textCase(.uppercase).kerning(0.8)
                                if vm.availableModels.isEmpty {
                                    TextField("clu", text: $vm.modelName)
                                        .textFieldStyle(.plain)
                                        .font(.system(size: 13, design: .monospaced))
                                        .foregroundColor(.cluText)
                                        .padding(10)
                                        .background(
                                            RoundedRectangle(cornerRadius: 8).fill(Color.clear)
                                                .background(VisualEffectView(material: .popover, blendingMode: .behindWindow).clipShape(RoundedRectangle(cornerRadius: 8)))
                                                .overlay(RoundedRectangle(cornerRadius: 8).fill(Color.cluInk.opacity(0.04)))
                                                .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(Color.cluInk.opacity(0.14)))
                                        )
                                } else {
                                    // Native pop-up: full width, keyboard accessible, follows the appearance.
                                    Picker("Model", selection: $vm.modelName) {
                                        ForEach(vm.availableModels, id: \.self) { model in
                                            Text(model).tag(model)
                                        }
                                        if !vm.availableModels.contains(vm.modelName) {
                                            Text(vm.modelName).tag(vm.modelName)
                                        }
                                    }
                                    .labelsHidden()
                                    .pickerStyle(.menu)
                                    .frame(maxWidth: .infinity, alignment: .leading)
                                }
                                if vm.ollamaReachable == true && !vm.isModelInstalled(vm.modelName) {
                                    let rec = OllamaService.recommendedModel
                                    HStack(spacing: 8) {
                                        Text("\u{201C}\(vm.modelName)\u{201D} isn't installed.")
                                            .font(.subheadline).foregroundColor(.cluInk)
                                        Spacer()
                                        if let pulling = vm.pullingModel {
                                            ProgressView(value: vm.pullFraction ?? 0).frame(width: 90)
                                            Text(pulling).font(.subheadline).foregroundColor(.cluMuted)
                                        } else {
                                            Button("Download \(rec.name)") {
                                                Task { await vm.pullModel(rec.name, select: true) }
                                            }
                                            .buttonStyle(CLUSecondaryButtonStyle())
                                        }
                                    }
                                }
                            }

                            HStack(spacing: 10) {
                                Button(testingConn ? "Testing…" : "Test Connection") {
                                    guard !testingConn else { return }
                                    testingConn = true; ollamaOK = nil
                                    Task {
                                        let base = vm.ollamaURL.isEmpty ? "http://127.0.0.1:11434" : vm.ollamaURL
                                        if let url = URL(string: base) {
                                            do {
                                                let (_, r) = try await URLSession.shared.data(from: url)
                                                await MainActor.run { ollamaOK = (r as? HTTPURLResponse)?.statusCode == 200 }
                                            } catch { await MainActor.run { ollamaOK = false } }
                                        }
                                        await MainActor.run {
                                            testingConn = false
                                            Task { await vm.fetchAvailableModels() }
                                        }
                                    }
                                }
                                .buttonStyle(CLUSecondaryButtonStyle())

                                if let ok = ollamaOK {
                                    Image(systemName: ok ? "checkmark.circle.fill" : "xmark.circle")
                                        .foregroundColor(Color.cluInk.opacity(ok ? 0.85 : 0.6))
                                        .font(.callout)
                                    Text(ok ? "Connected · \(vm.availableModels.count) model\(vm.availableModels.count == 1 ? "" : "s")" : "Unreachable")
                                        .font(.callout)
                                        .foregroundColor(Color.cluInk.opacity(ok ? 0.75 : 0.6))
                                }
                                Spacer()
                            }
                        }
                    }

                    // ── Attention Board (optional Google sign-in) ─────
                    settingSection("ATTENTION BOARD") {
                        VStack(alignment: .leading, spacing: 10) {
                            CLUFormField(label: "Google client ID", placeholder: "Optional", value: $googleClientID)
                            CLUFormField(label: "Google client secret", placeholder: "Optional", value: $googleClientSecret)
                            Text(GoogleOAuthConfig.isConfigured && googleClientID.isEmpty
                                 ? "Using the credentials built into this copy of CLU"
                                 : "Only needed for the Attention Board. Create a free \"Desktop app\" OAuth client in Google Cloud Console.")
                                .font(.subheadline).foregroundColor(.cluMuted)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }

                    // ── Persistent memory ─────────────────────────────
                    settingSection("PERSISTENT MEMORY") {
                        VStack(alignment: .leading, spacing: 10) {
                            HStack(spacing: 12) {
                                Image(systemName: memExists ? "brain.fill" : "brain")
                                    .font(.system(size: 14))
                                    .foregroundColor(Color.cluInk.opacity(memExists ? 0.80 : 0.40))
                                VStack(alignment: .leading, spacing: 3) {
                                    Text("~/CLU-memory.md")
                                        .font(.system(size: 12, design: .monospaced))
                                        .foregroundColor(Color.cluInk.opacity(0.6))
                                    Text(memExists
                                         ? "\(memEntries) entr\(memEntries == 1 ? "y" : "ies") · top matches injected per turn"
                                         : "No memories yet. Choose Manage to add some.")
                                        .font(.subheadline)
                                        .foregroundColor(Color.cluInk.opacity(memExists ? 0.55 : 0.40))
                                }
                                Spacer()
                                Button("Manage\u{2026}") { showMemoryManager = true }
                                    .buttonStyle(CLUSecondaryButtonStyle())
                                    .help("Browse, search, add, edit and delete memories")
                                Button("Open") {
                                    if !MemoryStore.exists {
                                        MemoryStore.ensureExists()
                                        refreshStats()
                                    }
                                    NSWorkspace.shared.open(URL(fileURLWithPath: MemoryStore.path))
                                }
                                .font(.callout.weight(.medium)).foregroundColor(.cluMuted).buttonStyle(.plain)
                                .help("Open the memory file in your text editor")
                            }
                            .sheet(isPresented: $showMemoryManager, onDismiss: refreshStats) { MemoryManagerView() }
                            .padding(12)
                            .background(RoundedRectangle(cornerRadius: 9).fill(Color.cluInk.opacity(0.04))
                                .overlay(RoundedRectangle(cornerRadius: 9).strokeBorder(Color.cluInk.opacity(0.09))))

                            // Smart recall: meaning-based retrieval with a local embedding model
                            HStack(spacing: 10) {
                                Image(systemName: "sparkles")
                                    .font(.callout).foregroundColor(.cluInk)
                                    .accessibilityHidden(true)
                                if vm.isModelInstalled(SemanticMemory.model) {
                                    Text("Smart recall is on. Memories are matched by meaning, on this Mac.")
                                        .font(.subheadline).foregroundColor(.cluInk)
                                        .fixedSize(horizontal: false, vertical: true)
                                    Spacer(minLength: 0)
                                } else if vm.pullingModel == SemanticMemory.model {
                                    ProgressView(value: vm.pullFraction ?? 0).frame(maxWidth: 160)
                                    Text("Downloading\u{2026}").font(.subheadline).foregroundColor(.cluMuted)
                                    Spacer(minLength: 0)
                                } else {
                                    Text("Smart recall finds memories by meaning, not just matching words.")
                                        .font(.subheadline).foregroundColor(.cluMuted)
                                        .fixedSize(horizontal: false, vertical: true)
                                    Spacer(minLength: 8)
                                    Button("Turn On") {
                                        Task { await vm.pullModel(SemanticMemory.model, select: false) }
                                    }
                                    .buttonStyle(CLUSecondaryButtonStyle())
                                    .disabled(vm.ollamaReachable != true || vm.pullingModel != nil)
                                    .help("Downloads \(SemanticMemory.model) (\(SemanticMemory.downloadSize)) through Ollama")
                                }
                            }

                            Text("Entries are separated by --- on its own line. Up to 10 relevant entries are added to each message: by meaning with smart recall, otherwise by matching words.")
                                .font(.subheadline).foregroundColor(Color.cluInk.opacity(0.55))
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }

                    // ── Web search ────────────────────────────────────
                    settingSection("WEB SEARCH") {
                        VStack(alignment: .leading, spacing: 10) {
                            HStack(spacing: 10) {
                                Image(systemName: "globe")
                                    .font(.body)
                                    .foregroundColor(Color.cluInk.opacity(searchConfigured ? 0.80 : 0.40))
                                Text(searchConfigured
                                     ? "Serper key stored in Keychain — live search on"
                                     : "No Serper key — live web search is off")
                                    .font(.callout)
                                    .foregroundColor(Color.cluInk.opacity(searchConfigured ? 0.60 : 0.40))
                                Spacer()
                                if searchConfigured {
                                    Button("Remove") {
                                        SearchService.shared.setAPIKey("")
                                        searchConfigured = SearchService.shared.isConfigured
                                    }
                                    .font(.callout.weight(.medium)).foregroundColor(.cluMuted).buttonStyle(.plain)
                                }
                            }
                            HStack(spacing: 8) {
                                SecureField(searchConfigured ? "Replace key…" : "Paste Serper API key…", text: $searchKeyInput)
                                    .textFieldStyle(.plain)
                                    .font(.system(size: 13, design: .monospaced))
                                    .foregroundColor(.cluText)
                                    .padding(10)
                                    .background(RoundedRectangle(cornerRadius: 8).fill(Color.cluInk.opacity(0.04))
                                        .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(Color.cluInk.opacity(0.14))))
                                    .onSubmit { saveSearchKey() }
                                Button("Save") { saveSearchKey() }
                                    .font(.callout.weight(.medium)).foregroundColor(.cluMuted).buttonStyle(.plain)
                                    .disabled(searchKeyInput.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                            }
                            Text("Used only for time-sensitive questions. Stored in the macOS Keychain, never in source code.")
                                .font(.subheadline).foregroundColor(Color.cluInk.opacity(0.55))
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }

                    // ── Code execution ────────────────────────────────
                    settingSection("FILES AND CODE") {
                        VStack(alignment: .leading, spacing: 12) {
                            HStack(alignment: .top, spacing: 12) {
                                VStack(alignment: .leading, spacing: 3) {
                                    Text("Let CLU look at your files")
                                        .font(.callout.weight(.medium)).foregroundColor(.cluInk)
                                    Text("Read-only. It can list folders, read documents and search with Spotlight inside your home folder. Keys, passwords, mail and messages are off limits, and it never looks when a message involves web pages or documents.")
                                        .font(.subheadline).foregroundColor(Color.cluInk.opacity(0.55))
                                        .fixedSize(horizontal: false, vertical: true)
                                }
                                Spacer(minLength: 8)
                                Toggle("Let CLU look at your files", isOn: $vm.toolsEnabled)
                                    .toggleStyle(.switch).labelsHidden().controlSize(.small)
                            }
                            VStack(alignment: .leading, spacing: 6) {
                                Text("▶ Run executes immediately. High-risk commands (rm -rf, sudo, curl, etc.) ask for approval first.")
                                Text("⚡ Auto-run follows the same rule, and always asks when the reply drew on web pages, selected text, documents or files.")
                                Text("Commands run in a sandbox limited to what you allow. Every step is recorded in ~/Library/Logs/CLU/actions.log.")
                            }
                            .font(.subheadline).foregroundColor(Color.cluInk.opacity(0.55))
                            .fixedSize(horizontal: false, vertical: true)
                        }
                    }

                    // ── Personas ──────────────────────────────────────
                    settingSection("PERSONAS") {
                        VStack(alignment: .leading, spacing: 10) {
                            Text("Each persona replaces CLU\u{2019}s personality prompt. The rules for running code always apply.")
                                .font(.subheadline).foregroundColor(Color.cluInk.opacity(0.55))
                            ForEach(vm.personas.indices, id: \.self) { i in
                                VStack(alignment: .leading, spacing: 6) {
                                    HStack(spacing: 8) {
                                        TextField("Name", text: $vm.personas[i].name)
                                            .textFieldStyle(.plain)
                                            .font(.body.weight(.medium)).foregroundColor(.cluText).padding(9)
                                            .background(RoundedRectangle(cornerRadius: 7).fill(Color.cluInk.opacity(0.04))
                                                .overlay(RoundedRectangle(cornerRadius: 7).strokeBorder(Color.cluInk.opacity(0.12))))
                                        Button {
                                            let id = vm.personas[i].id
                                            vm.personas.remove(at: i)
                                            if vm.activePersonaId == id { vm.activePersonaId = nil }
                                        } label: {
                                            Image(systemName: "minus.circle").font(.system(size: 14)).foregroundColor(Color.cluInk.opacity(0.55))
                                        }.buttonStyle(.plain)
                                    }
                                    TextField("System prompt override…", text: $vm.personas[i].systemPromptOverride, axis: .vertical)
                                        .textFieldStyle(.plain)
                                        .font(.system(size: 12, design: .monospaced)).foregroundColor(Color.cluInk.opacity(0.65))
                                        .lineLimit(3...6).padding(9)
                                        .background(RoundedRectangle(cornerRadius: 7).fill(Color.cluPaper.opacity(0.20))
                                            .overlay(RoundedRectangle(cornerRadius: 7).strokeBorder(Color.cluInk.opacity(0.09))))
                                }
                            }
                            Button { vm.personas.append(CLUPersona(name: "New Persona", systemPromptOverride: "")) } label: {
                                Label("Add persona", systemImage: "plus.circle").font(.callout).foregroundColor(.cluMuted)
                            }.buttonStyle(.plain)
                        }
                    }

                    // ── Permissions ───────────────────────────────────
                    settingSection("PERMISSIONS") {
                        PermissionsSettingsView(grants: vm.dispatch.grants)
                    }

                    // ── Privacy ───────────────────────────────────────
                    settingSection("PRIVACY") {
                        VStack(alignment: .leading, spacing: 10) {
                            HStack(alignment: .top, spacing: 12) {
                                VStack(alignment: .leading, spacing: 3) {
                                    Text("Encrypt chat history")
                                        .font(.callout.weight(.medium)).foregroundColor(.cluInk)
                                    Text("Saved chats are encrypted with AES-256. The key stays in your Keychain on this Mac. If you delete that key, encrypted chats can\u{2019}t be opened.")
                                        .font(.subheadline).foregroundColor(Color.cluInk.opacity(0.55))
                                        .fixedSize(horizontal: false, vertical: true)
                                }
                                Spacer(minLength: 8)
                                Toggle("Encrypt chat history", isOn: $encryptChats)
                                    .toggleStyle(.switch).labelsHidden().controlSize(.small)
                                    .onChange(of: encryptChats) { _, _ in
                                        vm.rewriteHistory()
                                        saveProblem = SessionStore.saveProblem
                                    }
                            }
                            if let saveProblem {
                                Label(saveProblem, systemImage: "exclamationmark.triangle")
                                    .font(.subheadline).foregroundColor(.cluInk)
                                    .fixedSize(horizontal: false, vertical: true)
                            }
                            Text("Chats, memory and settings are stored only on this Mac and readable only by your user account. Nothing is sent anywhere except web searches and pages you ask for.")
                                .font(.subheadline).foregroundColor(Color.cluInk.opacity(0.55))
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }

                    // ── Danger zone ───────────────────────────────────
                    settingSection("DANGER ZONE") {
                        HStack {
                            VStack(alignment: .leading, spacing: 2) {
                                Text("Clear Chat History")
                                    .font(.body.weight(.medium))
                                    .foregroundColor(.cluInk)
                                Text("Permanently deletes all saved sessions")
                                    .font(.subheadline).foregroundColor(.cluMuted)
                            }
                            Spacer()
                            Button("Clear All") { showClearConfirm = true }
                                .font(.callout.weight(.semibold))
                                .foregroundColor(.cluInk)
                                .padding(.horizontal, 14).padding(.vertical, 7)
                                .background(RoundedRectangle(cornerRadius: 8)
                                    .strokeBorder(Color.cluInk.opacity(0.45)))
                                .buttonStyle(.plain)
                        }
                        .confirmationDialog("Delete all saved chats?", isPresented: $showClearConfirm) {
                            Button("Delete All Chats", role: .destructive) {
                                vm.clearAllHistory()
                            }
                            Button("Cancel", role: .cancel) {}
                        } message: {
                            Text("Every saved conversation will be removed. This can't be undone.")
                        }
                    }

                }
                .padding(.horizontal, 28).padding(.vertical, 22)
            }
        }
        .frame(width: 480, height: 660)
        .background(Color(nsColor: .windowBackgroundColor))
        .onDisappear { vm.savePersonas() }
        .onAppear {
            refreshStats()
            Task { await vm.fetchAvailableModels() }
        }
        .onReceive(Timer.publish(every: 2, on: .main, in: .common).autoconnect()) { _ in refreshStats() }
    }

    // ── Section wrapper ───────────────────────────────────────────
    @ViewBuilder
    private func settingSection<C: View>(_ title: String, @ViewBuilder content: () -> C) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(title)
                .font(.caption.weight(.semibold))
                .foregroundColor(Color.cluInk.opacity(0.55))
                .kerning(1.2)
            content()
        }
        .padding(.bottom, 26)
    }

    // ── Stat tile ─────────────────────────────────────────────────
    @ViewBuilder
    private func statTile(_ label: String, _ value: String, _ sub: String) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(label)
                .font(.caption.weight(.bold))
                .foregroundColor(Color.cluInk.opacity(0.55)).kerning(0.8)
            Text(value)
                .font(.system(size: 15, weight: .semibold, design: .monospaced)).foregroundColor(.cluInk)
            Text(sub)
                .font(.caption).foregroundColor(Color.cluInk.opacity(0.55))
        }
        .frame(maxWidth: .infinity, alignment: .leading).padding(11)
        .background(RoundedRectangle(cornerRadius: 9).fill(Color.cluInk.opacity(0.04))
            .overlay(RoundedRectangle(cornerRadius: 9).strokeBorder(Color.cluInk.opacity(0.08))))
    }

    // ── Stats refresh ─────────────────────────────────────────────
    private func refreshStats() {
        // Resident memory via Mach
        var info = mach_task_basic_info()
        var count = mach_msg_type_number_t(MemoryLayout<mach_task_basic_info>.size / MemoryLayout<integer_t>.size)
        let kr = withUnsafeMutablePointer(to: &info) { p in
            p.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                task_info(mach_task_self_, task_flavor_t(MACH_TASK_BASIC_INFO), $0, &count)
            }
        }
        if kr == KERN_SUCCESS {
            cluMemMB = Double(info.resident_size) / 1_048_576
        }

        // CPU via ps — runs off the main thread (the old version blocked the
        // UI with waitUntilExit every 2 seconds while Settings was open).
        let pid = ProcessInfo.processInfo.processIdentifier
        Task {
            let outcome = await ProcessRunner.run(executable: "/bin/ps",
                                                  arguments: ["-p", "\(pid)", "-o", "%cpu="],
                                                  timeout: 5)
            cluCPU = Double(outcome.stdout.trimmingCharacters(in: .whitespacesAndNewlines)) ?? 0
        }

        // Memory file entry count (same parser the chat uses)
        memExists  = MemoryStore.exists
        memEntries = MemoryStore.entryCount()
        saveProblem = SessionStore.saveProblem
    }

    private func saveSearchKey() {
        let key = searchKeyInput.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !key.isEmpty else { return }
        SearchService.shared.setAPIKey(key)
        searchKeyInput = ""
        searchConfigured = SearchService.shared.isConfigured
    }
}
