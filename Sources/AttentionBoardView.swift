import SwiftUI
import AppKit

// MARK: - View model

@MainActor
final class AttentionBoardViewModel: ObservableObject {
    @Published var radar: [MailItem] = []
    @Published var finance: [MailItem] = []
    @Published var worth: [MailItem] = []
    @Published var routine: [MailItem] = []
    @Published var drafts: [DraftItem] = []
    @Published var driveRecent: [DriveFile] = []
    @Published var driveLatestFallback: DriveFile?

    @Published var unreadCount: Int = 0
    @Published var isLoading = false
    @Published var isSigningIn = false
    @Published var errorMessage: String?
    @Published var lastSynced: Date?
    @Published var routineExpanded = false
    @Published var driveExpanded = false

    private var autoRefreshTask: Task<Void, Never>?

    var oauth: GoogleOAuthService { GoogleOAuthService.shared }

    func startAutoRefresh() {
        guard autoRefreshTask == nil else { return }
        autoRefreshTask = Task { [weak self] in
            while !Task.isCancelled {
                await self?.refresh()
                try? await Task.sleep(nanoseconds: 5 * 60 * 1_000_000_000)
            }
        }
    }

    func stopAutoRefresh() {
        autoRefreshTask?.cancel()
        autoRefreshTask = nil
    }

    func signIn() {
        guard !isSigningIn else { return }
        isSigningIn = true
        errorMessage = nil
        Task {
            do {
                try await GoogleOAuthService.shared.signIn()
                await refresh()
            } catch {
                errorMessage = error.localizedDescription
            }
            isSigningIn = false
        }
    }

    func signOut() {
        GoogleOAuthService.shared.signOut()
        radar = []; finance = []; worth = []; routine = []
        drafts = []; driveRecent = []; driveLatestFallback = nil
        unreadCount = 0
        errorMessage = nil
    }

    func refresh() async {
        guard GoogleOAuthConfig.isConfigured else {
            errorMessage = "Google sign-in isn't set up yet. Add a client ID and secret in Settings > Attention Board."
            return
        }
        guard oauth.isSignedIn else { return }

        isLoading = true
        errorMessage = nil

        async let unreadTask: [MailItem] = try AttentionService.shared.fetchUnreadThreads()
        async let draftsTask: [DraftItem] = try AttentionService.shared.fetchDrafts()
        async let driveTask: [DriveFile] = try AttentionService.shared.fetchRecentDriveFiles()

        do {
            let unread = try await unreadTask
            applyMail(unread)
            unreadCount = unread.count
        } catch {
            errorMessage = friendlyError(error)
        }

        do {
            let d = try await draftsTask
            drafts = d.sorted { (a, b) in (a.date ?? .distantPast) < (b.date ?? .distantPast) }
        } catch {
            if errorMessage == nil { errorMessage = friendlyError(error) }
        }

        do {
            let files = try await driveTask
            let sorted = files.sorted { (a, b) in (a.modifiedTime ?? .distantPast) > (b.modifiedTime ?? .distantPast) }
            driveRecent = sorted.filter { AttentionTime.daysAgo($0.modifiedTime) < 7 }
            driveLatestFallback = sorted.first
        } catch {
            if errorMessage == nil { errorMessage = friendlyError(error) }
        }

        lastSynced = Date()
        isLoading = false
    }

    private func applyMail(_ unread: [MailItem]) {
        var byBucket: [MailBucket: [MailItem]] = [.radar: [], .finance: [], .routine: [], .worth: []]
        for item in unread { byBucket[item.bucket, default: []].append(item) }
        for key in byBucket.keys { byBucket[key]?.sort { (a, b) in (a.date ?? .distantPast) > (b.date ?? .distantPast) } }

        radar = Array(AttentionClassifier.dedupe(byBucket[.radar] ?? []).sorted { (a, b) in (a.date ?? .distantPast) > (b.date ?? .distantPast) }.prefix(10))
        finance = Array((byBucket[.finance] ?? []).prefix(8))
        worth = Array((byBucket[.worth] ?? []).prefix(12))
        routine = Array(AttentionClassifier.dedupe(byBucket[.routine] ?? []).sorted { (a, b) in (a.date ?? .distantPast) > (b.date ?? .distantPast) }.prefix(30))
    }

    private func friendlyError(_ error: Error) -> String {
        if let oauthError = error as? GoogleOAuthError {
            return oauthError.localizedDescription
        }
        if let svc = error as? AttentionServiceError, case .httpError(let code, _) = svc {
            if code == 401 || code == 403 { return "Google needs you to sign in again." }
        }
        return "Couldn't reach Google right now — will retry automatically."
    }
}

// MARK: - Main view

struct AttentionBoardView: View {
    @ObservedObject var vm: ChatViewModel
    @StateObject private var board = AttentionBoardViewModel()
    @ObservedObject private var oauth = GoogleOAuthService.shared
    private let maxContentWidth: CGFloat = 760

    var body: some View {
        VStack(spacing: 0) {
            header
            Divider().background(Color.cluInk.opacity(0.07))

            if !GoogleOAuthConfig.isConfigured {
                notConfiguredState
            } else if !oauth.isSignedIn {
                signedOutState
            } else {
                HStack(spacing: 0) {
                    Spacer(minLength: 0)
                    summaryRow.frame(maxWidth: maxContentWidth)
                    Spacer(minLength: 0)
                }
                .padding(.top, 14)

                ScrollView {
                    HStack(spacing: 0) {
                        Spacer(minLength: 0)
                        VStack(alignment: .leading, spacing: 14) {
                            if let error = board.errorMessage {
                                statusBanner(error)
                            }
                            section(title: "Apprenticeship & job radar", subtitle: "Unread mail mentioning apprenticeships, placements, interviews or security roles.", count: board.radar.count) {
                                rows(board.radar, emptyText: "No apprenticeship, interview or security-role mail unread right now.") { item in
                                    mailRow(item, stripe: item.urgent ? .critical : .accent, tag: item.urgent ? "Time-sensitive" : "Opportunity", tagColor: item.urgent ? .critical : .accent)
                                }
                            }
                            section(title: "Account & finance notices", count: board.finance.count) {
                                rows(board.finance, emptyText: "No account or terms notices unread.") { item in
                                    mailRow(item, stripe: .warn, tag: "Review terms", tagColor: .warn)
                                }
                            }
                            section(title: "Worth a look", count: board.worth.count) {
                                rows(board.worth, emptyText: "Nothing unread outside the sections above — inbox is quiet.") { item in
                                    mailRow(item, stripe: .none, tag: nil, tagColor: .none)
                                }
                            }
                            section(title: "Drafts waiting", count: board.drafts.count) {
                                draftRows()
                            }
                            collapsibleSection(title: "Routine & promotional", count: board.routine.count, expanded: $board.routineExpanded) {
                                rows(board.routine, emptyText: "Nothing routine pending.") { item in
                                    mailRow(item, stripe: .none, tag: nil, tagColor: .none)
                                }
                            }
                            collapsibleSection(title: "Drive activity", count: board.driveRecent.count, expanded: $board.driveExpanded) {
                                driveRows()
                            }
                        }
                        .padding(16)
                        .frame(maxWidth: maxContentWidth)
                        Spacer(minLength: 0)
                    }
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color.clear)   // window-wide glass backdrop shows through, same as the chat pane
        .onAppear { board.startAutoRefresh() }
        .onDisappear { board.stopAutoRefresh() }
    }

    // MARK: Summary

    private var summaryRow: some View {
        HStack(spacing: 8) {
            summaryChip("Radar", board.radar.count, color: stripeColor(.accent))
            summaryChip("Finance", board.finance.count, color: stripeColor(.warn))
            summaryChip("Worth a look", board.worth.count, color: Color.cluInk.opacity(0.5))
            summaryChip("Drafts", board.drafts.count, color: stripeColor(.warn))
        }
    }

    private func summaryChip(_ label: String, _ count: Int, color: Color) -> some View {
        HStack(spacing: 7) {
            Text("\(count)")
                .font(.system(size: 16, weight: .semibold, design: .monospaced))
                .foregroundColor(count > 0 ? .cluInk : Color.cluInk.opacity(0.3))
            Text(label.uppercased())
                .font(.caption.weight(.semibold)).kerning(0.4)
                .foregroundColor(Color.cluInk.opacity(0.55))
        }
        .padding(.horizontal, 12).padding(.vertical, 9)
        .frame(maxWidth: .infinity)
        .background(RoundedRectangle(cornerRadius: 9).fill(color.opacity(count > 0 ? 0.12 : 0.04)))
        .overlay(RoundedRectangle(cornerRadius: 9).strokeBorder(color.opacity(count > 0 ? 0.22 : 0.08)))
    }

    // MARK: Header

    private var header: some View {
        HStack {
            VStack(alignment: .leading, spacing: 2) {
                Text("Attention Board")
                    .font(.title2.weight(.semibold)).foregroundColor(.cluInk)
                Text(headerSubtitle)
                    .font(.subheadline).foregroundColor(Color.cluInk.opacity(0.55))
            }
            Spacer()
            if oauth.isSignedIn {
                Button {
                    Task { await board.refresh() }
                } label: {
                    Image(systemName: "arrow.clockwise")
                        .font(.body)
                        .foregroundColor(Color.cluInk.opacity(0.55))
                        .rotationEffect(.degrees(board.isLoading ? 360 : 0))
                        .animation(board.isLoading ? .linear(duration: 0.8).repeatForever(autoreverses: false) : .default, value: board.isLoading)
                }
                .buttonStyle(.plain)
                .help("Refresh")
                .accessibilityLabel("Refresh")
            }
        }
        .padding(.horizontal, 24).padding(.top, 22).padding(.bottom, 14)
    }

    private var headerSubtitle: String {
        if !GoogleOAuthConfig.isConfigured { return "Google account not connected" }
        if !oauth.isSignedIn { return "Signed out" }
        if let synced = board.lastSynced { return "synced \(AttentionTime.timeAgo(synced))" }
        return board.isLoading ? "syncing…" : "waiting to sync"
    }

    // MARK: Empty states

    private var notConfiguredState: some View {
        VStack(spacing: 10) {
            Image(systemName: "envelope.badge.shield.half.filled")
                .font(.system(size: 28)).foregroundColor(Color.cluInk.opacity(0.55))
            Text("Google isn't set up yet")
                .font(.system(size: 14, weight: .semibold)).foregroundColor(.cluInk)
            Text("Add a free Google Cloud OAuth client ID and secret in Settings > Attention Board, then reopen this board.")
                .font(.callout).foregroundColor(Color.cluInk.opacity(0.55))
                .multilineTextAlignment(.center)
                .frame(maxWidth: 320)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .padding(30)
    }

    private var signedOutState: some View {
        VStack(spacing: 14) {
            Image(systemName: "tray.full")
                .font(.system(size: 28)).foregroundColor(Color.cluInk.opacity(0.55))
            Text("Connect Gmail & Drive")
                .font(.system(size: 14, weight: .semibold)).foregroundColor(.cluInk)
            Text("Read-only access, kept on this Mac. You sign in through your browser, directly with Google.")
                .font(.callout).foregroundColor(Color.cluInk.opacity(0.55))
                .multilineTextAlignment(.center)
                .frame(maxWidth: 320)
            if let error = board.errorMessage {
                Text(error).font(.subheadline).foregroundColor(.orange).multilineTextAlignment(.center).frame(maxWidth: 320)
            }
            Button {
                board.signIn()
            } label: {
                if board.isSigningIn {
                    ProgressView().controlSize(.small).frame(width: 60)
                } else {
                    Text("Sign in with Google")
                }
            }
            .buttonStyle(CLUPrimaryButtonStyle())
            .disabled(board.isSigningIn)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .padding(30)
    }

    // MARK: Section chrome

    @ViewBuilder
    private func section<C: View>(title: String, subtitle: String? = nil, count: Int, @ViewBuilder content: () -> C) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                Text(title).font(.system(size: 13.5, weight: .semibold)).foregroundColor(.cluInk)
                Spacer()
                countChip(count)
            }
            .padding(.horizontal, 14).padding(.top, 12).padding(.bottom, subtitle == nil ? 8 : 2)
            if let subtitle {
                Text(subtitle)
                    .font(.subheadline).foregroundColor(Color.cluInk.opacity(0.55))
                    .padding(.horizontal, 14).padding(.bottom, 8)
            }
            content()
        }
        .background(RoundedRectangle(cornerRadius: 11).fill(Color.cluInk.opacity(0.04)))
        .overlay(RoundedRectangle(cornerRadius: 11).strokeBorder(Color.cluInk.opacity(0.08)))
    }

    @ViewBuilder
    private func collapsibleSection<C: View>(title: String, count: Int, expanded: Binding<Bool>, @ViewBuilder content: () -> C) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            Button { expanded.wrappedValue.toggle() } label: {
                HStack {
                    Text(title).font(.system(size: 13.5, weight: .semibold)).foregroundColor(.cluInk)
                    Spacer()
                    countChip(count)
                    Image(systemName: "chevron.down")
                        .font(.caption.weight(.semibold)).foregroundColor(Color.cluInk.opacity(0.55))
                        .rotationEffect(.degrees(expanded.wrappedValue ? 180 : 0))
                        .accessibilityHidden(true)
                }
                .padding(.horizontal, 14).padding(.vertical, 12)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            if expanded.wrappedValue { content() }
        }
        .background(RoundedRectangle(cornerRadius: 11).fill(Color.cluInk.opacity(0.04)))
        .overlay(RoundedRectangle(cornerRadius: 11).strokeBorder(Color.cluInk.opacity(0.08)))
    }

    private func countChip(_ n: Int) -> some View {
        Text("\(n)")
            .font(.system(size: 10.5, design: .monospaced))
            .foregroundColor(Color.cluInk.opacity(0.55))
            .padding(.horizontal, 7).padding(.vertical, 2)
            .background(Capsule().fill(Color.cluInk.opacity(0.06)))
    }

    private func statusBanner(_ text: String) -> some View {
        Text(text)
            .font(.system(size: 11.5)).foregroundColor(.orange)
            .padding(.horizontal, 12).padding(.vertical, 8)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(RoundedRectangle(cornerRadius: 8).fill(Color.orange.opacity(0.1)))
    }

    // MARK: Rows

    private enum Stripe { case accent, warn, critical, none }

    private func stripeColor(_ s: Stripe) -> Color {
        switch s {
        case .accent: return Color(red: 0.45, green: 0.55, blue: 0.97)
        case .warn: return Color(red: 0.89, green: 0.63, blue: 0.31)
        case .critical: return Color(red: 0.90, green: 0.45, blue: 0.42)
        case .none: return Color.cluInk.opacity(0.10)
        }
    }

    @ViewBuilder
    private func rows<T: Identifiable, V: View>(_ items: [T], emptyText: String, @ViewBuilder row: @escaping (T) -> V) -> some View {
        if items.isEmpty {
            Text(emptyText)
                .font(.callout).foregroundColor(Color.cluInk.opacity(0.55))
                .padding(.horizontal, 14).padding(.bottom, 14)
        } else {
            VStack(spacing: 0) {
                ForEach(Array(items.enumerated()), id: \.element.id) { index, item in
                    if index > 0 { Divider().background(Color.cluInk.opacity(0.06)) }
                    row(item)
                }
            }
            .padding(.bottom, 4)
        }
    }

    private func mailRow(_ item: MailItem, stripe: Stripe, tag: String?, tagColor: Stripe) -> some View {
        let sender = AttentionClassifier.parseSender(item.sender)
        return Button {
            NSWorkspace.shared.open(item.threadURL)
        } label: {
            HStack(alignment: .top, spacing: 10) {
                RoundedRectangle(cornerRadius: 2).fill(stripeColor(stripe)).frame(width: 3).padding(.vertical, 2)
                VStack(alignment: .leading, spacing: 4) {
                    HStack(alignment: .firstTextBaseline) {
                        Text(item.subject?.isEmpty == false ? item.subject! : "(no subject)")
                            .font(.system(size: 12.5, weight: .medium)).foregroundColor(.cluInk)
                            .lineLimit(2)
                        Spacer()
                        Text(AttentionTime.timeAgo(item.date))
                            .font(.system(size: 10, design: .monospaced)).foregroundColor(Color.cluInk.opacity(0.55))
                    }
                    HStack(spacing: 6) {
                        Text(sender.name).font(.subheadline).foregroundColor(Color.cluInk.opacity(0.55))
                        if let tag {
                            Text(tag.uppercased())
                                .font(.caption.weight(.bold)).kerning(0.3)
                                .foregroundColor(stripeColor(tagColor))
                                .padding(.horizontal, 5).padding(.vertical, 1.5)
                                .background(Capsule().fill(stripeColor(tagColor).opacity(0.15)))
                        }
                        if item.dupeCount > 1 {
                            Text("+\(item.dupeCount - 1) similar").font(.system(size: 10.5)).foregroundColor(Color.cluInk.opacity(0.55))
                        }
                    }
                    if let snippet = item.snippet, !snippet.isEmpty {
                        Text(snippet).font(.subheadline).foregroundColor(Color.cluInk.opacity(0.55)).lineLimit(1)
                    }
                }
            }
            .padding(.horizontal, 14).padding(.vertical, 10)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    @ViewBuilder
    private func draftRows() -> some View {
        if board.drafts.isEmpty {
            Text("No drafts waiting — nothing left unfinished.")
                .font(.callout).foregroundColor(Color.cluInk.opacity(0.55))
                .padding(.horizontal, 14).padding(.bottom, 14)
        } else {
            VStack(spacing: 0) {
                ForEach(Array(board.drafts.enumerated()), id: \.element.id) { index, draft in
                    if index > 0 { Divider().background(Color.cluInk.opacity(0.06)) }
                    let age = AttentionTime.daysAgo(draft.date)
                    let stale = age >= 14
                    Button { NSWorkspace.shared.open(DraftItem.draftsURL) } label: {
                        HStack(alignment: .top, spacing: 10) {
                            RoundedRectangle(cornerRadius: 2).fill(stripeColor(stale ? .warn : .none)).frame(width: 3).padding(.vertical, 2)
                            VStack(alignment: .leading, spacing: 4) {
                                HStack(alignment: .firstTextBaseline) {
                                    Text(draft.subject?.isEmpty == false ? draft.subject! : "(no subject)")
                                        .font(.system(size: 12.5, weight: .medium)).foregroundColor(.cluInk).lineLimit(2)
                                    Spacer()
                                    Text(AttentionTime.timeAgo(draft.date))
                                        .font(.system(size: 10, design: .monospaced)).foregroundColor(Color.cluInk.opacity(0.55))
                                }
                                HStack(spacing: 6) {
                                    Text(draft.toRecipients.isEmpty ? "no recipient set" : "to " + draft.toRecipients.joined(separator: ", "))
                                        .font(.subheadline).foregroundColor(Color.cluInk.opacity(0.55)).lineLimit(1)
                                    if stale {
                                        Text("\(age)D OLD")
                                            .font(.caption.weight(.bold)).kerning(0.3)
                                            .foregroundColor(stripeColor(.warn))
                                            .padding(.horizontal, 5).padding(.vertical, 1.5)
                                            .background(Capsule().fill(stripeColor(.warn).opacity(0.15)))
                                    }
                                }
                            }
                        }
                        .padding(.horizontal, 14).padding(.vertical, 10)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.bottom, 4)
        }
    }

    @ViewBuilder
    private func driveRows() -> some View {
        if board.driveRecent.isEmpty {
            if let latest = board.driveLatestFallback {
                Text("No Drive activity in the past week. Most recent: \(latest.title), updated \(AttentionTime.timeAgo(latest.modifiedTime)).")
                    .font(.callout).foregroundColor(Color.cluInk.opacity(0.55))
                    .padding(.horizontal, 14).padding(.bottom, 14)
            } else {
                Text("No recent Drive activity found.")
                    .font(.callout).foregroundColor(Color.cluInk.opacity(0.55))
                    .padding(.horizontal, 14).padding(.bottom, 14)
            }
        } else {
            VStack(spacing: 0) {
                ForEach(Array(board.driveRecent.prefix(10).enumerated()), id: \.element.id) { index, file in
                    if index > 0 { Divider().background(Color.cluInk.opacity(0.06)) }
                    Button {
                        if let url = file.viewURL { NSWorkspace.shared.open(url) }
                    } label: {
                        HStack(alignment: .top, spacing: 10) {
                            RoundedRectangle(cornerRadius: 2).fill(Color(red: 0.42, green: 0.75, blue: 0.58)).frame(width: 3).padding(.vertical, 2)
                            VStack(alignment: .leading, spacing: 4) {
                                HStack(alignment: .firstTextBaseline) {
                                    Text(file.title).font(.system(size: 12.5, weight: .medium)).foregroundColor(.cluInk).lineLimit(2)
                                    Spacer()
                                    Text(AttentionTime.timeAgo(file.modifiedTime))
                                        .font(.system(size: 10, design: .monospaced)).foregroundColor(Color.cluInk.opacity(0.55))
                                }
                                Text(friendlyMimeType(file.mimeType))
                                    .font(.subheadline).foregroundColor(Color.cluInk.opacity(0.55))
                            }
                        }
                        .padding(.horizontal, 14).padding(.vertical, 10)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.bottom, 4)
        }
    }

    private func friendlyMimeType(_ mime: String?) -> String {
        guard let mime else { return "" }
        let last = mime.split(separator: ".").last.map(String.init) ?? mime
        return last.replacingOccurrences(of: "vnd.google-apps.", with: "")
    }
}
