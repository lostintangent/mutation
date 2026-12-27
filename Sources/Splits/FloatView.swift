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
                    FloatSheet(sheet: sheet, controller: controller)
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
                if motion.grabbed == nil {
                    controller.strip.card.dismiss()
                    motion.hold()
                }
                motion.drag(by: drag.translation)
            }
            .onEnded { drag in
                guard let rest = motion.release(velocity: drag.velocity, projected: drag.predictedEndTranslation)
                else { return }
                if !SplitsView.travels(drag) { return click() }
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
        // Where the inner edges are: the leading one from a trailing corner, and the top one from a bottom corner.
        let x = corner.isLeading ? frame.maxX : frame.minX, y = corner.isTop ? frame.maxY : frame.minY
        let outX: CGFloat = corner.isLeading ? 1 : -1, outY: CGFloat = corner.isTop ? 1 : -1
        let across = CGRect(x: min(x + 5 * outX, x - 2 * outX), y: frame.minY, width: 7, height: frame.height)
        let along = CGRect(x: frame.minX, y: min(y + 5 * outY, y - 2 * outY), width: frame.width, height: 7)
        let both = CGRect(x: min(x + 5 * outX, x - 7 * outX), y: min(y + 5 * outY, y - 7 * outY), width: 12, height: 12)
        let position: FrameResizePosition = switch (corner.isTop, corner.isLeading) {
        case (true, true): .bottomTrailing
        case (true, false): .bottomLeading
        case (false, true): .topTrailing
        case (false, false): .topLeading
        }
        ZStack(alignment: .topLeading) {
            zone(across, edges: .across, pointer: .frameResize(position: corner.isLeading ? .trailing : .leading))
            zone(along, edges: .along, pointer: .frameResize(position: corner.isTop ? .bottom : .top))
            zone(both, edges: [.across, .along], pointer: .frameResize(position: position))
        }
    }

    private func zone(_ rect: CGRect, edges: FloatMotion.Edges, pointer: PointerStyle) -> some View {
        Color.clear
            .frame(width: rect.width, height: rect.height)
            .contentShape(Rectangle())
            .pointerStyle(pointer)
            .gesture(resizing(edges))
            .padding(.leading, rect.minX)
            .padding(.top, rect.minY)
    }

    /// Drags the edges, with the float's tab resizing so its terminal's size shows on the badge, and keeps the size it
    /// lets go at for the window's floats.
    private func resizing(_ edges: FloatMotion.Edges) -> some Gesture {
        DragGesture(minimumDistance: 0, coordinateSpace: .global)
            .onChanged { drag in
                let motion = controller.floatMotion
                if motion.grabbed == nil {
                    motion.holdEdges()
                    float.tab.isResizing = true
                }
                motion.resize(edges, by: drag.translation, at: controller.model.floatCorner)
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
/// held past the line where letting go tucks it, the glass covers as much of the sheet as is in the window, with its
/// chevron or mark where the sliver shows it. Resting on it shows its tab's title card beside it, and a click on it, or
/// a drag out of it, brings the float back.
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
            // The mark comes in over the second half of the sheet's fade into the glass, once the sheet's text has
            // gone, and goes first as the sheet comes back, so a glyph never sits on a glyph.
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
    let controller: WindowController
    @Environment(\.colorScheme) private var scheme
    @Environment(\.isOpaque) private var isOpaque
    @GestureState private var isMoving = false

    private var float: Window.Float { sheet.float }
    private var split: Split { sheet.float.split }
    private var handles: Handles { controller.floatMotion.handles }
    private static let row = FloatMotion.row
    /// How far the shadow reaches past the sheet.
    private static let reach: CGFloat = 48

    var body: some View {
        // Lifted in a person's hand, the sheet grows to 102% around its middle, while its split keeps its size.
        let frame = sheet.drawn
        let grid = FloatMotion.grid(of: CGRect(origin: .zero, size: sheet.frame.target.size))
        let hasKeyboard = float.hasKeyboard && !sheet.isLeaving
        // A float that goes back into a tab that's hiding shows there at once, so its leaving sheet is empty. Wholly
        // the sliver, tucked away or held past the line, its output is out of sight, so its tab marks what arrives as
        // a hidden tab's does.
        let showsSplit = (!sheet.isLeaving || split.isClosed) && sheet.sliver.value < 1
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
            if !sheet.isLeaving, [handles.hovered, handles.flashed, handles.held].contains(split.id) {
                let isGrip = handles.opened != split.id
                let handle = FloatMotion.handle(in: frame.width, isGrip: isGrip)
                SplitHandle(tab: float.tab, split: split, controller: controller, actions: Split.Action.floated,
                            handles: handles, isGrip: isGrip)
                    .gesture(handling)
                    .position(x: handle.midX, y: handle.midY)
                    .opacity(handles.held == split.id ? 0 : 1)
                    .transition(.opacity)
                    .id(Motion.reducesMotion && isGrip)
            }
        }
        .frame(width: frame.width, height: frame.height, alignment: .topLeading)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Float")
        .accessibilityValue(float.tab.shownTitle)
        .accessibilityActions { actions }
        .accessibilityHidden(sheet.isLeaving || sheet.isTucked)
        .clipShape(shape)
        .overlay { rim(shape).opacity(sheet.chrome.value) }
        .background { shadow(shape, in: frame.size, lift: sheet.lift.value).opacity(sheet.chrome.value) }
        .onContinuousHover(coordinateSpace: .local) { phase in
            // A float in hand, as its row drags it or its edges resize it, shows no grip, as a split doesn't while a
            // press drags a divider.
            guard case .active(let point) = phase, controller.move == nil, !sheet.isLeaving,
                  controller.floatMotion.grabbed == nil else {
                return handles.pointer(reaching: nil, onHandle: false)
            }
            let handle = FloatMotion.handle(in: frame.width, isGrip: handles.opened != split.id)
            handles.pointer(reaching: split.id, onHandle: handle.contains(point), isFocused: float.hasKeyboard)
        }
        .compositingGroup()
        .opacity(sheet.opacity.value * (1 - sheet.sliver.value))
        .padding(.leading, frame.minX)
        .padding(.top, frame.minY)
        .allowsHitTesting(!sheet.isLeaving && !sheet.isTucked)
        .onChange(of: isMoving) { _, isMoving in
            // A drag that ends without a drop, as when the float goes, puts the split back.
            if !isMoving { letGo() }
        }
        .onChange(of: showsSplit) { _, showsSplit in
            // A float with the keyboard carried back inside the line has it again as its split comes back.
            if showsSplit, float.hasKeyboard, !sheet.isLeaving { controller.keyboard.focus(split.id) }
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

    /// A press on the grip or the handle that travels 4 pt takes the split in hand as the chip, as a split's handle
    /// does, and lands it where the pointer lets it go. One that doesn't is a click: on the grip it grows the handle,
    /// whose buttons wait for a fresh click, as a split's do.
    private var handling: some Gesture {
        DragGesture(minimumDistance: 0, coordinateSpace: .local)
            .updating($isMoving) { drag, isMoving, _ in
                if SplitsView.travels(drag) { isMoving = true }
            }
            .onChanged { drag in
                guard SplitsView.travels(drag) else { return }
                if controller.move == nil { controller.move = Move(split, of: float.tab, from: controller) }
                controller.move?.drag(to: NSEvent.mouseLocation)
            }
            .onEnded { drag in
                if SplitsView.travels(drag) {
                    guard let move = controller.move, move.tab === float.tab, move.split != nil else { return }
                    controller.move = nil
                    return move.end()
                }
                guard handles.opened == split.id else { return handles.open(split.id) }
                guard (NSApp.currentEvent?.clickCount ?? 1) < 2 else { return }
                let actions = Split.Action.floated
                guard let index = SplitHandle.button(at: drag.startLocation, in: actions),
                      SplitHandle.button(at: drag.location, in: actions) == index else { return }
                actions[index].perform(on: split, in: float.tab, controller: controller)
            }
    }

    /// Puts back a split the float's handle still holds once its drag has gone.
    private func letGo() {
        guard let move = controller.move, move.tab === float.tab, move.split != nil else { return }
        controller.move = nil
        move.cancel()
    }

    /// What VoiceOver offers on the float: its handle's buttons, the other corners and Tuck Away.
    @ViewBuilder private var actions: some View {
        ForEach(Split.Action.floated, id: \.self) { action in
            Button(action.title(in: float.tab)) { action.perform(on: split, in: float.tab, controller: controller) }
        }
        ForEach(Window.Float.Corner.allCases.filter { $0 != controller.model.floatCorner }, id: \.self) { corner in
            Button(corner.name) { controller.model.floatCorner = corner }
        }
        Button("Tuck Away") { float.isTucked = true }
    }

    private func takeKeyboard() {
        if !float.hasKeyboard { float.hasKeyboard = true }
    }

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
