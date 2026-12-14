import SwiftUI
import AppKit

// =============================================================================
//  WindowConfigurator.swift
//  ---------------------------------------------------------------------------
//  Turns the standard SwiftUI WindowGroup into a borderless, fully translucent
//  "liquid glass" window that blurs the desktop behind it while keeping the
//  black-and-white foreground crisp.
//
//  Your CLUApp already sets `.windowStyle(.hiddenTitleBar)`. That hides the
//  title text but the window chrome is still opaque. This file finishes the job:
//  clear background, full-size content, drag-anywhere, and a soft shadow.
//
//  USAGE (in ContentView.body, attach once near the root):
//
//      ContentView()
//          .background(WindowConfigurator())          // <- grabs & styles NSWindow
//
//  For frosted panels elsewhere (sheets, popovers), use the `.cluGlass()`
//  modifier defined at the bottom of this file. It reuses the existing
//  `VisualEffectView` declared in ContentView.swift — nothing is redefined here.
//
//  NOTE ON macOS 26 "Liquid Glass": On the 2025+ SDKs SwiftUI ships a native
//  `.glassEffect(_:in:)` modifier and `GlassEffectContainer`. This file targets
//  macOS 13+ (matching Package.swift) and uses NSVisualEffectView, which is
//  rock-solid on every version. See `cluGlass` for where to opt into the newer
//  API behind an `if #available(macOS 26, *)` check when you raise the minimum.
// =============================================================================

// MARK: - Window Configurator

/// A zero-size representable whose only job is to reach up into AppKit, grab the
/// hosting `NSWindow`, and apply the glass treatment exactly once.
struct WindowConfigurator: NSViewRepresentable {

    /// Tunables so you can reuse this for secondary windows with different looks.
    var makeMovableByBackground: Bool = true
    var hideTitleBar: Bool = true
    /// When true the traffic-light buttons stay visible (recommended for
    /// usability). Set false for a truly chromeless HUD-style window.
    var showTrafficLights: Bool = true

    func makeNSView(context: Context) -> NSView {
        let probe = NSView(frame: .zero)
        // The view isn't in a window yet inside makeNSView, so defer the lookup
        // to the next runloop tick when the hierarchy is attached.
        DispatchQueue.main.async { [weak probe] in
            guard let window = probe?.window else { return }
            Self.applyGlass(to: window,
                            movableByBackground: makeMovableByBackground,
                            hideTitleBar: hideTitleBar,
                            showTrafficLights: showTrafficLights)
        }
        return probe
    }

    func updateNSView(_ nsView: NSView, context: Context) {
        // Re-assert styling if the window is recreated (e.g. after full-screen).
        guard let window = nsView.window else { return }
        Self.applyGlass(to: window,
                        movableByBackground: makeMovableByBackground,
                        hideTitleBar: hideTitleBar,
                        showTrafficLights: showTrafficLights)
    }

    // MARK: Core styling

    /// Applies the translucent, borderless configuration to an NSWindow.
    /// Safe to call repeatedly.
    static func applyGlass(to window: NSWindow,
                           movableByBackground: Bool,
                           hideTitleBar: Bool,
                           showTrafficLights: Bool) {

        // 1. Make the window itself transparent so the material shows through.
        window.isOpaque = false
        window.backgroundColor = .clear

        // 2. Extend content under the title bar and hide the bar's chrome.
        if hideTitleBar {
            window.styleMask.insert(.fullSizeContentView)
            window.titlebarAppearsTransparent = true
            window.titleVisibility = .hidden
        }

        // 3. Let the user drag the window from any empty background region,
        //    since there's no visible title bar to grab.
        window.isMovableByWindowBackground = movableByBackground

        // 4. Traffic lights: keep them but let them float over the content.
        if !showTrafficLights {
            window.standardWindowButton(.closeButton)?.isHidden = true
            window.standardWindowButton(.miniaturizeButton)?.isHidden = true
            window.standardWindowButton(.zoomButton)?.isHidden = true
        }

        // 5. A soft shadow reads as "floating glass" against the desktop.
        window.hasShadow = true

        // 6. Appearance is set app-wide from Settings (System / Light / Dark);
        //    nothing is forced per window.
    }
}

// MARK: - Root glass backdrop

/// A full-bleed frosted backdrop for the app's root view. Drop this *behind*
/// your content so the desktop blurs through, while your black UI sits on top.
///
///     ZStack {
///         CLUGlassBackdrop()
///         ContentView()
///     }
///
/// The `tint` darkens the frost so white text stays legible over bright
/// wallpapers. Reuses the existing `VisualEffectView` from ContentView.swift.
struct CLUGlassBackdrop: View {
    var tint: Double = 0.35
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    var body: some View {
        Group {
            if reduceTransparency {
                // System "Reduce transparency" is on: no frost, solid surface.
                Color.cluPaper
            } else {
                VisualEffectView(material: .underWindowBackground,
                                 blendingMode: .behindWindow)
                    .overlay(Color.cluPaper.opacity(tint))   // legibility floor
            }
        }
        .ignoresSafeArea()
    }
}

// MARK: - Reusable glass panel modifier

/// Wraps any view in a rounded, frosted, hairline-bordered "glass" card that
/// matches CLU's black-and-white aesthetic. Use for sheets, menus, the command
/// approval dialog, tooltips, etc.
///
///     SomeView().cluGlass(cornerRadius: 16)
///
struct CLUGlassPanel: ViewModifier {
    var cornerRadius: CGFloat = 14
    var material: NSVisualEffectView.Material = .hudWindow
    /// Extra dark wash layered over the frost for contrast. 0 = pure frost.
    var tint: Double = 0.28

    func body(content: Content) -> some View {
        content
            .background(
                ZStack {
                    // Frosted vibrancy pulled from whatever is behind the window.
                    VisualEffectView(material: material, blendingMode: .behindWindow)
                    // Dark wash so white foreground text keeps contrast.
                    Color.cluPaper.opacity(tint)
                    // Faint top-edge highlight sells the "glass" curvature.
                    LinearGradient(
                        colors: [Color.cluInk.opacity(0.10), .clear],
                        startPoint: .top, endPoint: .center
                    )
                }
            )
            .clipShape(RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
            .overlay(
                // 1px white hairline — the signature edge of frosted glass.
                RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                    .strokeBorder(Color.cluInk.opacity(0.14), lineWidth: 1)
            )
            .shadow(color: .black.opacity(0.45), radius: 24, y: 12)

        // --- macOS 26+ upgrade path -------------------------------------------
        // When you raise the deployment target, you can replace the ZStack
        // background above with Apple's native Liquid Glass:
        //
        //     if #available(macOS 26.0, *) {
        //         content.glassEffect(.regular, in:
        //             RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
        //     }
        //
        // Wrap multiple glass elements in a `GlassEffectContainer` so their
        // refractions blend correctly.
    }
}

extension View {
    /// Convenience: `.cluGlass()` — see `CLUGlassPanel`.
    func cluGlass(cornerRadius: CGFloat = 14,
                  material: NSVisualEffectView.Material = .hudWindow,
                  tint: Double = 0.28) -> some View {
        modifier(CLUGlassPanel(cornerRadius: cornerRadius, material: material, tint: tint))
    }
}
