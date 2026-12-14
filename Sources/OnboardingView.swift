import SwiftUI
import AppKit
import UniformTypeIdentifiers

// First-run welcome and the starter suggestion chips.

// MARK: - First-run welcome

/// Shown once on first launch. Explains what C.L.U. is, asks what to call the
/// person, and checks a local model is available. Skippable (HIG: Onboarding).
struct OnboardingView: View {
    @ObservedObject var vm: ChatViewModel
    @State private var name = ""
    @State private var checking = true
    @FocusState private var nameFocused: Bool

    var body: some View {
        VStack(spacing: 0) {
            CLULogoView(size: 64)
                .padding(.bottom, 18)
                .accessibilityHidden(true)
            Text("Welcome to C.L.U.")
                .font(.system(size: 26, weight: .semibold))
                .foregroundColor(.cluInk)
            Text("A private AI assistant that runs on your Mac.")
                .font(.body)
                .foregroundColor(.cluMuted)
                .padding(.top, 6)

            VStack(alignment: .leading, spacing: 16) {
                feature("lock.shield", "Private by design",
                        "Uses a local model through Ollama. Your chats and memory are stored only on this Mac.")
                feature("brain", "Remembers what matters",
                        "Save anything to memory and C.L.U. brings it up in later chats.")
                feature("checkmark.shield", "You stay in control",
                        "It can run code on your Mac, and always asks before anything risky.")
            }
            .padding(.top, 28)

            VStack(alignment: .leading, spacing: 6) {
                Text("What should C.L.U. call you?")
                    .font(.callout.weight(.medium))
                    .foregroundColor(.cluInk)
                TextField("Your name (optional)", text: $name)
                    .textFieldStyle(.roundedBorder)
                    .focused($nameFocused)
                    .onSubmit(finish)
            }
            .padding(.top, 28)

            modelStatus
                .padding(.top, 16)

            HStack {
                Button("Skip") { vm.hasOnboarded = true }
                    .buttonStyle(CLUSecondaryButtonStyle())
                    .keyboardShortcut(.cancelAction)
                Spacer()
                Button("Get Started", action: finish)
                    .buttonStyle(CLUPrimaryButtonStyle())
                    .keyboardShortcut(.defaultAction)
            }
            .padding(.top, 28)
        }
        .padding(36)
        .frame(width: 460)
        .task {
            name = vm.userName
            nameFocused = true
            await recheck()
        }
    }

    /// Ollama may still be starting when the window appears, so retry briefly.
    private func recheck() async {
        checking = true
        for _ in 0..<6 {
            await vm.fetchAvailableModels()
            if vm.ollamaReachable == true { break }
            try? await Task.sleep(nanoseconds: 2_000_000_000)
        }
        checking = false
    }

    private func finish() {
        vm.userName = name.trimmingCharacters(in: .whitespacesAndNewlines)
        vm.hasOnboarded = true
    }

    private var modelFound: Bool { vm.isModelInstalled(vm.modelName) }

    @ViewBuilder
    private var modelStatus: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                if let pulling = vm.pullingModel {
                    ProgressView().controlSize(.small)
                    Text("Downloading \(pulling)\u{2026}")
                } else if vm.ollamaReachable == true {
                    if modelFound {
                        Image(systemName: "checkmark.circle.fill")
                        Text("Ready. Using \(vm.modelName).")
                    } else if vm.availableModels.isEmpty {
                        Image(systemName: "arrow.down.circle")
                        Text("Ollama is running but has no models yet.")
                    } else {
                        Image(systemName: "checkmark.circle.fill")
                        Text("Ollama is running. Choose a model:")
                        Picker("Model", selection: $vm.modelName) {
                            ForEach(vm.availableModels, id: \.self) { Text($0).tag($0) }
                            if !vm.availableModels.contains(vm.modelName) {
                                Text(vm.modelName).tag(vm.modelName)
                            }
                        }
                        .labelsHidden()
                        .frame(maxWidth: 170)
                    }
                } else if checking {
                    ProgressView().controlSize(.small)
                    Text("Looking for Ollama\u{2026}")
                } else {
                    Image(systemName: "exclamationmark.triangle.fill")
                    Text("C.L.U. needs Ollama, the free app that runs AI models on your Mac.")
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 0)
            }

            if vm.pullingModel != nil {
                if let fraction = vm.pullFraction {
                    ProgressView(value: fraction)
                } else {
                    ProgressView().progressViewStyle(.linear)
                }
                Text(vm.pullStatus).font(.caption).foregroundColor(.cluMuted)
            } else if vm.ollamaReachable == true && !modelFound {
                let rec = OllamaService.recommendedModel
                Button("Download \(rec.name) (\(rec.size))") {
                    Task { await vm.pullModel(rec.name, select: true) }
                }
                .buttonStyle(CLUSecondaryButtonStyle())
            } else if vm.ollamaReachable == false && !checking {
                HStack(spacing: 10) {
                    Button("Get Ollama") {
                        if let url = URL(string: "https://ollama.com/download") { NSWorkspace.shared.open(url) }
                    }
                    .buttonStyle(CLUSecondaryButtonStyle())
                    Button("Check Again") { Task { await recheck() } }
                        .buttonStyle(CLUSecondaryButtonStyle())
                }
            }

            if let error = vm.pullError {
                Text(error).font(.caption).foregroundColor(.orange)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .font(.callout)
        .foregroundColor(.cluMuted)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func feature(_ icon: String, _ title: String, _ detail: String) -> some View {
        HStack(alignment: .top, spacing: 14) {
            Image(systemName: icon)
                .font(.title3)
                .foregroundColor(.cluInk)
                .frame(width: 26)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.body.weight(.semibold)).foregroundColor(.cluInk)
                Text(detail).font(.callout).foregroundColor(.cluMuted)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
    }
}

// MARK: - Suggestion chips (empty state)

/// Starter prompts under the greeting. Picking one fills the input so the
/// person can edit it before sending; nothing is sent automatically.
struct SuggestionChips: View {
    let onPick: (String) -> Void

    private let rows: [[(icon: String, text: String)]] = [
        [("doc.text.magnifyingglass", "Summarise a document"),
         ("chevron.left.forwardslash.chevron.right", "Help me write code")],
        [("envelope", "Draft an email"),
         ("lightbulb", "Explain something simply")],
    ]

    var body: some View {
        VStack(spacing: 8) {
            ForEach(0..<rows.count, id: \.self) { r in
                HStack(spacing: 8) {
                    ForEach(0..<rows[r].count, id: \.self) { c in
                        let item = rows[r][c]
                        Button { onPick(item.text) } label: {
                            Label(item.text, systemImage: item.icon)
                                .font(.callout)
                                .foregroundColor(.cluInk.opacity(0.75))
                                .padding(.horizontal, 14).padding(.vertical, 8)
                                .glassEffect(.regular, in: Capsule(style: .continuous))
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
        }
    }
}
