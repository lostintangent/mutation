import SwiftUI
import Thrush

/// The window's float over its tabs: a small sheet of the window's canvas in one of its corners, with a row across its
/// top that shows its tab, and its split under the row as a tab's splits are under the strip, or the sliver of it that
/// stays at the window's edge while it's tucked away. It draws each sheet where ``FloatMotion`` has it.
struct FloatView: View {
    let controller: WindowController
    private var motion: FloatMotion { controller.floatMotion }

    var body: some View {
        GeometryReader { proxy in
            let window = controller.model
            let _ = motion.follow(window.float, corner: window.floatCorner, size: window.floatSize, in: proxy.size)
            let isChipInHand = ChipPanel.shared.isInHand
            ZStack(alignment: .topLeading) {
                ForEach(motion.sheets) { sheet in
                    FloatSheet(sheet: sheet, isLeaving: sheet.id != motion.current?.id, controller: controller)
                }
                if let sheet = motion.current, sheet.sliver.value > 0 || sheet.isTucked {
                    Sliver(sheet: sheet, width: proxy.size.width, controller: controller)
                }
                if let sheet = motion.current, !sheet.isTucked, sheet.lift.value == 0 {
                    InnerEdges(float: sheet.float, frame: sheet.frame.value, controller: controller)
                }
            }
            .frame(width: proxy.size.width, height: proxy.size.height, alignment: .topLeading)
            // While any chip is in hand, the float fades so the slabs under it show, and a drop there passes it by.
            .animation(.easeInOut(duration: 0.15)) { $0.opacity(isChipInHand ? 0.25 : 1) }
        }
        .onAppear { motion.attach(to: controller.window?.contentView) }
        .onDisappear { motion.attach(to: nil) }
    }
}

/// What a person's hand does with the float: a press lifts it, a drag carries it, and letting go throws it to the
/// corner its speed would carry it to, or tucks it away past the window's side. A press that hardly moves is a click.
@MainActor private struct Hand {
    let controller: WindowController
    let float: Window.Float
    private var motion: FloatMotion { controller.floatMotion }

    func gesture(onClick click: @escaping () -> Void) -> some Gesture {
        DragGesture(minimumDistance: 0, coordinateSpace: .global)
            .onChanged { drag in
                if !motion.isHeld {
                    controller.strip.card.dismiss()
                    motion.hold()
                }
                motion.drag(by: drag.translation)
            }
            .onEnded { drag in
                guard let rest = motion.release(velocity: drag.velocity, projected: drag.predictedEndTranslation)
                else { return }
                if !drag.travels { return click() }
                if controller.model.floatCorner != rest.corner { controller.model.floatCorner = rest.corner }
                if float.isTucked != rest.isTucked { float.isTucked = rest.isTucked }
            }
    }
}

/// The float's two edges that face into the window, and the corner between them, which resize it from its corner as a
/// window's edges do, with its terminal's size on the badge. Each takes the pointer from 5 pt outside the sheet to 2 pt
/// inside it, and the corner 7 pt inside.
private struct InnerEdges: View {
    let float: Window.Float
    let frame: CGRect
    let controller: WindowController

    var body: some View {
        let corner = controller.model.floatCorner
        // The inner edges are the trailing one from a leading corner and the bottom one from a top corner.
        let x = corner.isLeading ? frame.maxX : frame.minX, y = corner.isTop ? frame.maxY : frame.minY
        let across = CGRect(x: corner.isLeading ? x - 2 : x - 5, y: frame.minY, width: 7, height: frame.height)
        let along = CGRect(x: frame.minX, y: corner.isTop ? y - 2 : y - 5, width: frame.width, height: 7)
        let both = CGRect(x: corner.isLeading ? x - 7 : x - 5, y: corner.isTop ? y - 7 : y - 5, width: 12, height: 12)
        let position: FrameResizePosition = switch corner {
        case .topLeading: .bottomTrailing
        case .topTrailing: .bottomLeading
        case .bottomLeading: .topTrailing
        case .bottomTrailing: .topLeading
        }
        ZStack(alignment: .topLeading) {
            zone(across, resizing: [.horizontal], position: corner.isLeading ? .trailing : .leading)
            zone(along, resizing: [.vertical], position: corner.isTop ? .bottom : .top)
            zone(both, resizing: [.horizontal, .vertical], position: position)
        }
    }

    private func zone(_ rect: CGRect, resizing axes: Set<SplitTree.Axis>, position: FrameResizePosition) -> some View {
        Color.clear
            .frame(width: rect.width, height: rect.height)
            .contentShape(Rectangle())
            .pointerStyle(.frameResize(position: position))
            .gesture(resizing(along: axes))
            .padding(.leading, rect.minX)
            .padding(.top, rect.minY)
    }

    /// Drags the edges, with the float's tab resizing so its terminal's size shows on the badge, and keeps the size it
    /// lets go at for the window's floats.
    private func resizing(along axes: Set<SplitTree.Axis>) -> some Gesture {
        DragGesture(minimumDistance: 0, coordinateSpace: .global)
            .onChanged { drag in
                let motion = controller.floatMotion
                if !motion.isHeld {
                    motion.holdEdges()
                    float.tab.isResizing = true
                }
                motion.resize(along: axes, by: drag.translation, at: controller.model.floatCorner)
            }
            .onEnded { _ in
                let motion = controller.floatMotion
                motion.releaseEdges()
                float.tab.isResizing = false
                if let size = motion.current?.frame.target.size, size != controller.model.floatSize {
                    controller.model.floatSize = size
                }
            }
    }
}

/// The 24 pt of a tucked float that stays at the window's edge, its full height in the strip's glass with a chevron at
/// the middle pointing back into the window, or any mark its tab would show. As the float slides there or back, or is
/// held past the line, the glass covers the sheet inside the window, its chevron or mark where the sliver shows it.
/// Resting on it shows its tab's title card beside it, and a click on it, or a drag out of it, brings the float back.
private struct Sliver: View {
    let sheet: FloatMotion.Sheet
    let width: CGFloat
    let controller: WindowController

    var body: some View {
        let isLeading = sheet.sliverFrame(in: width).minX == 0
        let frame = sheet.glass(in: width)
        // Its corners are square where the window's edge cuts it.
        let radius = FloatMotion.cornerRadius
        let leading = frame.minX <= 0 ? 0 : radius, trailing = frame.maxX >= width ? 0 : radius
        let shape = UnevenRoundedRectangle(topLeadingRadius: leading, bottomLeadingRadius: leading,
                                           bottomTrailingRadius: trailing, topTrailingRadius: trailing,
                                           style: .continuous)
        let tab = sheet.float.tab, card = controller.strip.card
        TabIcon(tab: tab, symbol: isLeading ? "chevron.compact.right" : "chevron.compact.left")
            // The mark comes in over the second half of the fade, once the sheet's text has gone, so a glyph never
            // sits on a glyph.
            .opacity(max(0, 2 * sheet.sliver.value - 1))
            .frame(width: FloatMotion.sliver, height: frame.height)
            .frame(width: frame.width, height: frame.height, alignment: isLeading ? .trailing : .leading)
            .surface(shape)
            .contentShape(shape)
            .onContinuousHover { phase in
                if case .active = phase { card.point(atSliver: tab.id) } else { card.point(atSliver: nil) }
            }
            .onChange(of: sheet.isTucked) { _, isTucked in if !isTucked { card.leaveSliver() } }
            .onDisappear { card.leaveSliver() }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("Show")
            .accessibilityValue(sheet.float.tab.shownTitle)
            .accessibilityAddTraits(.isButton)
            .accessibilityAction { sheet.float.isTucked = false }
            .accessibilityHidden(!sheet.isTucked)
            .gesture(Hand(controller: controller, float: sheet.float).gesture { sheet.float.isTucked = false })
            .opacity(sheet.sliver.value * sheet.opacity.value)
            .padding(.leading, frame.minX)
            .padding(.top, frame.minY)
            .allowsHitTesting(sheet.isTucked)
    }
}

/// One float's sheet. Its split keeps the size it rests at, at the sheet's top leading corner, so as the sheet travels
/// and grows or shrinks its text is clipped, never scaled.
private struct FloatSheet: View {
    let sheet: FloatMotion.Sheet
    /// Whether it's on its way out, closed or gone back while its tab hides.
    let isLeaving: Bool
    let controller: WindowController
    @Environment(\.colorScheme) private var scheme
    @Environment(\.isOpaque) private var isOpaque

    private var float: Window.Float { sheet.float }
    private var split: Split { sheet.float.split }
    private var handles: Handles { controller.floatMotion.handles }
    private static let row = FloatMotion.row
    /// How far the shadow reaches past the sheet.
    private static let reach: CGFloat = 48

    var body: some View {
        // Lifted in a person's hand, the sheet grows to 102% around its middle, while its split keeps its size.
        let frame = sheet.drawn
        let grid = sheet.grid(of: CGRect(origin: .zero, size: sheet.frame.target.size))
        let hasKeyboard = float.hasKeyboard && !isLeaving
        // A float that goes back into a tab that's hiding shows there at once, so its leaving sheet is empty. Wholly
        // the sliver, tucked away or held past the line, its output is out of sight, so its tab marks what arrives as
        // a hidden tab's does.
        let showsSplit = (!isLeaving || split.isClosed) && sheet.sliver.value < 1
        // Its text goes under the canvas as it closes, and in the first half of its fade into the sliver's glass.
        let covered = max(1 - sheet.ink.value, min(1, 2 * sheet.sliver.value))
        let page = split.page.flatMap { $0.isEmpty ? nil : $0 }
        let shape = RoundedRectangle(cornerRadius: FloatMotion.cornerRadius, style: .continuous)
        ZStack(alignment: .topLeading) {
            WindowMaterial()
            canvas(under: page, hasKeyboard: hasKeyboard, covers: false)
                .mask { Hole(showsSplit ? grid : .zero).fill(style: FillStyle(eoFill: true)) }
                .onTapGesture { takeKeyboard() }
            if showsSplit {
                SplitView(tab: float.tab, split: split, isActive: true, controller: controller)
                    .frame(width: grid.width, height: grid.height)
                    .overlay {
                        if covered > 0 { canvas(under: page, hasKeyboard: hasKeyboard, covers: true).opacity(covered) }
                    }
                    .padding(.top, grid.minY)
            }
            row(width: frame.width, page: page, hasKeyboard: hasKeyboard)
            if !isLeaving, handles.shows(split.id) {
                SplitHandle(split: split, tab: float.tab, controller: controller, actions: Split.Action.floated,
                            handles: handles, frame: handle(on: frame.size))
                    .transition(.opacity)
            }
        }
        .frame(width: frame.width, height: frame.height, alignment: .topLeading)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Float")
        .accessibilityValue(float.tab.shownTitle)
        .accessibilityActions { actions }
        .accessibilityHidden(isLeaving || sheet.isTucked)
        .clipShape(shape)
        .overlay { rim(shape).opacity(sheet.chrome.value) }
        .background { shadow(shape, in: frame.size, lift: sheet.lift.value).opacity(sheet.chrome.value) }
        .onContinuousHover(coordinateSpace: .local) { phase in
            // A float in hand, as its row drags it or its edges resize it, shows no grip, as a split doesn't while a
            // press drags a divider.
            guard case .active(let point) = phase, controller.move == nil, !isLeaving,
                  !controller.floatMotion.isHeld else {
                return handles.pointer(reaching: nil, onHandle: false)
            }
            handles.pointer(reaching: split.id, onHandle: handle(on: frame.size).contains(point),
                            isFocused: float.hasKeyboard)
        }
        .compositingGroup()
        .opacity(sheet.opacity.value * (1 - sheet.sliver.value))
        .padding(.leading, frame.minX)
        .padding(.top, frame.minY)
        .allowsHitTesting(!isLeaving && !sheet.isTucked)
        .onChange(of: showsSplit) { _, showsSplit in
            // A float with the keyboard carried back inside the line has it again as its split comes back.
            if showsSplit, float.hasKeyboard, !isLeaving { controller.keyboard.focus(split.id) }
        }
    }

    /// What the sheet shows where its split doesn't reach: the canvas, or under a page the page's own color, so a page
    /// that's smaller than the sheet in flight never shows a band of canvas beside it.
    @ViewBuilder private func canvas(under page: Page?, hasKeyboard: Bool, covers: Bool) -> some View {
        if let page { Color(nsColor: page.background) } else { EmptyCanvas(isFocused: hasKeyboard, covers: covers) }
    }

    /// The row across the top: the float's tab as the strip draws it, 12 pt in so its icon lines up with the text, its
    /// title fading out before the grip. A page's row is the page's own color, and its title takes the appearance that
    /// color asks for, as the strip's capsules do over a page.
    private func row(width: CGFloat, page: Page?, hasKeyboard: Bool) -> some View {
        TabLabel(tab: float.tab, isPinned: false, isSelected: hasKeyboard, showsClose: false)
            .environment(\.colorScheme, page.flatMap(Strip.scheme(of:)) ?? scheme)
            // VoiceOver reads the title with the float's name.
            .accessibilityHidden(true)
            // It goes in the first half of the sheet's fade into the sliver's glass, before the sliver's mark comes.
            .opacity(max(0, 1 - 2 * sheet.sliver.value))
            .frame(maxWidth: max(0, width / 2 - SplitHandle.grip.width / 2 - 3 - 4), alignment: .leading)
            .padding(.leading, 3)
            .frame(width: width, height: Self.row, alignment: .leading)
            .background { if let page { Color(nsColor: page.background) } }
            .contentShape(Rectangle())
            .gesture(Hand(controller: controller, float: float).gesture { takeKeyboard() })
            .opacity(sheet.chrome.value)
    }

    /// Where the split's handle is on a sheet of `size`, as its grip or grown.
    private func handle(on size: CGSize) -> CGRect {
        SplitHandle.frame(atTopOf: CGRect(origin: .zero, size: size),
                          offering: handles.opened == split.id ? Split.Action.floated : nil)
    }

    /// What VoiceOver offers on the float: its handle's buttons, the other corners and Tuck Away.
    @ViewBuilder private var actions: some View {
        ForEach(Split.Action.floated, id: \.self) { action in
            Button(action.title) { action.perform(on: split, controller: controller) }
        }
        ForEach(Window.Float.Corner.allCases.filter { $0 != controller.model.floatCorner }, id: \.self) { corner in
            Button(corner.name) { controller.model.floatCorner = corner }
        }
        Button("Tuck Away") { float.isTucked = true }
    }

    private func takeKeyboard() { controller.model.focus(split.id) }

    /// The window's rim: in Dark a light line just inside the sheet's edge and a dark outline just outside it, and in
    /// Light the outline alone. With Reduce Transparency or Increase Contrast it's the theme's outline, as on opaque
    /// glass.
    @ViewBuilder private func rim(_ shape: RoundedRectangle) -> some View {
        if isOpaque {
            shape.stroke(Color(nsColor: Gallery.shared.inUse.outline(scheme)), lineWidth: 1)
        } else if scheme == .dark {
            ZStack {
                shape.strokeBorder(Color.white.opacity(0.1), lineWidth: 1)
                shape.inset(by: -0.3).stroke(Color.black.opacity(0.95), lineWidth: 0.6)
            }
        } else {
            shape.inset(by: -0.35).stroke(Color.black.opacity(0.3), lineWidth: 0.7)
        }
    }

    /// The small window's shadow, drawn only around the sheet, so nothing dark shows through the sheet as it fades. A
    /// lifted sheet's is deeper.
    private func shadow(_ shape: RoundedRectangle, in size: CGSize, lift: Double) -> some View {
        shape.fill(.black)
            .shadow(color: .black.opacity(0.25 + 0.1 * lift), radius: 16 + 8 * lift, y: 8 + 6 * lift)
            .padding(Self.reach)
            .mask {
                Hole(CGRect(origin: CGPoint(x: Self.reach, y: Self.reach), size: size),
                     cornerRadius: FloatMotion.cornerRadius)
                    .fill(style: FillStyle(eoFill: true))
            }
            .padding(-Self.reach)
            .allowsHitTesting(false)
    }
}

private extension Window.Float.Corner {
    /// What VoiceOver calls moving the float here.
    var name: String {
        switch self {
        case .topLeading: "Move to Top Left"
        case .topTrailing: "Move to Top Right"
        case .bottomLeading: "Move to Bottom Left"
        case .bottomTrailing: "Move to Bottom Right"
        }
    }
}
