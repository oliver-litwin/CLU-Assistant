import SwiftUI
import AppKit
import UniformTypeIdentifiers

// Shared look and feel: colours, materials, glass, logo, form field and button styles.

// MARK: - Color System (monochrome ink on paper, follows Light / Dark appearance)

extension Color {
    /// Resolves to `dark` in Dark appearance and `light` in Light appearance.
    static func cluDynamic(dark: NSColor, light: NSColor) -> Color {
        Color(nsColor: NSColor(name: nil) { appearance in
            appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua ? dark : light
        })
    }
    /// Foreground ink: white in Dark, black in Light.
    static let cluInk   = cluDynamic(dark: .white, light: .black)
    /// Inverse of ink: black in Dark, white in Light.
    static let cluPaper = cluDynamic(dark: .black, light: .white)

    static let cluBg      = cluPaper
    static let cluSidebar = cluPaper
    static let cluSurface = cluInk.opacity(0.05)
    static let cluAccent  = cluInk
    static let cluBorder  = cluInk.opacity(0.10)
    static let cluMuted   = cluInk.opacity(0.60)   // >= 4.5:1 in both appearances
    static let cluText    = cluInk
    static let cluUserBg  = cluInk                 // bubble, paper-coloured text
}

// MARK: - Visual Effect (vibrancy)

struct VisualEffectView: NSViewRepresentable {
    let material: NSVisualEffectView.Material
    let blendingMode: NSVisualEffectView.BlendingMode
    func makeNSView(context: Context) -> NSVisualEffectView {
        let v = NSVisualEffectView()
        v.material = material
        v.blendingMode = blendingMode
        v.state = .active
        return v
    }
    func updateNSView(_ v: NSVisualEffectView, context: Context) {
        v.material = material
        v.blendingMode = blendingMode
    }
}

// MARK: - CLU Logo

struct CLULogoView: View {
    let size: CGFloat
    @Environment(\.colorScheme) private var colorScheme

    private var bundledImage: NSImage? {
        Bundle.main.url(forResource: "CLULogo", withExtension: "png")
            .flatMap { NSImage(contentsOf: $0) }
    }

    var body: some View {
        Group {
            if let img = bundledImage {
                ZStack {
                    if colorScheme == .light { Circle().fill(Color.black) }
                    Image(nsImage: img)
                        .resizable()
                        .scaledToFit()
                        .blendMode(.screen)
                }
                .allowsHitTesting(false)
                .contextMenu {}
            } else {
                ZStack {
                    Circle().strokeBorder(Color.cluInk.opacity(0.9), lineWidth: 2)
                    Text("C.L.U.")
                        .font(.system(size: size * 0.22, weight: .bold))
                        .foregroundColor(.cluInk)
                }
            }
        }
        .frame(width: size, height: size)
    }
}

// MARK: - Form Field

struct CLUFormField: View {
    let label: String
    let placeholder: String
    @Binding var value: String

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(label)
                .font(.subheadline.weight(.medium))
                .foregroundColor(.cluMuted)
                .textCase(.uppercase).kerning(0.8)
            TextField(placeholder, text: $value)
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
        }
    }
}

/// MARK: - Native Glass Helper

/// Applies Apple's native liquid glass to a rounded rect shape.
struct NativeGlassModifier: ViewModifier {
    let cornerRadius: CGFloat
    func body(content: Content) -> some View {
        content.glassEffect(
            .regular,
            in: RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
        )
    }
}

// MARK: - Button Styles

struct CLUPrimaryButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.body.weight(.semibold))
            .foregroundColor(.cluPaper)
            .padding(.horizontal, 20).padding(.vertical, 9)
            .background(
                RoundedRectangle(cornerRadius: 8)
                    .fill(Color.cluInk.opacity(configuration.isPressed ? 0.75 : 0.94))
            )
    }
}

struct CLUSecondaryButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.callout).foregroundColor(.cluMuted)
            .padding(.horizontal, 12).padding(.vertical, 6)
            .background(
                RoundedRectangle(cornerRadius: 7).fill(Color.clear)
                    .background(VisualEffectView(material: .popover, blendingMode: .behindWindow).clipShape(RoundedRectangle(cornerRadius: 7)))
                    .overlay(RoundedRectangle(cornerRadius: 7).fill(Color.cluInk.opacity(configuration.isPressed ? 0.06 : 0.02)))
                    .overlay(RoundedRectangle(cornerRadius: 7).strokeBorder(Color.cluInk.opacity(0.12)))
            )
            .opacity(configuration.isPressed ? 0.75 : 1)
    }
}
