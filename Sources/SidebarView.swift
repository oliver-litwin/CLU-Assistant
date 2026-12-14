import SwiftUI
import AppKit
import UniformTypeIdentifiers

// Sidebar: search, new chat, Attention Board, chat list and session rows.

// MARK: - Sidebar

struct SidebarView: View {
    @ObservedObject var vm: ChatViewModel
    @Binding var isVisible: Bool
    @Binding var focusSearch: Bool
    @State private var searchText = ""
    @State private var selectedTag: String? = nil
    @State private var settingsHovered = false
    @State private var attentionHovered = false
    @State private var newChatHovered = false
    @FocusState private var searchFocused: Bool

    private var filteredSessions: [SavedSession] {
        var base = vm.sessions
        if !searchText.isEmpty {
            base = base.filter { session in
                session.title.localizedCaseInsensitiveContains(searchText)
                || session.messages.contains { msg in
                    (msg["content"] ?? "").localizedCaseInsensitiveContains(searchText)
                }
            }
        }
        if let tag = selectedTag {
            base = base.filter { $0.tags.contains(tag) }
        }
        return base.sorted { a, b in
            if a.isPinned != b.isPinned { return a.isPinned }
            return a.date > b.date
        }
    }

    private var allTags: [String] {
        Array(Set(vm.sessions.flatMap { $0.tags })).sorted()
    }

    private struct SessionGroup { let label: String; let sessions: [SavedSession] }

    private var sessionGroups: [SessionGroup] {
        let cal = Calendar.current
        let now = Date()
        let todayStart    = cal.startOfDay(for: now)
        let yesterdayStart = cal.date(byAdding: .day, value: -1, to: todayStart)!
        let weekStart     = cal.date(byAdding: .day, value: -7, to: todayStart)!
        let monthStart    = cal.date(byAdding: .day, value: -30, to: todayStart)!

        // Pinned always surfaces first regardless of date
        let pinned   = filteredSessions.filter { $0.isPinned }
        let unpinned = filteredSessions.filter { !$0.isPinned }

        func bucket(_ label: String, _ filter: (SavedSession) -> Bool) -> SessionGroup {
            SessionGroup(label: label, sessions: unpinned.filter(filter))
        }

        var groups: [SessionGroup] = []
        if !pinned.isEmpty { groups.append(SessionGroup(label: "PINNED", sessions: pinned)) }
        groups.append(bucket("TODAY")     { Date(timeIntervalSince1970: $0.date) >= todayStart })
        groups.append(bucket("YESTERDAY") { let d = Date(timeIntervalSince1970: $0.date); return d >= yesterdayStart && d < todayStart })
        groups.append(bucket("THIS WEEK") { let d = Date(timeIntervalSince1970: $0.date); return d >= weekStart && d < yesterdayStart })
        groups.append(bucket("THIS MONTH"){ let d = Date(timeIntervalSince1970: $0.date); return d >= monthStart && d < weekStart })
        groups.append(bucket("OLDER")     { Date(timeIntervalSince1970: $0.date) < monthStart })
        return groups
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            // Traffic-lights zone — sidebar toggle lives in ContentView overlay
            Color.clear.frame(height: 44)

            // Search (⌘K focuses this) — above New Chat like Gemini
            HStack(spacing: 8) {
                Image(systemName: "magnifyingglass")
                    .font(.callout).foregroundColor(.cluMuted)
                TextField("Search", text: $searchText)
                    .textFieldStyle(.plain).font(.body).foregroundColor(.cluText)
                    .focused($searchFocused)
            }
            .padding(.horizontal, 12).padding(.vertical, 7)
            .glassEffect(.regular, in: Capsule(style: .continuous))
            .padding(.horizontal, 12).padding(.bottom, 6)
            .onChange(of: focusSearch) { _, val in
                if val { searchFocused = true; focusSearch = false }
            }

            // New Chat — Gemini nav-item style
            // Active state: subtle filled background (like Gemini's selected item)
            // Hover state: glass highlight
            let isNewChat = vm.messages.isEmpty
            Button { vm.newChat() } label: {
                HStack(spacing: 10) {
                    Image(systemName: "square.and.pencil")
                        .font(.system(size: 14, weight: .regular))
                    Text("New chat")
                        .font(.system(size: 14))
                }
                .foregroundColor(Color.cluInk.opacity(isNewChat ? 0.95 : (newChatHovered ? 0.95 : 0.72)))
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 14).padding(.vertical, 9)
                .background(
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .fill(Color.cluInk.opacity(isNewChat ? 0.10 : (newChatHovered ? 0.06 : 0)))
                )
                .contentShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
            }
            .buttonStyle(.plain)
            .keyboardShortcut("n", modifiers: .command)
            .help("New chat")
            .accessibilityLabel("New chat")
            .onHover { newChatHovered = $0 }
            .animation(.easeInOut(duration: 0.15), value: newChatHovered)
            .padding(.horizontal, 10).padding(.bottom, 6)

            // Attention Board — Gmail/Drive digest, local + free, same nav-item style as New chat
            let isAttentionActive = vm.showAttentionBoard
            Button { vm.showAttentionBoard = true } label: {
                HStack(spacing: 10) {
                    Image(systemName: "bell.badge").font(.system(size: 14, weight: .regular))
                    Text("Attention Board").font(.system(size: 14))
                }
                .foregroundColor(Color.cluInk.opacity(isAttentionActive ? 0.95 : (attentionHovered ? 0.95 : 0.72)))
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 14).padding(.vertical, 9)
                .background(
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .fill(Color.cluInk.opacity(isAttentionActive ? 0.10 : (attentionHovered ? 0.06 : 0)))
                )
                .contentShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
            }
            .buttonStyle(.plain)
            .help("Attention Board")
            .accessibilityLabel("Attention Board")
            .onHover { attentionHovered = $0 }
            .animation(.easeInOut(duration: 0.15), value: attentionHovered)
            .padding(.horizontal, 10).padding(.bottom, 6)

            // Tag filter chips
            if !allTags.isEmpty {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 6) {
                        ForEach(allTags, id: \.self) { tag in
                            Button {
                                selectedTag = selectedTag == tag ? nil : tag
                            } label: {
                                Text("#\(tag)")
                                    .font(.system(size: 11.5))
                                    .foregroundColor(selectedTag == tag ? .cluPaper : Color.cluInk.opacity(0.60))
                                    .padding(.horizontal, 10).padding(.vertical, 5)
                                    .background(
                                        Capsule(style: .continuous)
                                            .fill(selectedTag == tag ? Color.cluInk : Color.cluInk.opacity(0.06))
                                    )
                            }
                            .buttonStyle(.plain)
                            .animation(.easeInOut(duration: 0.1), value: selectedTag)
                        }
                    }
                    .padding(.horizontal, 10)
                }
                .padding(.bottom, 8)
            }

            // Persona picker (only shown if personas exist)
            if !vm.personas.isEmpty {
                VStack(alignment: .leading, spacing: 6) {
                    Text("Personas")
                        .font(.system(size: 12.5, weight: .medium))
                        .foregroundColor(Color.cluInk.opacity(0.55))
                        .padding(.horizontal, 16)

                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 6) {
                            // "Default" chip
                            personaChip(
                                label: "Default",
                                isActive: vm.activePersonaId == nil,
                                action: { vm.activePersonaId = nil; vm.savePersonas() }
                            )
                            ForEach(vm.personas) { persona in
                                personaChip(
                                    label: persona.name,
                                    isActive: vm.activePersonaId == persona.id,
                                    action: {
                                        vm.activePersonaId = persona.id
                                        vm.savePersonas()
                                    }
                                )
                            }
                        }
                        .padding(.horizontal, 10)
                    }
                }
                .padding(.bottom, 10)
            }

            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    ForEach(sessionGroups, id: \.label) { group in
                        if !group.sessions.isEmpty {
                            Text(group.label)
                                .font(.caption.weight(.semibold))
                                .foregroundColor(Color.cluInk.opacity(0.55))
                                .kerning(0.8)
                                .padding(.horizontal, 16)
                                .padding(.top, 14)
                                .padding(.bottom, 4)

                            VStack(spacing: 2) {
                                ForEach(group.sessions) { session in
                                    SessionRow(
                                        session: session,
                                        isCurrent: session.id == vm.currentSessionId,
                                        action: { vm.loadSession(session) },
                                        onDelete: { vm.deleteSession(session) },
                                        onPin: { vm.togglePin(session) },
                                        onAddTag: { tag in vm.addTag(tag, to: session) },
                                        onRemoveTag: { tag in vm.removeTag(tag, from: session) },
                                        onRename: { title in vm.renameSession(session, to: title) }
                                    )
                                }
                            }
                            .padding(.horizontal, 10)
                        }
                    }
                }
            }

            Spacer()

            // Settings & help — Gemini bottom row
            Button { vm.showSettings = true } label: {
                HStack(spacing: 10) {
                    Image(systemName: "gearshape").font(.system(size: 14))
                    Text("Settings").font(.system(size: 14))
                }
                .foregroundColor(Color.cluInk.opacity(settingsHovered ? 0.95 : 0.65))
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 14).padding(.vertical, 9)
                .background(
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .fill(Color.cluInk.opacity(settingsHovered ? 0.06 : 0))
                )
                .contentShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
            }
            .buttonStyle(.plain)
            .onHover { settingsHovered = $0 }
            .animation(.easeInOut(duration: 0.12), value: settingsHovered)
            .padding(.horizontal, 10).padding(.bottom, 14)
        }
        // Lay out from the pane's own top edge — without this, the window's
        // title-bar safe area pushes the sidebar content down ~28pt.
        .ignoresSafeArea(.all, edges: .top)
        .frame(width: 282)
        // Full-height flat panel — no corner radius, window clips the corners naturally
        .glassEffect(.regular, in: Rectangle())
        .onAppear { searchFocused = false }
    }

    @ViewBuilder
    private func personaChip(label: String, isActive: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(label)
                .font(.system(size: 11.5, weight: isActive ? .semibold : .regular))
                .foregroundColor(isActive ? .cluPaper : Color.cluInk.opacity(0.60))
                .padding(.horizontal, 11)
                .padding(.vertical, 5)
                .background(
                    Capsule(style: .continuous)
                        .fill(isActive ? Color.cluInk : Color.cluInk.opacity(0.06))
                )
        }
        .buttonStyle(.plain)
        .animation(.easeInOut(duration: 0.12), value: isActive)
    }
}

// MARK: - Session Row

struct SessionRow: View {
    let session: SavedSession
    let isCurrent: Bool
    let action: () -> Void
    let onDelete: () -> Void
    let onPin: () -> Void
    var onAddTag: ((String) -> Void)? = nil
    var onRemoveTag: ((String) -> Void)? = nil
    var onRename: ((String) -> Void)? = nil
    @State private var hovered = false
    @State private var deleteHovered = false
    @State private var pinHovered = false
    @State private var showTagInput = false
    @State private var tagInputText = ""
    @State private var showRenameInput = false
    @State private var renameText = ""

    var body: some View {
        HStack(spacing: 0) {
            Button(action: action) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(session.title)
                        .font(.system(size: 13.5))
                        .foregroundColor(
                            isCurrent ? .cluInk
                            : hovered  ? Color.cluInk.opacity(0.95)
                            : Color.cluInk.opacity(0.70)
                        )
                        .lineLimit(1).truncationMode(.tail)
                    if !session.tags.isEmpty {
                        HStack(spacing: 4) {
                            ForEach(session.tags, id: \.self) { tag in
                                Text("#\(tag)")
                                    .font(.caption)
                                    .foregroundColor(Color.cluInk.opacity(0.55))
                            }
                        }
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.leading, 14).padding(.vertical, 8)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .animation(.easeInOut(duration: 0.1), value: hovered)

            if hovered || session.isPinned {
                // Pin button
                Button(action: onPin) {
                    Image(systemName: session.isPinned ? "pin.fill" : "pin")
                        .font(.caption.weight(.semibold))
                        .foregroundColor(
                            session.isPinned
                                ? Color.cluInk.opacity(0.80)
                                : pinHovered ? Color.cluInk.opacity(0.70) : Color.cluInk.opacity(0.30)
                        )
                        .frame(width: 18, height: 18)
                }
                .buttonStyle(.plain)
                .onHover { pinHovered = $0 }
                .animation(.easeInOut(duration: 0.1), value: pinHovered)
                .padding(.trailing, 2)
                .transition(.opacity)
            }

            if hovered {
                // Delete button
                Button(action: onDelete) {
                    Image(systemName: "xmark")
                        .font(.caption.weight(.semibold))
                        .foregroundColor(deleteHovered ? .cluInk : Color.cluInk.opacity(0.40))
                        .frame(width: 18, height: 18)
                        .background(Circle().fill(Color.cluInk.opacity(deleteHovered ? 0.10 : 0)))
                }
                .buttonStyle(.plain)
                .onHover { deleteHovered = $0 }
                .animation(.easeInOut(duration: 0.1), value: deleteHovered)
                .padding(.trailing, 10)
                .transition(.opacity)
            }
        }
        .background(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill(Color.cluInk.opacity(isCurrent ? 0.15 : (hovered ? 0.07 : 0)))
        )
        .onHover { hovered = $0 }
        .animation(.easeInOut(duration: 0.12), value: hovered)
        .contextMenu {
            Button("Rename…") {
                renameText = session.title   // prefill every time, not just on first appear
                showRenameInput = true
            }
            Button("Add tag…") { showTagInput = true }
            if !session.tags.isEmpty {
                Divider()
                ForEach(session.tags, id: \.self) { tag in
                    Button("Remove #\(tag)") { onRemoveTag?(tag) }
                }
            }
            Divider()
            Button(session.isPinned ? "Unpin" : "Pin") { onPin() }
            Button("Delete", role: .destructive) { onDelete() }
        }
        .sheet(isPresented: $showTagInput) {
            VStack(spacing: 16) {
                Text("Add tag to this chat")
                    .font(.body.weight(.medium))
                    .foregroundColor(.cluInk)
                TextField("tag name", text: $tagInputText)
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
                        if !tagInputText.trimmingCharacters(in: .whitespaces).isEmpty {
                            onAddTag?(tagInputText.trimmingCharacters(in: .whitespaces))
                        }
                        tagInputText = ""; showTagInput = false
                    }
                HStack {
                    Button("Cancel") { tagInputText = ""; showTagInput = false }.buttonStyle(CLUSecondaryButtonStyle())
                    Spacer()
                    Button("Add") {
                        if !tagInputText.trimmingCharacters(in: .whitespaces).isEmpty {
                            onAddTag?(tagInputText.trimmingCharacters(in: .whitespaces))
                        }
                        tagInputText = ""; showTagInput = false
                    }.buttonStyle(CLUPrimaryButtonStyle())
                }
            }
            .padding(24)
            .frame(width: 280)
            .background(
                VisualEffectView(material: .popover, blendingMode: .behindWindow)
                    .overlay(Color.cluPaper.opacity(0.50))
            )
        }
        .sheet(isPresented: $showRenameInput) {
            VStack(spacing: 16) {
                Text("Rename chat")
                    .font(.body.weight(.medium))
                    .foregroundColor(.cluInk)
                TextField("Chat name", text: $renameText)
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
                        if !renameText.trimmingCharacters(in: .whitespaces).isEmpty {
                            onRename?(renameText.trimmingCharacters(in: .whitespaces))
                        }
                        renameText = ""; showRenameInput = false
                    }
                HStack {
                    Button("Cancel") { renameText = ""; showRenameInput = false }.buttonStyle(CLUSecondaryButtonStyle())
                    Spacer()
                    Button("Rename") {
                        if !renameText.trimmingCharacters(in: .whitespaces).isEmpty {
                            onRename?(renameText.trimmingCharacters(in: .whitespaces))
                        }
                        renameText = ""; showRenameInput = false
                    }.buttonStyle(CLUPrimaryButtonStyle())
                }
            }
            .padding(24)
            .frame(width: 280)
            .background(
                VisualEffectView(material: .popover, blendingMode: .behindWindow)
                    .overlay(Color.cluPaper.opacity(0.50))
            )
        }
    }
}
