import SwiftUI

/// The window's one row of controls, on glass over the canvas: the window buttons, a capsule holding every tab, New
/// Tab, and at the trailing end what the selected tab offers and the corner's capsule of Settings and the palette.
/// ``StripMotion`` says where everything is, and an AppKit view over the row takes the pointer, so a press lands where
/// tabs are going rather than where they're drawn.
struct Strip: View {
    let controller: WindowController
    @Environment(\.colorScheme) private var scheme
    private var window: Window { controller.model }
    private var motion: StripMotion { controller.strip }

    var body: some View {
        let row = row
        ZStack(alignment: .topLeading) {
            Group {
                TabsCapsule(motion: motion)
                TabsLayer(motion: motion)
                LiftedTab(motion: motion).accessibilityHidden(true)
            }
            .appearance(scheme(in: row) { $0.restingCapsuleFrame.midX })
            NewTabButton(controller: controller)
                .appearance(scheme(in: row) { StripMotion.newTab(after: $0.restingCapsuleFrame).midX })
            CornerButton(controller: controller).appearance(scheme(in: row) { $0.cornerFrame.midX })
            StripControl(controller: controller)
            TrailingEnd(controller: controller)
                .appearance(scheme(in: row) { $0.trailingFrame.midX })
        }
        // New Tab's list and Settings hang below the row, so they're overlays, which leave the row's height as it is.
        .overlay(alignment: .topLeading) {
            Group {
                switch motion.list {
                case .newTab:
                    NewTabList(controller: controller)
                        .padding(.leading, NewTabList.x(in: motion))
                case .settings:
                    SettingsList(controller: controller)
                        .padding(.leading, SettingsList.x(in: motion))
                case nil:
                    EmptyView()
                }
            }
            .padding(.top, NewTabList.y)
            .transition(.opacity)
        }
        .animation(.easeOut(duration: 0.12), value: motion.list)
        .coordinateSpace(.named(Strip.space))
        // The window's view gives the strip a new width before SwiftUI lays the window out for it, so this follows
        // only the window's tabs.
        .onChange(of: Layout(window: window), initial: true) { motion.sync(width: motion.width) }
        .frame(maxWidth: .infinity, alignment: .topLeading)
        .frame(height: StripMotion.height)
    }

    nonisolated static let space = "Strip"

    /// The appearance the row asks for over each split along the window's top, when the selected tab shows a page. A
    /// tab with none asks for nothing, and its whole row follows the Mac.
    private var row: [(frame: CGRect, scheme: ColorScheme?)] {
        let tab = window.selectedTab
        guard tab.splits.values.contains(where: { $0.page != nil }) else { return [] }
        let bounds = CGRect(x: 0, y: 0, width: motion.width, height: 1000)
        if tab.isMaximized { return [(bounds, tab.focused.page.flatMap(Self.scheme(of:)))] }
        return tab.tree.frames(in: bounds, spacing: SplitsView.spacing).splits.filter { $0.value.minY == 0 }
            .map { ($0.value, tab.splits[$0.key]?.page.flatMap(Self.scheme(of:))) }
    }

    /// Each capsule draws in the appearance of the row under its `middle`, which a page can set apart from the Mac's. It
    /// reads where a capsule rests rather than where a Slide has it, so the strip's motion doesn't run this body.
    private func scheme(in row: [(frame: CGRect, scheme: ColorScheme?)], at middle: (StripMotion) -> CGFloat)
        -> ColorScheme {
        guard !row.isEmpty else { return scheme }
        let x = middle(motion)
        let split = row.first { $0.frame.minX <= x && x <= $0.frame.maxX }
            ?? row.min { abs($0.frame.midX - x) < abs($1.frame.midX - x) }
        return split?.scheme ?? scheme
    }

    /// The appearance a page asks for once it has painted: Light where its color's relative luminance is above 0.18,
    /// where black and white text read alike, and Dark where it's below.
    static func scheme(of page: Page) -> ColorScheme? {
        guard !page.isEmpty, let color = page.background.usingColorSpace(.sRGB) else { return nil }
        func linear(_ value: CGFloat) -> CGFloat { value <= 0.04045 ? value / 12.92 : pow((value + 0.055) / 1.055, 2.4) }
        let luminance = 0.2126 * linear(color.redComponent) + 0.7152 * linear(color.greenComponent)
            + 0.0722 * linear(color.blueComponent)
        return luminance > 0.18 ? .light : .dark
    }

    /// What the strip lays out from, besides its width.
    private struct Layout: Equatable {
        let tabs: [UUID]
        let pinned: [Bool]
        let selection: UUID
        let isLocating: Bool
        let holdsPage: Bool

        @MainActor init(window: Window) {
            tabs = window.tabs.map(\.id)
            pinned = window.tabs.map(\.isPinned)
            selection = window.selection
            isLocating = window.isLocating
            holdsPage = window.holdsPage
        }
    }
}

extension View {
    /// Draws in an appearance, its glass, text, symbols and fills together, changing in the row's fade.
    fileprivate func appearance(_ scheme: ColorScheme) -> some View {
        environment(\.colorScheme, scheme).animation(.easeInOut(duration: 0.15), value: scheme)
    }
}

/// The glass the tabs sit in, which wraps them as they come and go. Narrower than its height, which only an emptied
/// capsule gets, it fades with its width, so its last frames show no stray rims.
private struct TabsCapsule: View {
    let motion: StripMotion

    var body: some View {
        Color.clear
            .frame(width: motion.capsuleWidth, height: StripMotion.capsuleHeight)
            .surface(Capsule())
            .opacity(min(1, motion.capsuleWidth / StripMotion.capsuleHeight))
            .offset(x: StripMotion.capsuleX, y: StripMotion.capsuleY)
    }
}

/// Every tab and the selection, clipped to the capsule. The pinned tabs and their line hold its leading end and the
/// rest scroll beside them, fading out at an end they run past.
private struct TabsLayer: View {
    let motion: StripMotion
    @Environment(\.displayScale) private var scale

    var body: some View {
        let fades = motion.fades
        ZStack(alignment: .topLeading) {
            SelectionFill(motion: motion, fades: fades)
            ZStack(alignment: .topLeading) {
                ZStack(alignment: .topLeading) {
                    ForEach(motion.slots.filter(\.isPinned)) { TabSlot(slot: $0, motion: motion) }
                    PinnedHairline(motion: motion)
                }
                .scrolled(by: motion.scrolled(isPinned: true), scale: scale)
                .inCapsule(of: motion)
                ZStack(alignment: .topLeading) {
                    ForEach(motion.slots.filter { !$0.isPinned }) { TabSlot(slot: $0, motion: motion) }
                }
                .scrolled(by: motion.scroll.value, scale: scale)
                .inCapsule(of: motion)
                .mask(alignment: .leading) { Color.black.padding(.leading, fades.start) }
            }
            .mask { Fades(fades: fades, pinned: .black) }
        }
        .clipShape(Capsule())
        .offset(x: StripMotion.capsuleX, y: StripMotion.capsuleY)
        // The title field of a tab being renamed takes its own clicks, which the strip's control lets through.
        .allowsHitTesting(motion.window.renaming != nil)
    }
}

/// The selected tab's brighter fill, washed with its tint, which glides between tabs in one piece across the capsule. A
/// window's only tab has none, and it fades in as a second tab opens. Resting on a tab that scrolls, it hides under
/// the pinned tabs and fades at an end of the row as its tab does.
private struct SelectionFill: View {
    let motion: StripMotion
    let fades: (start: Double, leading: Double, trailing: Double)
    @Environment(\.displayScale) private var scale

    var body: some View {
        let selected = motion.slots.first { $0.id == motion.selection }
        let hidden = motion.lifted != nil && motion.lifted == motion.selection
        let scrolls = !motion.selectsPinned && !motion.selectionX.isMoving
        TabFill(from: motion.washFrom, to: selected?.tab.shownColor, wash: motion.wash.value)
            .animation(.easeInOut(duration: 0.15)) { $0.opacity(motion.hasOneTab ? 0 : 1) }
            .frame(width: max(0, motion.selectionWidth.value), height: StripMotion.tabHeight)
            .offset(x: motion.selectionX.value)
            .scrolled(by: motion.scrolled(isPinned: motion.selectsPinned), scale: scale)
            .opacity(selected == nil || hidden ? 0 : 1)
            .inCapsule(of: motion)
            .mask {
                if scrolls { Fades(fades: fades, pinned: .clear) } else { Color.black }
            }
    }
}

/// Where the tabs after the pinned ones show, from `fades.start`, fading in and out over each end of the row they run
/// past, and before that, the pinned tabs' place in `pinned`.
private struct Fades: View {
    let fades: (start: Double, leading: Double, trailing: Double)
    let pinned: Color

    var body: some View {
        HStack(spacing: 0) {
            pinned.frame(width: fades.start)
            LinearGradient(colors: [.clear, .black], startPoint: .leading, endPoint: .trailing)
                .frame(width: fades.leading)
            Color.black
            LinearGradient(colors: [.black, .clear], startPoint: .leading, endPoint: .trailing)
                .frame(width: fades.trailing)
        }
    }
}

extension View {
    /// Moves tabs and the selection back along the row by how far it has scrolled, to the nearest pixel. A transform
    /// moves them as they're drawn, where an offset would place every view in every tab again, and draw their shapes
    /// and text again, on each frame of a scroll.
    fileprivate func scrolled(by distance: Double, scale: CGFloat) -> some View {
        transformEffect(CGAffineTransform(translationX: -(distance * scale).rounded() / scale, y: 0))
    }

    /// Sets tabs inside the capsule, as wide as it draws.
    fileprivate func inCapsule(of motion: StripMotion) -> some View {
        padding(StripMotion.inset)
            .frame(width: motion.capsuleWidth, height: StripMotion.capsuleHeight, alignment: .topLeading)
    }
}

/// One tab where the strip has it, with a faint fill under the pointer. While a person renames it, its title is a field
/// and an accent ring goes around it, as around the location field.
private struct TabSlot: View {
    let slot: StripMotion.Slot
    let motion: StripMotion

    var body: some View {
        let isSelected = slot.looksSelected
        let isHovered = motion.hover == slot.id
        let isRenaming = motion.window.renaming == slot.id && !slot.isPinned
        TabLabel(tab: slot.tab, isPinned: slot.isPinned, isSelected: isSelected,
                 showsClose: isHovered && motion.canClose(slot) && !isRenaming, isRenaming: isRenaming,
                 shortcut: motion.shortcut(slot), isHovered: isHovered, circlesSound: isHovered && motion.hoversSound)
            .frame(width: max(0, slot.fadeWidth ?? slot.width.value), height: StripMotion.tabHeight,
                   alignment: slot.isPinned ? .center : .leading)
            .background { if isHovered && !isSelected { HoverFill(inset: []) } }
            .clipShape(Capsule())
            .overlay {
                if isRenaming { Capsule().strokeBorder(Color.accentColor.opacity(0.75), lineWidth: 3) }
            }
            // StripControl gives VoiceOver the tabs, so what draws them stays out of its way, but for the title field of a
            // tab being renamed, which takes the keys.
            .accessibilityHidden(!isRenaming)
            .opacity(slot.ink.value * (motion.lifted == slot.id ? 0 : 1))
            .offset(x: slot.x.value)
            // The row lines its tabs up by their leading and top edges, which are always at 0. Saying so keeps SwiftUI
            // from asking every view in each label for them whenever the strip lays out again, on every step of a
            // resize.
            .alignmentGuide(.leading) { _ in 0 }
            .alignmentGuide(.top) { _ in 0 }
    }
}

/// The line between the pinned tabs and the rest.
private struct PinnedHairline: View {
    let motion: StripMotion

    var body: some View {
        let slots = motion.live
        if slots.first?.isPinned == true, let first = slots.first(where: { !$0.isPinned }) {
            Capsule()
                .fill(Hairline.ink)
                .frame(width: 1, height: 14)
                .offset(x: first.x.value - StripMotion.tabSpacing - (StripMotion.hairline + 1) / 2 + 0.5, y: 7)
        }
    }
}

/// A dragged tab, lifted over the strip.
private struct LiftedTab: View {
    let motion: StripMotion

    var body: some View {
        if let id = motion.lifted, let slot = motion.slots.first(where: { $0.id == id }) {
            let lift = motion.lift.value
            let isHeld = motion.held == id
            let x = isHeld ? motion.heldX : slot.x.value
            // In hand it shows its title alone. Dropped, it lands as its place draws it, hovered under the pointer.
            let isHovered = motion.hover == id
            Chip(tint: slot.tab.shownColor, width: slot.width.value, alignment: slot.isPinned ? .center : .leading, lift: lift) {
                TabLabel(tab: slot.tab, isPinned: slot.isPinned, isSelected: true,
                         showsClose: isHovered && motion.canClose(slot), shortcut: isHeld ? nil : motion.shortcut(slot),
                         isHovered: isHovered, circlesSound: isHovered && motion.hoversSound)
            }
            .scaleEffect(Motion.reducesMotion ? 1 : 1 + 0.04 * lift)
            .offset(x: StripMotion.tabsX + x - motion.scrolled(isPinned: slot.isPinned), y: StripMotion.tabsY)
            .allowsHitTesting(false)
        }
    }
}
