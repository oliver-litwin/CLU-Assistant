import SwiftUI
import AppKit
import UniformTypeIdentifiers

// Root view: sidebar + main pane, window-level commands, settings and first-run hooks.

// MARK: - Root View

struct ContentView: View {
    @ObservedObject var vm: ChatViewModel
    @Environment(\.openSettings) private var openSettings
    @State private var sidebarVisible = true
    @State private var focusSearch = false

    var body: some View {
        ZStack {
            // Full-window liquid-glass backdrop — real desktop blur through the
            // transparent window, darkened so the monochrome UI stays legible.
            CLUGlassBackdrop(tint: 0.22)

            HStack(spacing: 0) {
                if sidebarVisible {
                    // macOS Tahoe floating sidebar pane — inset glass panel that
                    // slides UNDER the traffic lights (they float over its top-left).
                    SidebarView(vm: vm, isVisible: $sidebarVisible, focusSearch: $focusSearch)
                        .overlay(alignment: .trailing) {
                            Rectangle().fill(Color.cluInk.opacity(0.10)).frame(width: 1)
                                .accessibilityHidden(true)
                        }
                        .transition(.move(edge: .leading).combined(with: .opacity))
                }
                if vm.showAttentionBoard {
                    AttentionBoardView(vm: vm)
                        .transition(.opacity)
                } else {
                    MainContentView(vm: vm, sidebarVisible: $sidebarVisible)
                }
            }
        }
        // Sidebar toggle — sits at traffic-light height, slides with the sidebar
        .overlay(alignment: .topLeading) {
            Button {
                withAnimation(.spring(response: 0.32, dampingFraction: 0.85)) {
                    sidebarVisible.toggle()
                }
            } label: {
                Image(systemName: "sidebar.left")
                    .font(.subheadline.weight(.medium))
                    .foregroundColor(Color.cluInk.opacity(sidebarVisible ? 0.60 : 0.80))
                    .frame(width: 28, height: 28)   // HIG: comfortable pointer target
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .modifier(NativeGlassModifier(cornerRadius: 8))
            .accessibilityLabel(sidebarVisible ? "Hide Sidebar" : "Show Sidebar")
            // When sidebar visible: sit at its right edge; when collapsed: beside traffic lights
            .padding(.leading, sidebarVisible ? 248 : 74)
            .padding(.top, 2)  // vertically centered with traffic lights
            .animation(.spring(response: 0.32, dampingFraction: 0.85), value: sidebarVisible)
            .help(sidebarVisible ? "Hide Sidebar" : "Show Sidebar")
        }
        .ignoresSafeArea(.all, edges: .top)
        .background(WindowConfigurator())   // fullSizeContentView + transparent titlebar
        .background(DispatchApprovalHost(dispatch: vm.dispatch))   // approval sheet for code execution
        .animation(.spring(response: 0.32, dampingFraction: 0.85), value: sidebarVisible)
        .onReceive(NotificationCenter.default.publisher(for: .cluNewChat))      { _ in vm.newChat() }
        .onReceive(NotificationCenter.default.publisher(for: .cluOpenSettings)) { _ in openSettings() }
        // Every "Settings" button sets this flag; open the real Settings window.
        .onChange(of: vm.showSettings) { _, show in
            if show {
                vm.showSettings = false
                openSettings()
            }
        }
        .onAppear {
            vm.applyAppearance()
            QuickAskController.shared.attach(vm)
        }
        .onChange(of: vm.appearance) { _, _ in vm.applyAppearance() }
        // First-run welcome (once; skippable).
        .sheet(isPresented: Binding(get: { !vm.hasOnboarded },
                                    set: { if !$0 { vm.hasOnboarded = true } })) {
            OnboardingView(vm: vm)
        }
        .onReceive(NotificationCenter.default.publisher(for: .cluOpenURL)) { note in
            if let url = note.object as? URL { vm.handleURL(url) }
        }
        .onReceive(NotificationCenter.default.publisher(for: .cluToggleSidebar)) { _ in
            withAnimation(.spring(response: 0.32, dampingFraction: 0.85)) { sidebarVisible.toggle() }
        }
        .onReceive(NotificationCenter.default.publisher(for: .cluFocusSearch)) { _ in
            if !sidebarVisible {
                withAnimation(.spring(response: 0.32, dampingFraction: 0.85)) { sidebarVisible = true }
            }
            focusSearch = true
        }
        .onReceive(NotificationCenter.default.publisher(for: .cluPreviousChat)) { _ in vm.navigateSession(forward: false) }
        .onReceive(NotificationCenter.default.publisher(for: .cluNextChat))     { _ in vm.navigateSession(forward: true) }
    }
}
