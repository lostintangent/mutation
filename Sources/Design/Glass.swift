import AppKit
import SwiftUI
import Thrush

extension View {
    /// Regular glass, or with Reduce Transparency or Increase Contrast the theme's opaque backing with an outline.
    func surface<S: Shape>(_ shape: S, interactive: Bool = false) -> some View {
        modifier(Surface(shape: shape, interactive: interactive))
    }
}

extension EnvironmentValues {
    /// Whether glass draws opaque, as Reduce Transparency and Increase Contrast ask.
    var isOpaque: Bool { accessibilityReduceTransparency || colorSchemeContrast == .increased }
}

private struct Surface<S: Shape>: ViewModifier {
    let shape: S
    let interactive: Bool
    @Environment(\.isOpaque) private var isOpaque
    @Environment(\.colorScheme) private var scheme

    func body(content: Content) -> some View {
        if isOpaque {
            let theme = Gallery.shared.inUse
            content
                .background(shape.fill(Color(theme.backing(scheme))))
                .overlay(shape.stroke(Color(nsColor: theme.outline(scheme)), lineWidth: 1))
        } else {
            content.glassEffect(interactive ? .regular.interactive() : .regular, in: shape)
        }
    }
}

extension NSView {
    /// The same backing and outline for an AppKit view's layer, or neither where the view shows its glass. Returns
    /// whether it drew them, so the view hides the glass.
    func drawBacking() -> Bool {
        let workspace = NSWorkspace.shared
        let isOpaque = workspace.accessibilityDisplayShouldReduceTransparency
            || workspace.accessibilityDisplayShouldIncreaseContrast
        let theme = Gallery.shared.inUse, scheme = effectiveAppearance.scheme
        layer?.backgroundColor = isOpaque ? NSColor(theme.backing(scheme)).cgColor : nil
        layer?.borderWidth = isOpaque ? 1 : 0
        layer?.borderColor = theme.outline(scheme).cgColor
        return isOpaque
    }
}

extension NSAppearance {
    var scheme: ColorScheme { bestMatch(from: [.darkAqua, .aqua]) == .darkAqua ? .dark : .light }
}

/// Secondary text on glass, such as a list's headers and details: the label color at 72% in Dark and 85% in Light,
/// since the secondary label color reads under 4.5:1 there, or all of it on a fill, such as a selected row's, where
/// even that reads short. A list's frosting draws the label color lighter in Light than the strip's glass does, so it
/// takes more there.
struct GlassSecondary: ShapeStyle {
    var onFill = false

    func resolve(in environment: EnvironmentValues) -> some ShapeStyle {
        Color(nsColor: .labelColor).opacity(onFill ? 1 : environment.colorScheme == .dark ? 0.72 : 0.85)
    }
}

extension ShapeStyle where Self == GlassSecondary {
    static var glassSecondary: GlassSecondary { GlassSecondary() }

    static func glassSecondary(onFill: Bool) -> GlassSecondary { GlassSecondary(onFill: onFill) }
}

/// The system's material behind the window, which lights the canvas with whatever is behind it.
struct WindowMaterial: NSViewRepresentable {
    func makeNSView(context: Context) -> NSVisualEffectView {
        let view = NSVisualEffectView()
        view.material = .underWindowBackground
        view.blendingMode = .behindWindow
        view.state = .active
        return view
    }

    func updateNSView(_ view: NSVisualEffectView, context: Context) {}
}

extension TerminalTheme {
    /// How opaque a terminal's background draws over the window's material in the split that takes keys, and in the
    /// others, which step back nearer the opaque theme.
    static let focusedOpacity = 0.7, unfocusedOpacity = 0.86
}

extension View {
    /// Marks a list's selected row with a quiet fill of the label color, which keeps the row's text and icon as they
    /// are, so a tint or a mark on it still reads. With Increase Contrast the fill is deeper and outlined, so the
    /// selection never rests on a faint fill alone.
    func selection(_ isSelected: Bool, cornerRadius: CGFloat) -> some View {
        modifier(Selection(isSelected: isSelected, cornerRadius: cornerRadius))
    }
}

private struct Selection: ViewModifier {
    let isSelected: Bool
    let cornerRadius: CGFloat
    @Environment(\.colorScheme) private var scheme
    @Environment(\.colorSchemeContrast) private var contrast

    func body(content: Content) -> some View {
        content.background {
            if isSelected {
                let shape = RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                if contrast == .increased {
                    shape.fill(Color.primary.opacity(0.2)).overlay(shape.strokeBorder(Color.primary.opacity(0.6)))
                } else {
                    shape.fill(Color.primary.opacity(scheme == .dark ? 0.14 : 0.10))
                }
            }
        }
    }
}
