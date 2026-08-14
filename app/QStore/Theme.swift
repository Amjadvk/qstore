import SwiftUI
import AppKit

/// One place for how the store looks.
///
/// Red on near-black, kept quiet: the colour lives in the background and in the
/// things you can press, not in the surfaces. A store is a list you read, so the
/// rows stay dark and the red is what draws the eye to Install.
///
/// The store's own brand red is #F81D21. That is right for a logo and far too
/// loud spread across a window, so the gradient uses a deep oxblood at low
/// opacity and only the controls get anything near full strength.
enum Theme {
    /// The window's backdrop: a red that has almost gone out, brightest at the
    /// top left and falling to black.
    static let backdrop = LinearGradient(
        stops: [
            .init(color: Color(red: 0.24, green: 0.05, blue: 0.06), location: 0.0),
            .init(color: Color(red: 0.12, green: 0.03, blue: 0.04), location: 0.35),
            .init(color: Color(red: 0.055, green: 0.055, blue: 0.062), location: 1.0),
        ],
        startPoint: .topLeading, endPoint: .bottomTrailing)

    /// Muted next to the logo's red, because it sits on a dark ground where a
    /// pure hue vibrates.
    static let accent = Color(red: 0.87, green: 0.22, blue: 0.24)

    /// Frosted panels. Deliberately low-contrast: on a gradient, a card that is
    /// too opaque reads as a grey box pasted on top.
    static let cardTint = Color.white.opacity(0.055)
    static let cardStroke = Color.white.opacity(0.08)
    static let chipTint = Color.white.opacity(0.07)
}

/// A frosted panel: the system blur, tinted, with a hairline that keeps its edge
/// from disappearing into the gradient behind it.
struct GlassPanel: ViewModifier {
    var cornerRadius: CGFloat = 13
    var tint: Color = Theme.cardTint

    func body(content: Content) -> some View {
        content
            .background(.ultraThinMaterial,
                        in: RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
            .background(tint,
                        in: RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                    .strokeBorder(Theme.cardStroke, lineWidth: 0.6))
    }
}

extension View {
    func glassPanel(cornerRadius: CGFloat = 13, tint: Color = Theme.cardTint) -> some View {
        modifier(GlassPanel(cornerRadius: cornerRadius, tint: tint))
    }
}

/// Lets the gradient run up behind the title bar, so the window is one surface
/// rather than a coloured area below a grey strip.
struct WindowChrome: NSViewRepresentable {
    func makeNSView(context: Context) -> NSView {
        let view = NSView()
        DispatchQueue.main.async {
            guard let window = view.window else { return }
            window.titlebarAppearsTransparent = true
            window.backgroundColor = .black
            window.isMovableByWindowBackground = true
        }
        return view
    }
    func updateNSView(_ nsView: NSView, context: Context) {}
}
