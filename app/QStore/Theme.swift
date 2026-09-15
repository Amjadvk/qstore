import SwiftUI
import AppKit

/// One place for how the store looks.
///
/// Red kept quiet: the colour lives in the background and in the things you can
/// press, not in the surfaces. A store is a list you read, so the rows stay
/// plain and the red is what draws the eye to Install.
///
/// The store's own brand red is #F81D21. That is right for a logo and far too
/// loud spread across a window, so the gradient is a deep oxblood at low
/// strength and only the controls get anything near full.
///
/// Every colour here comes in two, because the window paints its own ground and
/// so cannot borrow the system's idea of what a label should be. It used to
/// paint a near-black ground and then let the labels take the system's colour -
/// which on a Mac set to Light meant black text on near-black, and an app page
/// nobody could read. Both halves are now stated, and they follow the Mac.
enum Theme {
    /// A colour with a value for each appearance, resolved by AppKit at draw
    /// time. Done this way rather than with @Environment(\.colorScheme) so that
    /// nothing has to be threaded through every view to stay correct.
    static func adaptive(light: NSColor, dark: NSColor) -> Color {
        Color(nsColor: NSColor(name: nil) { appearance in
            appearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua ? dark : light
        })
    }

    private static func rgb(_ r: Double, _ g: Double, _ b: Double,
                            _ a: Double = 1) -> NSColor {
        NSColor(srgbRed: r, green: g, blue: b, alpha: a)
    }

    /// Lightens a dark window and darkens a light one, by the same amount.
    /// Most of the surfaces here are one of these.
    private static func veil(light: Double, dark: Double) -> Color {
        adaptive(light: NSColor(white: 0, alpha: light),
                 dark: NSColor(white: 1, alpha: dark))
    }

    /// The window's backdrop: brightest at the top left, falling away.
    ///
    /// In Dark it is a red that has almost gone out, falling to near-black. In
    /// Light the same wash, at the other end of the scale - enough warmth to be
    /// this app and not enough to be a pink window.
    static let backdrop = LinearGradient(
        stops: [
            .init(color: adaptive(light: rgb(0.985, 0.937, 0.937),
                                  dark: rgb(0.24, 0.05, 0.06)), location: 0.0),
            .init(color: adaptive(light: rgb(0.977, 0.957, 0.957),
                                  dark: rgb(0.12, 0.03, 0.04)), location: 0.35),
            .init(color: adaptive(light: rgb(0.952, 0.952, 0.962),
                                  dark: rgb(0.055, 0.055, 0.062)), location: 1.0),
        ],
        startPoint: .topLeading, endPoint: .bottomTrailing)

    /// What the window itself is cleared to, behind everything SwiftUI draws.
    static let windowBase = adaptive(light: rgb(0.97, 0.96, 0.96),
                                     dark: rgb(0, 0, 0))

    /// Three meanings, three colours - and red is not the one for Install.
    ///
    /// Tinting the whole window red painted every control the same: Install,
    /// Open, Refresh and App Management all arrived in the colour that means
    /// "this will destroy something". Red is now spent only where that is true.

    /// Install, Update, Publish. Green because it means go, and because on an
    /// oxblood ground it is the one hue that cannot be mistaken for a warning.
    /// Darker in Light, where the desaturated green did not hold white text.
    static let go = adaptive(light: rgb(0.10, 0.47, 0.32),
                             dark: rgb(0.17, 0.60, 0.42))

    /// Uninstall and Remove. The only place red belongs.
    static let danger = adaptive(light: rgb(0.72, 0.14, 0.16),
                                 dark: rgb(0.84, 0.26, 0.28))

    /// Everything else - Open, Retry, Refresh, App Management. Neutral, because
    /// nothing about them needs a colour to explain it.
    static let neutralFill = veil(light: 0.065, dark: 0.10)
    static let neutralLabel = adaptive(light: NSColor(white: 0, alpha: 0.84),
                                       dark: NSColor(white: 1, alpha: 0.92))
    /// The same label, stepped back: an unselected category chip.
    static let mutedLabel = adaptive(light: NSColor(white: 0, alpha: 0.58),
                                     dark: NSColor(white: 1, alpha: 0.62))

    /// The selected category chip, the New tag and the logo mark. Darker in
    /// Light so the white lettering on it still holds up at tag sizes.
    static let accent = adaptive(light: rgb(0.78, 0.11, 0.13),
                                 dark: rgb(0.87, 0.22, 0.24))

    /// Frosted panels.
    ///
    /// In Dark, deliberately low-contrast: on a gradient a card that is too
    /// opaque reads as a grey box pasted on top. In Light it goes the other way
    /// - the card has to be *lighter* than the ground to lift off it at all,
    /// so this is white rather than a darkening veil.
    static let cardTint = adaptive(light: NSColor(white: 1, alpha: 0.62),
                                   dark: NSColor(white: 1, alpha: 0.055))
    static let cardStroke = veil(light: 0.085, dark: 0.08)
    static let chipTint = veil(light: 0.055, dark: 0.07)

    /// Text fields and editors: same reasoning as the cards.
    static let fieldFill = adaptive(light: NSColor(white: 1, alpha: 0.72),
                                    dark: NSColor(white: 1, alpha: 0.07))
    static let fieldStroke = veil(light: 0.11, dark: 0.10)

    /// The publish log. Recessed rather than raised - it is the one surface
    /// here that should read as a hole in the window.
    static let wellFill = veil(light: 0.055, dark: 0.22)

    /// The logo mark on the publishing screen, which is drawn from paths and so
    /// has to be told what colour ink is.
    static let markGhost = veil(light: 0.17, dark: 0.17)
    static let markGhostStrong = veil(light: 0.30, dark: 0.30)
    static let markBag = veil(light: 0.05, dark: 0.07)
    static let markBlockIdle = veil(light: 0.12, dark: 0.13)
    /// The halo behind the mark. Weaker in Light, where a 20% red on a near-white
    /// ground stops reading as a glow and starts reading as a grey smudge.
    static let markGlow = adaptive(light: NSColor(srgbRed: 0.78, green: 0.11,
                                                  blue: 0.13, alpha: 0.10),
                                   dark: NSColor(srgbRed: 0.87, green: 0.22,
                                                 blue: 0.24, alpha: 0.20))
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
            .overlay(Capsule().strokeBorder(Theme.fieldStroke, lineWidth: 0.6))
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
            .background(Theme.fieldFill, in: Capsule())
            .overlay(Capsule().strokeBorder(Theme.fieldStroke, lineWidth: 0.6))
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
            .background(Theme.fieldFill,
                        in: RoundedRectangle(cornerRadius: 8, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous)
                .strokeBorder(Theme.fieldStroke, lineWidth: 0.6))
    }
}

/// The same chrome as GlassEditor, for a view that brings its own text handling.
struct GlassBox: ViewModifier {
    func body(content: Content) -> some View {
        content
            .padding(2)
            .background(Theme.fieldFill,
                        in: RoundedRectangle(cornerRadius: 8, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous)
                .strokeBorder(Theme.fieldStroke, lineWidth: 0.6))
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
        // Not .black: in Light appearance that showed as a black hairline
        // around the gradient wherever the window outran its content.
        window.backgroundColor = NSColor(name: nil) { appearance in
            appearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
                ? .black : NSColor(srgbRed: 0.97, green: 0.96, blue: 0.96, alpha: 1)
        }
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
