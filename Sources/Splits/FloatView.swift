import SwiftUI
import Thrush

/// The window's float over its tabs: a small sheet of the window's canvas in one of its corners, with a row across its
/// top that shows its tab, and its split under the row as a tab's splits are under the strip. It draws each sheet where
/// ``FloatMotion`` has it.
struct FloatView: View {
    let controller: WindowController
    private var motion: FloatMotion { controller.floatMotion }

    var body: some View {
        GeometryReader { proxy in
            let window = controller.model
            let _ = motion.follow(window.float, corner: window.floatCorner, in: proxy.size)
            ZStack(alignment: .topLeading) {
                ForEach(motion.sheets) { sheet in
                    FloatSheet(sheet: sheet, controller: controller)
                }
            }
            .frame(width: proxy.size.width, height: proxy.size.height, alignment: .topLeading)
        }
        .onAppear { motion.attach(to: controller.window?.contentView) }
        .onDisappear { motion.attach(to: nil) }
    }
}

/// One float's sheet. Its split keeps the size it rests at, at the sheet's top leading corner, so as the sheet travels
/// and grows or shrinks its text is clipped, never scaled.
private struct FloatSheet: View {
    let sheet: FloatMotion.Sheet
    let controller: WindowController
    @Environment(\.colorScheme) private var scheme

    private var float: Window.Float { sheet.float }
    private var split: Split { sheet.float.split }
    private var handles: Handles { controller.floatMotion.handles }
    private static let row = FloatMotion.row
    /// How far the shadow reaches past the sheet.
    private static let reach: CGFloat = 48

    var body: some View {
        let frame = sheet.frame.value
        let grid = CGRect(x: 0, y: Self.row, width: sheet.frame.target.width,
                          height: sheet.frame.target.height - Self.row)
        let hasKeyboard = float.hasKeyboard && !sheet.isLeaving
        // A float that goes back into a tab that's hiding shows there at once, so its leaving sheet is empty.
        let showsSplit = !sheet.isLeaving || split.isClosed
        let shape = RoundedRectangle(cornerRadius: FloatMotion.cornerRadius, style: .continuous)
        ZStack(alignment: .topLeading) {
            WindowMaterial()
            EmptyCanvas(isFocused: hasKeyboard, covers: false)
                .mask { Hole(showsSplit ? grid : .zero).fill(style: FillStyle(eoFill: true)) }
                .onTapGesture { takeKeyboard() }
            if showsSplit {
                SplitView(tab: float.tab, split: split, isActive: true, controller: controller)
                    .frame(width: grid.width, height: grid.height)
                    .overlay {
                        if sheet.ink.value < 1 { EmptyCanvas(isFocused: hasKeyboard).opacity(1 - sheet.ink.value) }
                    }
                    .padding(.top, grid.minY)
            }
            row(width: frame.width, hasKeyboard: hasKeyboard)
            if !sheet.isLeaving, [handles.hovered, handles.flashed, handles.held].contains(split.id) {
                let isGrip = handles.opened != split.id
                let handle = Self.handle(in: frame.width, isGrip: isGrip)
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
        .clipShape(shape)
        .overlay { rim(shape).opacity(sheet.chrome.value) }
        .background { shadow(shape, in: frame.size).opacity(sheet.chrome.value) }
        .onContinuousHover(coordinateSpace: .local) { phase in
            guard case .active(let point) = phase, controller.move == nil, !sheet.isLeaving else {
                return handles.pointer(reaching: nil, onHandle: false)
            }
            let handle = Self.handle(in: frame.width, isGrip: handles.opened != split.id)
            handles.pointer(reaching: split.id, onHandle: handle.contains(point), isFocused: float.hasKeyboard)
        }
        .compositingGroup()
        .opacity(sheet.opacity.value)
        .padding(.leading, frame.minX)
        .padding(.top, frame.minY)
        .allowsHitTesting(!sheet.isLeaving)
    }

    /// The row across the top: the float's tab as the strip draws it, 12 pt in so its icon lines up with the text, its
    /// title fading out before the grip.
    private func row(width: CGFloat, hasKeyboard: Bool) -> some View {
        TabLabel(tab: float.tab, isPinned: false, isSelected: hasKeyboard, showsClose: false)
            .frame(maxWidth: max(0, width / 2 - SplitHandle.grip.width / 2 - 3 - 4), alignment: .leading)
            .padding(.leading, 3)
            .frame(width: width, height: Self.row, alignment: .leading)
            .contentShape(Rectangle())
            .onTapGesture { takeKeyboard() }
            .opacity(sheet.chrome.value)
    }

    /// Where the float's grip or handle is: at the row's center, 5 pt from its top.
    private static func handle(in width: CGFloat, isGrip: Bool) -> CGRect {
        let size = isGrip ? SplitHandle.grip
            : CGSize(width: SplitHandle.width(of: Split.Action.floated.count), height: SplitHandle.height)
        return CGRect(x: width / 2 - size.width / 2, y: 5, width: size.width, height: size.height)
    }

    /// A press on the grip grows it into the handle, whose buttons wait for a fresh click, as a split's do.
    private var handling: some Gesture {
        DragGesture(minimumDistance: 0, coordinateSpace: .local)
            .onEnded { drag in
                guard handles.opened == split.id else { return handles.open(split.id) }
                guard (NSApp.currentEvent?.clickCount ?? 1) < 2 else { return }
                let actions = Split.Action.floated
                guard let index = SplitHandle.button(at: drag.startLocation, in: actions),
                      SplitHandle.button(at: drag.location, in: actions) == index else { return }
                actions[index].perform(on: split, in: float.tab, controller: controller)
            }
    }

    private func takeKeyboard() {
        if !float.hasKeyboard { float.hasKeyboard = true }
    }

    /// The window's rim: in Dark a light line just inside the sheet's edge and a dark outline just outside it, and in
    /// Light the outline alone.
    @ViewBuilder private func rim(_ shape: RoundedRectangle) -> some View {
        if scheme == .dark {
            ZStack {
                shape.strokeBorder(Color.white.opacity(0.1), lineWidth: 1)
                shape.inset(by: -0.3).stroke(Color.black.opacity(0.95), lineWidth: 0.6)
            }
        } else {
            shape.inset(by: -0.35).stroke(Color.black.opacity(0.3), lineWidth: 0.7)
        }
    }

    /// The small window's shadow, drawn only around the sheet, so nothing dark shows through the sheet as it fades.
    private func shadow(_ shape: RoundedRectangle, in size: CGSize) -> some View {
        shape.fill(.black)
            .shadow(color: .black.opacity(0.25), radius: 16, y: 8)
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
