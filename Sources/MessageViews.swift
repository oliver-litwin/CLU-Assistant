import SwiftUI
import AppKit
import UniformTypeIdentifiers

// A single chat message and its action buttons.

// MARK: - Message Row

struct MessageRow: View {
    let message: ChatMessage
    @ObservedObject var vm: ChatViewModel
    var isLast: Bool = false
    @State private var hovered = false

    /// Set when this message is CLU's report on a code block, shown as a card.
    private var report: RunReport? {
        message.role == .user ? RunReport.parse(message.content) : nil
    }

    private var isSearchMatch: Bool {
        !vm.inlineSearchQuery.isEmpty &&
        message.content.localizedCaseInsensitiveContains(vm.inlineSearchQuery)
    }

    var body: some View {
        VStack(alignment: message.role == .user && report == nil ? .trailing : .leading, spacing: 4) {
            if let report {
                // Lines up with the reply text, after CLU's logo (38 + 14).
                RunReportCard(report: report)
                    .padding(.leading, 52)
                    .frame(maxWidth: .infinity, alignment: .leading)
            } else if message.role == .user {
                HStack(alignment: .top, spacing: 0) {
                    Spacer(minLength: 80)
                    userBubble
                }
            } else {
                assistantContent
            }

            if hovered {
                actionRow
                    .padding(.leading, message.role == .assistant ? 40 : (report != nil ? 52 : 0))
                    .transition(.opacity)
                    .animation(.easeInOut(duration: 0.12), value: hovered)
            }
        }
        .padding(isSearchMatch ? 4 : 0)
        .background(
            RoundedRectangle(cornerRadius: 8)
                .fill(isSearchMatch ? Color.cluInk.opacity(0.06) : Color.clear)
                .overlay(
                    RoundedRectangle(cornerRadius: 8)
                        .strokeBorder(isSearchMatch ? Color.cluInk.opacity(0.20) : Color.clear, lineWidth: 1)
                )
        )
        .animation(.easeInOut(duration: 0.15), value: isSearchMatch)
        .onHover { hovered = $0 }
        .animation(.easeInOut(duration: 0.12), value: hovered)
    }

    private var timestampText: String {
        let cal = Calendar.current
        if cal.isDateInToday(message.timestamp) {
            let fmt = DateFormatter()
            fmt.dateFormat = "h:mm a"
            return fmt.string(from: message.timestamp)
        } else {
            let fmt = DateFormatter()
            fmt.dateFormat = "MMM d, h:mm a"
            return fmt.string(from: message.timestamp)
        }
    }

    private var userBubble: some View {
        Text(message.content)
            .font(.title3)
            .foregroundColor(.cluInk)
            .lineSpacing(5)
            .multilineTextAlignment(.leading)
            .padding(.horizontal, 18).padding(.vertical, 12)
            .background(
                RoundedRectangle(cornerRadius: 20, style: .continuous)
                    .fill(Color.cluInk.opacity(0.12))
                    .overlay(
                        RoundedRectangle(cornerRadius: 20, style: .continuous)
                            .strokeBorder(Color.cluInk.opacity(0.18), lineWidth: 1)
                    )
            )
            .textSelection(.enabled)
    }

    private var assistantContent: some View {
        HStack(alignment: .top, spacing: 14) {
            CLULogoView(size: 38)
                .padding(.top, 2)
            Group {
                if message.content.isEmpty && message.isStreaming {
                    TypingIndicator()
                        .padding(.vertical, 8)
                } else {
                    MarkdownRenderer(text: message.content, onRun: { lang, code in
                        vm.runCode(language: lang, code: code)
                    })
                    .padding(.vertical, 2)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private var actionRow: some View {
        HStack(spacing: 2) {
            if message.role == .user {
                // Timestamp
                Text(timestampText)
                    .font(.caption)
                    .foregroundColor(Color.cluInk.opacity(0.55))
                    .padding(.trailing, 4)

                Spacer(minLength: 0)
                if report == nil {
                    MessageActionButton(icon: "arrow.branch", label: "Branch from here") {
                        vm.branchFrom(message: message)
                    }
                    MessageActionButton(icon: "pencil", label: "Edit") {
                        vm.editMessage(message)
                    }
                    CopyActionButton(text: message.content)
                }
            } else {
                if !message.content.isEmpty && !message.isStreaming {
                    // Gemini-style order: 👍 👎 copy | bookmark speak branch regen | memory
                    MessageActionButton(
                        icon: message.rating == true ? "hand.thumbsup.fill" : "hand.thumbsup",
                        label: message.rating == true ? "Remove rating" : "Good response"
                    ) { vm.rateMessage(message, up: true) }

                    MessageActionButton(
                        icon: message.rating == false ? "hand.thumbsdown.fill" : "hand.thumbsdown",
                        label: message.rating == false ? "Remove rating" : "Bad response"
                    ) { vm.rateMessage(message, up: false) }

                    CopyActionButton(text: message.content)

                    // Thin divider
                    Rectangle()
                        .fill(Color.cluInk.opacity(0.10))
                        .frame(width: 1, height: 16)
                        .padding(.horizontal, 4)

                    MessageActionButton(
                        icon: message.isBookmarked ? "bookmark.fill" : "bookmark",
                        label: message.isBookmarked ? "Remove bookmark" : "Bookmark"
                    ) { vm.toggleBookmark(message) }

                    MessageActionButton(
                        icon: vm.speakingMessageId == message.id ? "speaker.wave.2.fill" : "speaker.wave.2",
                        label: vm.speakingMessageId == message.id ? "Stop speaking" : "Read aloud"
                    ) { vm.speak(message: message) }

                    MessageActionButton(icon: "arrow.branch", label: "Branch from here") {
                        vm.branchFrom(message: message)
                    }

                    if isLast {
                        MessageActionButton(icon: "arrow.clockwise", label: "Regenerate") {
                            vm.regenerateLastResponse()
                        }
                    }

                    // Thin divider
                    Rectangle()
                        .fill(Color.cluInk.opacity(0.10))
                        .frame(width: 1, height: 16)
                        .padding(.horizontal, 4)

                    SaveToMemoryButton(content: message.content, vm: vm)
                }

                Spacer(minLength: 0)

                // Timestamp (right-aligned for assistant)
                Text(timestampText)
                    .font(.caption)
                    .foregroundColor(Color.cluInk.opacity(0.55))
                    .padding(.leading, 4)
            }
        }
        .padding(.horizontal, 2)
    }
}

// MARK: - Action Buttons

struct MessageActionButton: View {
    let icon: String
    let label: String
    let action: () -> Void
    @State private var hovered = false

    var body: some View {
        Button(action: action) {
            Image(systemName: icon)
                .font(.callout.weight(.regular))
                .foregroundColor(hovered ? .cluText : .cluMuted)
                .frame(width: 28, height: 28)
                .background(
                    Group {
                        if hovered {
                            RoundedRectangle(cornerRadius: 7).fill(Color.clear)
                                .background(VisualEffectView(material: .popover, blendingMode: .behindWindow).clipShape(RoundedRectangle(cornerRadius: 7)))
                                .overlay(RoundedRectangle(cornerRadius: 7).fill(Color.cluInk.opacity(0.07)))
                        } else {
                            RoundedRectangle(cornerRadius: 7).fill(Color.clear)
                        }
                    }
                )
        }
        .buttonStyle(.plain)
        .onHover { hovered = $0 }
        .help(label)
        .accessibilityLabel(label)
        .animation(.easeInOut(duration: 0.1), value: hovered)
    }
}

struct CopyActionButton: View {
    let text: String
    @State private var copied = false
    @State private var hovered = false

    var body: some View {
        Button {
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(text, forType: .string)
            withAnimation { copied = true }
            DispatchQueue.main.asyncAfter(deadline: .now() + 2) { withAnimation { copied = false } }
        } label: {
            Image(systemName: copied ? "checkmark" : "doc.on.doc")
                .font(.callout.weight(.regular))
                .foregroundColor(copied ? .cluAccent : (hovered ? .cluText : .cluMuted))
                .frame(width: 28, height: 28)
                .background(
                    Group {
                        if hovered {
                            RoundedRectangle(cornerRadius: 7).fill(Color.clear)
                                .background(VisualEffectView(material: .popover, blendingMode: .behindWindow).clipShape(RoundedRectangle(cornerRadius: 7)))
                                .overlay(RoundedRectangle(cornerRadius: 7).fill(Color.cluInk.opacity(0.07)))
                        } else {
                            RoundedRectangle(cornerRadius: 7).fill(Color.clear)
                        }
                    }
                )
        }
        .buttonStyle(.plain)
        .onHover { hovered = $0 }
        .help(copied ? "Copied!" : "Copy")
        .accessibilityLabel(copied ? "Copied" : "Copy")
        .animation(.easeInOut(duration: 0.1), value: hovered)
    }
}

// MARK: - Save to Memory Button

struct SaveToMemoryButton: View {
    let content: String
    @ObservedObject var vm: ChatViewModel
    @State private var saved = false
    @State private var hovered = false

    var body: some View {
        Button {
            vm.saveMessageToMemory(content)
            withAnimation { saved = true }
            DispatchQueue.main.asyncAfter(deadline: .now() + 2.5) { withAnimation { saved = false } }
        } label: {
            Image(systemName: saved ? "brain.fill" : "brain")
                .font(.callout.weight(.regular))
                .foregroundColor(saved ? .cluAccent : (hovered ? .cluText : .cluMuted))
                .frame(width: 28, height: 28)
                .background(
                    Group {
                        if hovered {
                            RoundedRectangle(cornerRadius: 7).fill(Color.clear)
                                .background(VisualEffectView(material: .popover, blendingMode: .behindWindow).clipShape(RoundedRectangle(cornerRadius: 7)))
                                .overlay(RoundedRectangle(cornerRadius: 7).fill(Color.cluInk.opacity(0.07)))
                        } else {
                            RoundedRectangle(cornerRadius: 7).fill(Color.clear)
                        }
                    }
                )
        }
        .buttonStyle(.plain)
        .onHover { hovered = $0 }
        .help(saved ? "Saved to memory!" : "Save to memory")
        .accessibilityLabel(saved ? "Saved to memory" : "Save to memory")
        .animation(.easeInOut(duration: 0.1), value: hovered)
    }
}

// MARK: - Typing Indicator

struct TypingIndicator: View {
    @State private var on = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        HStack(spacing: 5) {
            ForEach(0..<3, id: \.self) { i in
                Circle()
                    .fill(Color.cluInk.opacity(0.7))
                    .frame(width: 6, height: 6)
                    .scaleEffect(on ? 1.0 : 0.45)
                    .opacity(on ? 1 : 0.3)
                    .animation(reduceMotion ? nil : .easeInOut(duration: 0.55).repeatForever().delay(Double(i) * 0.18), value: on)
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("CLU is responding")
        .onAppear { on = true }
    }
}
