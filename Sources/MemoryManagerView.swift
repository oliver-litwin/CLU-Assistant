import SwiftUI
import AppKit

// =============================================================================
//  MemoryManagerView.swift
//  ---------------------------------------------------------------------------
//  Settings > Persistent Memory > Manage. Browse, search, add, edit and
//  delete what C.L.U. knows, without hand-editing ~/CLU-memory.md.
// =============================================================================

private struct MemoryRow: Identifiable {
    let index: Int
    let text: String
    var id: Int { index }
}

private struct DeletedMemory {
    let index: Int
    let text: String
}

struct MemoryManagerView: View {
    @Environment(\.dismiss) private var dismiss

    @State private var entries: [String] = []
    @State private var query = ""
    /// Index being edited; `newEntry` while adding one.
    @State private var editingIndex: Int?
    @State private var draft = ""
    @State private var lastDeleted: DeletedMemory?
    @State private var errorText: String?
    @FocusState private var editorFocused: Bool

    private static let newEntry = -1

    /// Newest first, filtered by the search field.
    private var rows: [MemoryRow] {
        let q = query.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        return entries.enumerated()
            .filter { q.isEmpty || $0.element.lowercased().contains(q) }
            .map { MemoryRow(index: $0.offset, text: $0.element) }
            .reversed()
    }

    private var draftIsValid: Bool {
        MemoryStore.tidy(draft).count >= MemoryStore.minimumEntryLength
    }

    var body: some View {
        VStack(spacing: 0) {
            header
            Divider().background(Color.cluInk.opacity(0.07))

            ScrollView {
                LazyVStack(alignment: .leading, spacing: 8) {
                    if editingIndex == Self.newEntry {
                        editor(title: "New memory")
                    }
                    if entries.isEmpty && editingIndex == nil {
                        emptyState
                    } else if rows.isEmpty && editingIndex != Self.newEntry {
                        Text("No memories match \u{201C}\(query)\u{201D}.")
                            .font(.callout).foregroundColor(.cluMuted)
                            .frame(maxWidth: .infinity).padding(.top, 40)
                    }
                    ForEach(rows) { row in
                        if editingIndex == row.index {
                            editor(title: "Edit memory")
                        } else {
                            rowView(row)
                        }
                    }
                }
                .padding(.horizontal, 22).padding(.vertical, 16)
            }

            Divider().background(Color.cluInk.opacity(0.07))
            footer
        }
        .frame(width: 460, height: 600)
        .background(Color(nsColor: .windowBackgroundColor))
        .onAppear(perform: reload)
    }

    // MARK: Pieces

    private var header: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .top) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Memory")
                        .font(.title2.weight(.semibold)).foregroundColor(.cluInk)
                    Text("What C.L.U. knows about you. The most relevant entries are added to each message.")
                        .font(.subheadline).foregroundColor(.cluMuted)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 12)
                Button { beginNew() } label: {
                    Label("New", systemImage: "plus")
                }
                .buttonStyle(CLUSecondaryButtonStyle())
                .disabled(editingIndex != nil)
                .keyboardShortcut("n", modifiers: .command)
                .help("Add a memory (\u{2318}N)")
            }
            HStack(spacing: 6) {
                Image(systemName: "magnifyingglass")
                    .font(.callout).foregroundColor(.cluMuted)
                    .accessibilityHidden(true)
                TextField("Search memories", text: $query)
                    .textFieldStyle(.plain).font(.callout)
                if !query.isEmpty {
                    Button { query = "" } label: {
                        Image(systemName: "xmark.circle.fill").foregroundColor(.cluMuted)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Clear search")
                }
            }
            .padding(.horizontal, 9).padding(.vertical, 7)
            .background(RoundedRectangle(cornerRadius: 8).fill(Color.cluInk.opacity(0.05))
                .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(Color.cluInk.opacity(0.10))))
        }
        .padding(.horizontal, 22).padding(.top, 20).padding(.bottom, 14)
    }

    private var emptyState: some View {
        VStack(spacing: 10) {
            Image(systemName: "brain")
                .font(.system(size: 28, weight: .light)).foregroundColor(.cluMuted)
                .accessibilityHidden(true)
            Text("No memories yet")
                .font(.headline).foregroundColor(.cluInk)
            Text("Add things C.L.U. should always know, like your projects, preferences and the people you mention. You can also save any reply with the brain button under it.")
                .font(.callout).foregroundColor(.cluMuted)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
            Button("Add a Memory") { beginNew() }
                .buttonStyle(CLUPrimaryButtonStyle())
                .padding(.top, 4)
        }
        .frame(maxWidth: 340)
        .frame(maxWidth: .infinity)
        .padding(.top, 60)
    }

    private func rowView(_ row: MemoryRow) -> some View {
        HStack(alignment: .top, spacing: 8) {
            Text(row.text)
                .font(.callout).foregroundColor(.cluInk)
                .lineLimit(6)
                .frame(maxWidth: .infinity, alignment: .leading)
                .fixedSize(horizontal: false, vertical: true)
            Menu {
                Button("Edit") { beginEdit(row) }
                Button("Copy") { copy(row.text) }
                Divider()
                Button("Delete", role: .destructive) { delete(row) }
            } label: {
                Image(systemName: "ellipsis")
                    .font(.callout).foregroundColor(.cluMuted)
                    .frame(width: 22, height: 22)
            }
            .menuStyle(.borderlessButton)
            .menuIndicator(.hidden)
            .fixedSize()
            .disabled(editingIndex != nil)
            .accessibilityLabel("Actions for this memory")
        }
        .padding(12)
        .background(RoundedRectangle(cornerRadius: 9).fill(Color.cluInk.opacity(0.04))
            .overlay(RoundedRectangle(cornerRadius: 9).strokeBorder(Color.cluInk.opacity(0.09))))
        .contentShape(RoundedRectangle(cornerRadius: 9))
        .onTapGesture(count: 2) { if editingIndex == nil { beginEdit(row) } }
        .contextMenu {
            Button("Edit") { beginEdit(row) }
            Button("Copy") { copy(row.text) }
            Divider()
            Button("Delete", role: .destructive) { delete(row) }
        }
        .accessibilityElement(children: .combine)
        .accessibilityAction(named: "Edit") { beginEdit(row) }
        .accessibilityAction(named: "Delete") { delete(row) }
    }

    private func editor(title: String) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title)
                .font(.subheadline.weight(.medium)).foregroundColor(.cluMuted)
            TextEditor(text: $draft)
                .font(.callout)
                .scrollContentBackground(.hidden)
                .focused($editorFocused)
                .frame(minHeight: 90, maxHeight: 180)
                .padding(6)
                .background(RoundedRectangle(cornerRadius: 8).fill(Color.cluInk.opacity(0.03))
                    .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(Color.cluInk.opacity(0.20))))
                .accessibilityLabel(title)
            HStack(spacing: 8) {
                Text(draftIsValid ? "\u{2318}Return to save" : "Write at least \(MemoryStore.minimumEntryLength) characters.")
                    .font(.caption).foregroundColor(.cluMuted)
                Spacer()
                Button("Cancel") { cancelEdit() }
                    .buttonStyle(CLUSecondaryButtonStyle())
                    .keyboardShortcut(.cancelAction)
                Button("Save") { commitEdit() }
                    .buttonStyle(CLUPrimaryButtonStyle())
                    .keyboardShortcut(.return, modifiers: .command)
                    .disabled(!draftIsValid)
                    .opacity(draftIsValid ? 1 : 0.4)
            }
        }
        .padding(12)
        .background(RoundedRectangle(cornerRadius: 9).fill(Color.cluInk.opacity(0.06))
            .overlay(RoundedRectangle(cornerRadius: 9).strokeBorder(Color.cluInk.opacity(0.16))))
    }

    private var footer: some View {
        HStack(spacing: 10) {
            if let deleted = lastDeleted {
                Text("Memory deleted.").font(.callout).foregroundColor(.cluInk)
                Button("Undo") { undoDelete(deleted) }
                    .buttonStyle(CLUSecondaryButtonStyle())
                    .keyboardShortcut("z", modifiers: .command)
            } else if let errorText {
                Label(errorText, systemImage: "exclamationmark.triangle")
                    .font(.callout).foregroundColor(.cluInk)
                    .lineLimit(2)
            } else {
                Text("\(entries.count) memor\(entries.count == 1 ? "y" : "ies") \u{00B7} stored only on this Mac")
                    .font(.callout).foregroundColor(.cluMuted)
            }
            Spacer()
            Button("Show File") {
                if !MemoryStore.exists { MemoryStore.ensureExists() }
                NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: MemoryStore.path)])
            }
            .buttonStyle(CLUSecondaryButtonStyle())
            .help("Show ~/CLU-memory.md in Finder")
            Button("Done") { dismiss() }
                .buttonStyle(CLUPrimaryButtonStyle())
                .keyboardShortcut(editingIndex == nil ? .defaultAction : nil)
        }
        .padding(.horizontal, 22).padding(.vertical, 12)
    }

    // MARK: Actions

    private func reload() {
        entries = MemoryStore.loadUserEntries()
    }

    @discardableResult
    private func persist(_ updated: [String]) -> Bool {
        do {
            try MemoryStore.save(entries: updated)
            entries = MemoryStore.loadUserEntries()
            errorText = nil
            return true
        } catch {
            errorText = "Couldn't save: \(error.localizedDescription)"
            return false
        }
    }

    private func beginNew() {
        lastDeleted = nil
        draft = ""
        query = ""
        editingIndex = Self.newEntry
        DispatchQueue.main.async { editorFocused = true }
    }

    private func beginEdit(_ row: MemoryRow) {
        lastDeleted = nil
        draft = row.text
        editingIndex = row.index
        DispatchQueue.main.async { editorFocused = true }
    }

    private func cancelEdit() {
        editingIndex = nil
        draft = ""
    }

    private func commitEdit() {
        guard let index = editingIndex, draftIsValid else { return }
        var updated = entries
        let text = MemoryStore.tidy(draft)
        if index == Self.newEntry {
            updated.append(text)
        } else if updated.indices.contains(index) {
            updated[index] = text
        }
        if persist(updated) { cancelEdit() }
    }

    private func delete(_ row: MemoryRow) {
        guard entries.indices.contains(row.index) else { return }
        var updated = entries
        updated.remove(at: row.index)
        if persist(updated) {
            lastDeleted = DeletedMemory(index: row.index, text: row.text)
        }
    }

    private func undoDelete(_ deleted: DeletedMemory) {
        var updated = entries
        updated.insert(deleted.text, at: min(deleted.index, updated.count))
        if persist(updated) { lastDeleted = nil }
    }

    private func copy(_ text: String) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
    }
}
