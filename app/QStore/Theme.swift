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

    /// Three meanings, three colours - and red is not the one for Install.
    ///
    /// Tinting the whole window red painted every control the same: Install,
    /// Open, Refresh and App Management all arrived in the colour that means
    /// "this will destroy something". Red is now spent only where that is true.

    /// Install, Update, Publish. Green because it means go, and because on an
    /// oxblood ground it is the one hue that cannot be mistaken for a warning.
    /// Desaturated so it sits in the theme rather than fighting it.
    static let go = Color(red: 0.17, green: 0.60, blue: 0.42)

    /// Uninstall and Remove. The only place red belongs.
    static let danger = Color(red: 0.84, green: 0.26, blue: 0.28)

    /// Everything else - Open, Retry, Refresh, App Management. Neutral, because
    /// nothing about them needs a colour to explain it.
    static let neutralFill = Color.white.opacity(0.10)
    static let neutralLabel = Color.white.opacity(0.92)

    /// Kept for the selected category chip and the logo mark.
    static let accent = Color(red: 0.87, green: 0.22, blue: 0.24)

    /// Frosted panels. Deliberately low-contrast: on a gradient, a card that is
    /// too opaque reads as a grey box pasted on top.
    static let cardTint = Color.white.opacity(0.055)
    static let cardStroke = Color.white.opacity(0.08)
    static let chipTint = Color.white.opacity(0.07)
}

/// The one thing this screen wants you to do.
struct PrimaryAction: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 12.5, weight: .semibold))
            .foregroundStyle(.white)
            .padding(.horizontal, 15).padding(.vertical, 6)
            .background(Theme.go.opacity(configuration.isPressed ? 0.72 : 1),
                        in: Capsule())
    }
}

/// Available, unremarkable: Open, Retry, Refresh, App Management.
struct NeutralAction: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 12.5, weight: .medium))
            .foregroundStyle(Theme.neutralLabel)
            .padding(.horizontal, 13).padding(.vertical, 6)
            .background(Theme.neutralFill.opacity(configuration.isPressed ? 0.55 : 1),
                        in: Capsule())
            .overlay(Capsule().strokeBorder(Color.white.opacity(0.10), lineWidth: 0.6))
    }
}

/// Uninstall, Remove. Outlined rather than filled: destructive actions should be
/// findable without being the brightest thing on the screen.
struct DangerAction: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 12.5, weight: .medium))
            .foregroundStyle(Theme.danger)
            .padding(.horizontal, 13).padding(.vertical, 6)
            .background(Theme.danger.opacity(configuration.isPressed ? 0.22 : 0.12),
                        in: Capsule())
            .overlay(Capsule().strokeBorder(Theme.danger.opacity(0.45), lineWidth: 0.7))
    }
}

/// A search field that belongs to this window rather than to the system.
///
/// The stock rounded-border field paints itself a light system grey, which on a
/// red header looked like a control borrowed from another app.
struct GlassField: ViewModifier {
    func body(content: Content) -> some View {
        content
            .textFieldStyle(.plain)
            .font(.system(size: 12.5))
            .foregroundStyle(Theme.neutralLabel)
            .padding(.horizontal, 11).padding(.vertical, 6)
            .background(Color.white.opacity(0.07), in: Capsule())
            .overlay(Capsule().strokeBorder(Color.white.opacity(0.10), lineWidth: 0.6))
    }
}

/// The multi-line twin of GlassField. A TextEditor paints its own background,
/// which is why these stayed a flat grey box while the single-line fields turned
/// to glass around them.
struct GlassEditor: ViewModifier {
    var height: CGFloat

    func body(content: Content) -> some View {
        content
            .font(.system(size: 12.5))
            .foregroundStyle(Theme.neutralLabel)
            .scrollContentBackground(.hidden)
            .padding(6)
            .frame(height: height)
            .background(Color.white.opacity(0.06),
                        in: RoundedRectangle(cornerRadius: 8, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous)
                .strokeBorder(Color.white.opacity(0.10), lineWidth: 0.6))
    }
}

/// The same chrome as GlassEditor, for a view that brings its own text handling.
struct GlassBox: ViewModifier {
    func body(content: Content) -> some View {
        content
            .padding(2)
            .background(Color.white.opacity(0.06),
                        in: RoundedRectangle(cornerRadius: 8, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous)
                .strokeBorder(Color.white.opacity(0.10), lineWidth: 0.6))
    }
}

extension View {
    func glassBox() -> some View { modifier(GlassBox()) }
    func glassField() -> some View { modifier(GlassField()) }
    func glassEditor(height: CGFloat) -> some View {
        modifier(GlassEditor(height: height))
    }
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
    /// Applied to the window itself, and re-applied whenever it might have been
    /// undone.
    ///
    /// Setting this once was not enough: switching to another app and coming back
    /// brought the grey title bar with it, because AppKit rebuilds the title bar's
    /// views on activation and takes the default appearance with it. So it is
    /// re-stated on every activation rather than assumed to stick.
    static func apply(to window: NSWindow?) {
        guard let window else { return }
        // Transparent alone is not enough: the content still begins below the
        // title bar, leaving a grey band above the gradient. fullSizeContentView
        // is what actually lets the window be one surface.
        window.styleMask.insert(.fullSizeContentView)
        window.titlebarAppearsTransparent = true
        // The window says QStore in its own header, a few points below. Saying
        // it twice is the kind of thing you stop seeing but never stop reading.
        window.titleVisibility = .hidden
        window.backgroundColor = .black
        window.isMovableByWindowBackground = true
    }

    func makeNSView(context: Context) -> NSView {
        let view = NSView()
        DispatchQueue.main.async {
            Self.apply(to: view.window)
            context.coordinator.watch(view.window)
        }
        return view
    }

    // Re-applied on every SwiftUI update too, which costs nothing and covers any
    // path that rebuilds the window without notifying.
    func updateNSView(_ nsView: NSView, context: Context) {
        Self.apply(to: nsView.window)
    }

    func makeCoordinator() -> Coordinator { Coordinator() }

    final class Coordinator {
        private var window: NSWindow?

        func watch(_ window: NSWindow?) {
            guard let window, self.window == nil else { return }
            self.window = window
            for name: NSNotification.Name in [NSWindow.didBecomeKeyNotification,
                                              NSApplication.didBecomeActiveNotification] {
                NotificationCenter.default.addObserver(
                    forName: name, object: nil, queue: .main
                ) { [weak window] _ in
                    WindowChrome.apply(to: window)
                }
            }
        }
    }
}
