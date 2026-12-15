import SwiftUI

// =============================================================================
//  WritingStyleView.swift
//  ---------------------------------------------------------------------------
//  Settings > Writing Style. Paste samples, let the local model describe how
//  the user writes, review the notes, save. Samples are never stored.
// =============================================================================

struct WritingStyleView: View {
    @ObservedObject var vm: ChatViewModel
    @Environment(\.dismiss) private var dismiss

    @State private var samples = ""
    @State private var guide = ""
    @State private var learning = false
    @State private var errorText: String?
    @State private var learnTask: Task<Void, Never>?
    @State private var confirmRemove = false

    private var sampleLength: Int {
        samples.trimmingCharacters(in: .whitespacesAndNewlines).count
    }

    private var canLearn: Bool {
        sampleLength >= StyleProfile.minimumSampleLength && vm.ollamaReachable == true && !learning
    }

    private var canSave: Bool {
        !guide.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && !learning
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            VStack(alignment: .leading, spacing: 2) {
                Text("Write Like Me")
                    .font(.title2.weight(.semibold)).foregroundColor(.cluInk)
                Text("C.L.U. learns how you write, then drafts emails, messages and posts in your voice.")
                    .font(.subheadline).foregroundColor(.cluMuted)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(.horizontal, 22).padding(.top, 20).padding(.bottom, 14)

            Divider().background(Color.cluInk.opacity(0.07))

            ScrollView {
                VStack(alignment: .leading, spacing: 20) {
                    step(number: 1, title: "Paste a few things you\u{2019}ve written") {
                        textArea($samples, height: 150,
                                 placeholder: "Two or three emails or messages work best. Separate them with a blank line.",
                                 label: "Writing samples")
                        HStack(spacing: 10) {
                            Text(sampleHint)
                                .font(.caption).foregroundColor(.cluMuted)
                                .fixedSize(horizontal: false, vertical: true)
                            Spacer(minLength: 8)
                            if learning {
                                ProgressView().controlSize(.small)
                                Button("Stop") { learnTask?.cancel() }
                                    .buttonStyle(CLUSecondaryButtonStyle())
                            } else {
                                Button(guide.isEmpty ? "Learn My Style" : "Learn Again") { learn() }
                                    .buttonStyle(CLUPrimaryButtonStyle())
                                    .disabled(!canLearn)
                                    .opacity(canLearn ? 1 : 0.4)
                            }
                        }
                    }

                    step(number: 2, title: "Check the notes") {
                        textArea($guide, height: 170,
                                 placeholder: "Your style notes appear here. You can also write them yourself.",
                                 label: "Style notes")
                        Text("Edit anything that\u{2019}s off. Only these notes are kept, on this Mac. Your samples aren\u{2019}t saved.")
                            .font(.caption).foregroundColor(.cluMuted)
                            .fixedSize(horizontal: false, vertical: true)
                    }

                    if let errorText {
                        Label(errorText, systemImage: "exclamationmark.triangle")
                            .font(.callout).foregroundColor(.cluInk)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                .padding(.horizontal, 22).padding(.vertical, 16)
            }

            Divider().background(Color.cluInk.opacity(0.07))

            HStack(spacing: 10) {
                if vm.styleGuide != nil {
                    Button("Remove") { confirmRemove = true }
                        .buttonStyle(CLUSecondaryButtonStyle())
                        .confirmationDialog("Remove your writing style?", isPresented: $confirmRemove) {
                            Button("Remove", role: .destructive) {
                                vm.removeWritingStyle()
                                dismiss()
                            }
                            Button("Cancel", role: .cancel) {}
                        } message: {
                            Text("C.L.U. will go back to its own writing style for drafts.")
                        }
                }
                Spacer()
                Button("Cancel") { dismiss() }
                    .buttonStyle(CLUSecondaryButtonStyle())
                    .keyboardShortcut(.cancelAction)
                Button("Save") { save() }
                    .buttonStyle(CLUPrimaryButtonStyle())
                    .keyboardShortcut(.return, modifiers: .command)
                    .disabled(!canSave)
                    .opacity(canSave ? 1 : 0.4)
            }
            .padding(.horizontal, 22).padding(.vertical, 12)
        }
        .frame(width: 460, height: 600)
        .background(Color(nsColor: .windowBackgroundColor))
        .onAppear { guide = vm.styleGuide ?? "" }
        .onDisappear { learnTask?.cancel() }
    }

    private var sampleHint: String {
        if vm.ollamaReachable != true { return "Start Ollama to learn your style." }
        let missing = StyleProfile.minimumSampleLength - sampleLength
        if missing > 0 { return "Add about \(missing) more characters." }
        return "Runs on this Mac with \(vm.modelName). Takes up to a minute."
    }

    // MARK: Pieces

    private func step<Content: View>(number: Int, title: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                Text("\(number)")
                    .font(.caption.weight(.bold)).foregroundColor(.cluPaper)
                    .frame(width: 18, height: 18)
                    .background(Circle().fill(Color.cluInk))
                    .accessibilityHidden(true)
                Text(title)
                    .font(.callout.weight(.semibold)).foregroundColor(.cluInk)
            }
            content()
        }
    }

    private func textArea(_ text: Binding<String>, height: CGFloat, placeholder: String, label: String) -> some View {
        ZStack(alignment: .topLeading) {
            TextEditor(text: text)
                .font(.callout)
                .scrollContentBackground(.hidden)
                .accessibilityLabel(label)
            if text.wrappedValue.isEmpty {
                Text(placeholder)
                    .font(.callout).foregroundColor(.cluMuted)
                    .padding(.horizontal, 5).padding(.vertical, 1)
                    .allowsHitTesting(false)
                    .accessibilityHidden(true)
            }
        }
        .frame(height: height)
        .padding(6)
        .background(RoundedRectangle(cornerRadius: 8).fill(Color.cluInk.opacity(0.03))
            .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(Color.cluInk.opacity(0.16))))
    }

    // MARK: Actions

    private func learn() {
        errorText = nil
        learning = true
        let text = samples
        learnTask = Task {
            do {
                guide = try await vm.learnWritingStyle(from: text)
            } catch {
                if !Task.isCancelled { errorText = error.localizedDescription }
            }
            learning = false
        }
    }

    private func save() {
        do {
            try vm.saveWritingStyle(guide)
            dismiss()
        } catch {
            errorText = "Couldn\u{2019}t save: \(error.localizedDescription)"
        }
    }
}
