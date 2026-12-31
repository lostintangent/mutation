import SwiftUI

extension View {
    /// A glass list under the strip, as the location field's, New Tab's and Settings are, as wide as the field unless
    /// it says otherwise.
    func glassList(width: CGFloat = StripMotion.fieldWidth) -> some View {
        let shape = RoundedRectangle(cornerRadius: 14, style: .continuous)
        return font(.system(size: 13))
            .padding(6)
            .frame(width: width)
            .surface(shape)
            // Glass this small barely blurs, so a terminal's text would read through it. A material under the glass
            // frosts it as the palette's larger panel is frosted.
            .background(.regularMaterial, in: shape)
            // A soft shadow, as the palette's, lifts the list off the terminal beneath it.
            .shadow(color: .black.opacity(0.18), radius: 14, y: 6)
    }

    /// A row of a glass list, with a quiet fill while it's selected. A click lands anywhere on it.
    func glassRow(isSelected: Bool = false) -> some View {
        modifier(GlassRow(isSelected: isSelected))
    }
}

struct GlassRow: ViewModifier {
    static let height: CGFloat = 30
    let isSelected: Bool

    func body(content: Content) -> some View {
        content
            .padding(.horizontal, 8)
            .frame(height: Self.height)
            .selection(isSelected, cornerRadius: 10)
            .contentShape(Rectangle())
    }
}

/// The line between a glass list's groups, or upright between a capsule's parts.
struct Hairline: View {
    /// The line and the room above and below it.
    static let height: CGFloat = 11

    var body: some View {
        Capsule()
            .fill(Ink())
            .frame(height: 1)
            .padding(.horizontal, 8)
            .padding(.vertical, (Self.height - 1) / 2)
    }

    /// The line between a capsule's parts, which says they do different things.
    static func upright(_ height: CGFloat) -> some View {
        Capsule().fill(Ink()).frame(width: 1, height: height)
    }

    /// The label color at 20% in Dark and 30% in Light, which keeps a hairline about 1.6:1 against the glass beside it
    /// in both, and on the opaque backing. It's the label color itself rather than `.primary`, which glass draws at
    /// about a quarter of its opacity.
    private struct Ink: ShapeStyle {
        func resolve(in environment: EnvironmentValues) -> some ShapeStyle {
            Color(nsColor: .labelColor).opacity(environment.colorScheme == .dark ? 0.2 : 0.3)
        }
    }
}
