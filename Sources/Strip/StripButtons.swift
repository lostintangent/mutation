import SwiftUI

/// New Tab, two buttons in one glass capsule that follows the tabs' trailing edge, as a toolbar button with an action
/// and a menu is: `plus` opens a terminal, and the chevron opens New Tab's list. Neither is a control or takes focus,
/// because any control in the strip has the window rebuild its key view loop on every frame of a resize. The strip's
/// control takes their clicks, and their actions do what a button's would.
struct NewTabButton: View {
    let controller: WindowController

    var body: some View {
        let motion = controller.strip
        let hovered = motion.hoveredButton
        HStack(spacing: 0) {
            Image(systemName: "plus")
                .font(.system(size: 14, weight: .medium))
                .foregroundStyle(.primary.opacity(0.85))
                .frame(width: StripMotion.capsuleHeight)
                .frame(maxHeight: .infinity)
                .background { if hovered == .newTab { HoverFill(inset: .all) } }
            Image(systemName: "chevron.down")
                .font(.system(size: 9, weight: .semibold))
                .foregroundStyle(.secondary)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background { if hovered == .newTabList || motion.list == .newTab { HoverFill(inset: .all) } }
        }
        .frame(width: StripMotion.newTabWidth, height: StripMotion.capsuleHeight)
        .overlay(alignment: .leading) { Hairline.upright(16).offset(x: StripMotion.capsuleHeight - 0.5) }
        .surface(Capsule())
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("New Tab")
        .accessibilityAddTraits(.isButton)
        .accessibilityAction { Workspace.shared.newTab(in: controller.model) }
        .accessibilityAction(.showMenu) { motion.list = .newTab }
        .offset(x: motion.newTabX, y: StripMotion.capsuleY)
    }
}

/// The corner's capsule, two buttons in one as New Tab is, which holds the row's trailing corner on every tab, so the
/// hand learns where it is: `command` opens the palette and closes it, and `gearshape` opens Settings and closes it.
/// Each half holds a selected tab's fill while what it opens is open. The gear wears a cup while Keep Awake is on. The
/// strip's control takes their clicks, as New Tab's.
struct CornerButton: View {
    let controller: WindowController
    private let settings = TerminalSettings()

    /// Where the cup sits from the middle of the gear, over its bottom trailing corner.
    private static let badge = CGSize(width: 7, height: 5.5)

    var body: some View {
        let motion = controller.strip
        let hovered = motion.hoveredButton
        let palette = controller.palette
        HStack(spacing: 0) {
            half(Symbol.palette, size: 13, isOpen: palette.isOpen, isHovered: hovered == .palette)
                .accessibilityLabel("Command Palette")
                .accessibilityAction { palette.toggle() }
            half(Symbol.settings, size: 13.5, badge: settings.keepAwake == .off ? nil : "cup.and.saucer.fill",
                 isOpen: motion.list == .settings, isHovered: hovered == .settings)
                .accessibilityLabel("Settings")
                .accessibilityValue(settings.keepAwake.state ?? "")
                .accessibilityAction { controller.toggleSettings(selectingFirst: true) }
        }
        .frame(width: StripMotion.cornerWidth, height: StripMotion.capsuleHeight)
        .overlay { Hairline.upright(16) }
        .surface(Capsule())
        .padding(.trailing, StripMotion.spacing)
        .padding(.top, StripMotion.capsuleY)
        .frame(maxWidth: .infinity, alignment: .trailing)
    }

    /// A half's symbol, which wears `badge` at its bottom trailing corner cut out of the glyph by a ring, as a split
    /// button wears its kind's. The badge comes in with the system's Appear and goes with Disappear, or cross-fades
    /// with Reduce Motion.
    private func half(_ symbol: String, size: CGFloat, badge: String? = nil, isOpen: Bool,
                      isHovered: Bool) -> some View {
        ZStack {
            Image(systemName: symbol)
                .font(.system(size: size, weight: .medium))
                .mask { Cutout(diameter: badge == nil ? 0 : 11.5, center: Self.badge).fill(style: .init(eoFill: true)) }
            if let badge {
                Image(systemName: badge)
                    .font(.system(size: 7.5, weight: .semibold))
                    .offset(Self.badge)
                    .transition(Motion.reducesMotion ? .opacity : .init(.symbolEffect(.appear)))
            }
        }
        .foregroundStyle(.primary.opacity(0.85))
        .animation(Motion.reducesMotion ? .easeInOut(duration: 0.12) : .default, value: badge)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background {
                if isOpen {
                    TabFill().padding(4)
                } else if isHovered {
                    HoverFill(inset: .all)
                }
            }
            .accessibilityElement(children: .ignore)
            .accessibilityAddTraits(.isButton)
    }
}

/// What everything in the strip that takes a click shows under the pointer, as a Mac toolbar's grouped buttons do: the
/// label color at 10% in Dark and 7% in Light, a system glass button's own hover. It's a capsule 4 pt inside the glass
/// on the edges in `inset`, which a tab already is, and a button at a capsule's end keeps 4 pt from the end too.
struct HoverFill: View {
    var inset: Edge.Set = .vertical
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        Capsule().fill(.primary.opacity(scheme == .dark ? 0.1 : 0.07)).padding(inset, 4)
    }
}

extension View {
    /// Shows the strip's fill behind a button while the pointer is on it, unless the button is disabled.
    func hoverFill(inset: Edge.Set = .vertical) -> some View {
        modifier(Hovering(inset: inset))
    }
}

private struct Hovering: ViewModifier {
    let inset: Edge.Set
    @State private var isHovered = false
    @Environment(\.isEnabled) private var isEnabled

    func body(content: Content) -> some View {
        content
            .background { if isHovered && isEnabled { HoverFill(inset: inset) } }
            .onHover { isHovered = $0 }
    }
}
