import AppKit
import SwiftUI

/// A split's handle, a capsule of glass at its top center with the split's buttons, which a drag moves the split by. Its
/// buttons act on its own split. It waits as a grip with an ellipsis, out of the way of what the split shows, until it
/// grows into the buttons.
struct SplitHandle: View {
    let split: Split
    let tab: Tab
    let controller: WindowController
    /// What the split offers, and which split's handle shows, its tab's or the float's.
    let actions: [Split.Action]
    let handles: Handles
    /// Where it is in the view around it, as ``frame(atTopOf:offering:)`` has it.
    let frame: CGRect
    /// The button under the pointer, which shows a faint circle.
    @State private var hovered: Int?
    /// Whether Option is down, which turns the split buttons to the other kind.
    @State private var flipsKind = false
    /// Whether a drag on the handle is under way, which goes back to false when it ends or is cancelled.
    @GestureState private var isMoving = false
    /// What opens the menu of both kinds once a press holds still on a split button, and how many times that menu has
    /// opened. The menu takes the rest of the press, release included, so once it closes the handle takes a new
    /// identity, which ends the press's gesture, and the next press starts afresh.
    @State private var holding: Task<Void, Never>?
    @State private var menusShown = 0
    @Environment(\.colorScheme) private var scheme

    static let height: CGFloat = 28
    static let grip = CGSize(width: 40, height: 18)
    /// Each button's width, as tall as the handle, and the circle under the pointer.
    private static let button: CGFloat = 26
    private static let circle: CGFloat = 22
    /// The glass before the first button and after the last, which centers each end's circle on the capsule's end.
    private static let end = height / 2 - button / 2
    /// The room the hairline before Maximize, Float or Close takes.
    private static let hairline: CGFloat = 13

    /// How wide a handle with `count` buttons is.
    private static func width(of count: Int) -> CGFloat { CGFloat(count) * button + hairline + 2 * end }

    /// Where a split's handle is at the top center of `canvas`, the part of its canvas below the strip or the float's
    /// sheet, clear of what a program or a site keeps in its corners. It's the grip until it's open with the `actions` it
    /// offers, with the same top.
    static func frame(atTopOf canvas: CGRect, offering actions: [Split.Action]? = nil) -> CGRect {
        let size = actions.map { CGSize(width: width(of: $0.count), height: height) } ?? grip
        return CGRect(origin: CGPoint(x: canvas.midX - size.width / 2, y: canvas.minY + 5), size: size)
    }

    /// Where the other kind's badge sits from the middle of a split button's glyph, over its bottom trailing corner.
    private static let badge = CGSize(width: 6, height: 4.5)

    /// How many of `actions` come before the hairline: the split buttons, or Put Back.
    private static func hairline(in actions: [Split.Action]) -> Int { actions.prefix { $0.isSplit || $0 == .putBack }.count }

    /// Which of the actions a point in the handle is on, or nil on the hairline or off the handle. Each end's glass
    /// belongs to the button beside it.
    private func button(at point: CGPoint) -> Int? {
        guard CGRect(origin: .zero, size: frame.size).contains(point) else { return nil }
        let x = point.x - Self.end, before = Self.hairline(in: actions)
        if x < CGFloat(before) * Self.button { return max(0, Int(x / Self.button)) }
        let rest = x - CGFloat(before) * Self.button - Self.hairline
        guard rest >= 0 else { return nil }
        return min(actions.count - 1, before + Int(rest / Self.button))
    }

    /// How the ellipsis and the buttons cross-fade as the grip grows or shrinks, in the first part of Grow, so the
    /// buttons land as the glass does.
    private static let fade = AnyTransition.opacity.animation(.easeInOut(duration: 0.12))

    var body: some View {
        let isGrip = handles.opened != split.id
        // Both hang from the top, so the grip grows downward from under the strip.
        ZStack(alignment: .top) {
            glass(isGrip: isGrip)
                .transition(.opacity)
                // With Reduce Motion the grip and the handle are two views, so one fades into the other rather than
                // growing.
                .id(Motion.reducesMotion && isGrip)
        }
        .frame(width: frame.width, height: frame.height, alignment: .top)
        .gesture(handling)
        .id(menusShown)
        // One in hand is the chip.
        .opacity(handles.held == split.id ? 0 : 1)
        .position(x: frame.midX, y: frame.midY)
        // A drag that ends without a drop, as when the handle goes, puts the split back.
        .onChange(of: isMoving) { _, isMoving in if !isMoving { letGo() } }
        .onDisappear {
            holding?.cancel()
            letGo()
        }
    }

    private func glass(isGrip: Bool) -> some View {
        ZStack(alignment: .top) {
            if isGrip {
                Image(systemName: "ellipsis")
                    .font(.system(size: 11, weight: .bold))
                    .foregroundStyle(.primary.opacity(0.7))
                    .frame(width: Self.grip.width, height: Self.grip.height)
                    .accessibilityHidden(true)
                    .transition(Self.fade)
            } else {
                buttons
                    .transition(Self.fade)
            }
        }
        .frame(width: frame.width, height: frame.height, alignment: .top)
        .clipShape(Capsule())
        .contentShape(Capsule())
        .onContinuousHover(coordinateSpace: .local) { phase in
            guard case .active(let point) = phase else { return hovered = nil }
            // The handle takes the pointer from the splits under it, so it tells their motion the pointer's on it,
            // which keeps it and grows the grip.
            if controller.move == nil { handles.pointer(reaching: split.id, onHandle: true) }
            guard !isGrip else { return }
            let index = button(at: point)
            if index != hovered { hovered = index }
        }
        .surface(Capsule())
        // Glass this small barely blurs, so the terminal's text would read through it, and a material under it
        // frosts it as the lists under the strip are.
        .background(.regularMaterial, in: Capsule())
        .shadow(color: .black.opacity(0.14), radius: 6, y: 2)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Split")
    }

    private var buttons: some View {
        HStack(spacing: 0) {
            ForEach(Array(actions.enumerated()), id: \.offset) { index, action in
                if index == Self.hairline(in: actions) {
                    Rectangle().fill(Hairline.ink).frame(width: 1, height: 14)
                        .frame(width: Self.hairline)
                }
                let offered = flipsKind ? action.opening(split.kind.other) : action
                glyph(action, badge: offered == action ? nil : offered.symbol)
                    .frame(width: Self.button, height: Self.height)
                    .background {
                        if hovered == index {
                            Circle().fill(.primary.opacity(scheme == .dark ? 0.16 : 0.09))
                                .frame(width: Self.circle, height: Self.circle)
                        }
                    }
                    .help(offered.title)
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel(offered.title)
                    .accessibilityAddTraits(.isButton)
                    .accessibilityAction { offered.perform(on: split, controller: controller) }
            }
        }
        .padding(.horizontal, Self.end)
        .frame(width: Self.width(of: actions.count), height: Self.height)
        .onModifierKeysChanged(mask: .option) { _, keys in
            withAnimation(Motion.reducesMotion ? .easeInOut(duration: 0.12) : .default) {
                flipsKind = keys.contains(.option)
            }
        }
    }

    /// A button's symbol. A split button wears the other kind's `badge` at its bottom trailing corner, cut out of the
    /// glyph by a ring, so its direction still shows. It comes in with the system's Appear and goes with Disappear,
    /// or cross-fades with Reduce Motion.
    private func glyph(_ action: Split.Action, badge: String?) -> some View {
        let size: CGFloat = badge == Symbol.page ? 7.5 : 7
        let transition = Motion.reducesMotion ? AnyTransition.opacity : AnyTransition(.symbolEffect(.appear))
        return ZStack {
            Image(systemName: action.symbol)
                .font(.system(size: [.maximize, .restore, .close].contains(action) ? 10.5 : 11.5, weight: .medium))
                .mask { Cutout(diameter: badge == nil ? 0 : size + 3, center: Self.badge).fill(style: .init(eoFill: true)) }
            if let badge {
                Image(systemName: badge)
                    .font(.system(size: size, weight: .semibold))
                    .offset(Self.badge)
                    .transition(transition)
            }
        }
        .foregroundStyle(.primary.opacity(0.85))
    }

    // MARK: Pressing it

    /// A press on the handle, which focuses its split. Once it has moved 4 pt it takes the split in hand as the chip,
    /// or the whole tab when the split is its only one, and lands it where the pointer lets it go. One that doesn't
    /// move is a click on the button it's on.
    private var handling: some Gesture {
        DragGesture(minimumDistance: 0, coordinateSpace: .local)
            .updating($isMoving) { drag, isMoving, _ in if drag.travels { isMoving = true } }
            .onChanged { drag in
                if tab.focus != split.id { tab.focus = split.id }
                if holding == nil, controller.move == nil, handles.opened == split.id,
                   let index = button(at: drag.startLocation), actions[index].isSplit {
                    holding = Task { await showKinds(under: index) }
                }
                guard drag.travels else { return }
                if controller.move == nil { controller.move = Move(split, of: tab, from: controller) }
                controller.move?.drag(to: NSEvent.mouseLocation)
            }
            .onEnded { drag in
                holding?.cancel()
                holding = nil
                if drag.travels {
                    guard let move = controller.move, move.split === split else { return }
                    controller.move = nil
                    return move.end()
                }
                // A click on the grip grows it, and the buttons wait for a fresh click, so a double click on the grip
                // never lands on one.
                guard handles.opened == split.id else { return handles.open(split.id) }
                guard (NSApp.currentEvent?.clickCount ?? 1) < 2, let index = button(at: drag.startLocation),
                      button(at: drag.location) == index else { return }
                let isOther = NSApp.currentEvent?.modifierFlags.contains(.option) == true
                let action = isOther ? actions[index].opening(split.kind.other) : actions[index]
                action.perform(on: split, controller: controller)
            }
    }

    /// Puts back a split the handle still holds once its drag has gone, as when the handle goes.
    private func letGo() {
        guard let move = controller.move, move.split === split else { return }
        controller.move = nil
        move.cancel()
    }

    /// How long a press holds still on a split button before it opens the menu of both kinds, as a system
    /// click-and-hold waits, longer than any click.
    private static let hold = 0.5

    /// Once a press has held still on a split button, opens a menu under it with both kinds, the split's own first,
    /// which takes the rest of the press as a system menu does, so letting go on a kind splits that way. The handle
    /// stays open while the menu is, and closes with it unless the pointer is back on it with nothing picked.
    private func showKinds(under index: Int) async {
        try? await Task.sleep(for: .seconds(Self.hold))
        guard !Task.isCancelled else { return }
        holding = nil
        // A press can end, or lose its handle as you type, scroll or change tabs, without its gesture hearing of it, so
        // the menu opens only for a press still down and still, on an open handle on screen.
        guard NSEvent.pressedMouseButtons & 1 == 1, controller.move == nil, tab.isSelected, handles.opened == split.id,
              let view = controller.window?.contentView else { return }
        let menu = NSMenu()
        for kind in [split.kind, split.kind.other] {
            menu.addItem(MenuItem(kind.title, kind.symbol) {
                actions[index].opening(kind).perform(on: split, controller: controller)
            })
        }
        handles.isShowingKinds = true
        // The menu hangs 4 pt below the handle, and a menu draws its top edge 4 pt above the point it opens at.
        let corner = CGPoint(x: frame.minX + Self.end + CGFloat(index) * Self.button, y: frame.maxY + 8)
        let picked = menu.popUp(positioning: nil, at: corner, in: view)
        let pointer = view.convert(view.window?.mouseLocationOutsideOfEventStream ?? .zero, from: nil)
        handles.kindsClosed(picked: picked, onHandle: frame.contains(pointer))
        menusShown += 1
    }
}

extension DragGesture.Value {
    /// Whether a press has traveled far enough to pick up what it's on, rather than click it.
    var travels: Bool { hypot(translation.width, translation.height) >= 4 }
}

/// A rectangle with a circle `diameter` wide cut out of it at `center` from its middle, which masks a split button's
/// glyph around its badge. The circle grows from nothing as the badge comes.
private struct Cutout: Shape {
    var diameter: CGFloat
    let center: CGSize

    var animatableData: CGFloat {
        get { diameter }
        set { diameter = newValue }
    }

    func path(in rect: CGRect) -> Path {
        var path = Path(rect.insetBy(dx: -diameter, dy: -diameter))
        path.addEllipse(in: CGRect(x: rect.midX + center.width - diameter / 2, y: rect.midY + center.height - diameter / 2,
                                   width: diameter, height: diameter))
        return path
    }
}

/// Which of a tab's splits shows its handle, and whether it shows as its grip or has grown into its buttons.
///
/// One shows for the split the pointer is in, for a moment as the chip flies back into it, and under its menu of both
/// kinds. It never comes in under a moving pointer, so a click meant for the terminal can't land on one of its buttons.
@MainActor @Observable final class Handles {
    /// The split whose handle a drag holds as the chip, which shows no handle until it's let go. Lifting it ends the
    /// handle's hover, since no hover comes while the pointer drags, so after the drop the handle shows only as the chip
    /// flies back into it, and the pointer's next reach for it starts afresh.
    var held: UUID? {
        didSet {
            guard held != nil else { return }
            resting?.cancel()
            resting = nil
            reaching = nil
            hovered = nil
            opened = nil
        }
    }
    /// The split whose handle shows because the pointer reaches for it.
    private(set) var hovered: UUID?
    /// The split whose grip has grown into its handle, until the pointer leaves the handle or the handle goes.
    private(set) var opened: UUID?
    /// The split the pointer has been reaching for since it came into its reach, whose handle shows once it has
    /// stayed a moment.
    @ObservationIgnored private var reaching: UUID?
    /// Whether the pointer is on the hovered split's handle, where a press acts on it rather than the terminal.
    @ObservationIgnored private(set) var isOnHandle = false
    /// What shows or hides the handle once the pointer rests, which a move of the pointer starts again.
    @ObservationIgnored private var resting: Task<Void, Never>?
    /// What hides the focused split's handle once the pointer rests in it, which a move of the pointer starts again.
    @ObservationIgnored private var idling: Task<Void, Never>?
    /// The split whose handle shows for a moment as the chip flies back into it.
    private(set) var flashed: UUID?
    @ObservationIgnored private var flashing: Task<Void, Never>?
    /// Whether a handle's menu of both kinds is open, which keeps the handle open under it, though the pointer has left
    /// its glass, until the menu closes.
    @ObservationIgnored var isShowingKinds = false

    /// Whether a split's handle is in its view, as it shows or stands in hand as the chip, where it stays so its drag goes
    /// on. A hidden one costs nothing.
    func shows(_ split: UUID) -> Bool { [hovered, flashed, held].contains(split) }

    /// How long the pointer stays in a split before its handle shows, so sweeping across splits on the way to a tab
    /// shows nothing, how long it rests where the handle would be before the handle comes in under it, and how long it
    /// rests in the focused split before the handle goes, out of the way of what you type.
    static let dwell = 0.1, rest = 0.15, idle = 0.5

    /// Follows the pointer as it moves over the tab: in `split`, which reaches for its handle, whether it's `onHandle`
    /// and whether the split `isFocused`, or nil elsewhere. The handle shows once the pointer has stayed in the split
    /// 0.1 s, and stays until the pointer leaves it, or in the focused split until the pointer rests off the handle
    /// 0.5 s. It never appears under the pointer, so a pointer on its place gets it only once it rests there 0.15 s,
    /// and a click meant for the terminal can't land on a button. The handle shows as its grip, which grows into the
    /// buttons as soon as the pointer reaches it and shrinks back as soon as the pointer leaves the handle.
    func pointer(reaching split: UUID?, onHandle: Bool, isFocused: Bool = false) {
        guard !isShowingKinds else { return }
        isOnHandle = split != nil && onHandle
        idling?.cancel()
        if split != nil, isFocused, !onHandle {
            idling = Task { [weak self] in
                try? await Task.sleep(for: .seconds(Self.idle))
                guard !Task.isCancelled else { return }
                self?.hide(pressing: false)
            }
        }
        if opened != nil, opened != split || !onHandle { open(nil) }
        guard let split else {
            resting?.cancel()
            reaching = nil
            return show(nil)
        }
        if hovered == split {
            resting?.cancel()
            if onHandle { open(split) }
            return
        }
        if hovered != nil { show(nil) }
        if onHandle {
            reaching = nil
            resting?.cancel()
            wait(Self.rest) { $0.show(split) }
        } else if reaching != split {
            reaching = split
            resting?.cancel()
            wait(Self.dwell) { handles in
                if !handles.isOnHandle { handles.show(split) }
            }
        }
    }

    /// Hides the handle as a person types or scrolls, or presses anywhere but on it to select, drag a divider or
    /// click, until the pointer moves again.
    func hide(pressing: Bool) {
        guard !isShowingKinds, hovered != nil || resting != nil, !(pressing && isOnHandle && hovered != nil) else { return }
        resting?.cancel()
        resting = nil
        reaching = nil
        show(nil)
    }

    /// Fades the handle of `split` in over 0.1 s with ease in, so a pointer crossing on its way shows nothing, or the
    /// shown one out over 0.15 s. It comes back as its grip.
    private func show(_ split: UUID?) {
        guard hovered != split else { return }
        withAnimation(split == nil ? .easeOut(duration: 0.15) : .easeIn(duration: 0.1)) {
            hovered = split
            opened = nil
        }
    }

    /// Grows the grip of `split` into its handle on Grow, or shrinks the grown one back for nil. With Reduce Motion
    /// one fades into the other.
    func open(_ split: UUID?) {
        guard opened != split else { return }
        withAnimation(.spring(Motion.grow.orFade)) { opened = split }
    }

    private func wait(_ seconds: Double, then act: @escaping @MainActor (Handles) -> Void) {
        resting = Task { [weak self] in
            try? await Task.sleep(for: .seconds(seconds))
            guard !Task.isCancelled, let self else { return }
            act(self)
        }
    }

    /// Shows a split's handle for 1 s as the chip flies back into it, then fades it over 0.25 s.
    func flash(_ id: UUID) {
        flashing?.cancel()
        withAnimation(.easeIn(duration: 0.1)) { flashed = id }
        flashing = Task { [weak self] in
            try? await Task.sleep(for: .seconds(1))
            guard !Task.isCancelled else { return }
            withAnimation(.easeOut(duration: 0.25)) { self?.flashed = nil }
        }
    }

    /// Lets the handle go with its menu of both kinds once the menu closes, unless nothing was `picked` and the pointer
    /// is back `onHandle`, since the pointer may not move again to let it go.
    func kindsClosed(picked: Bool, onHandle: Bool) {
        isShowingKinds = false
        if picked || !onHandle { hide(pressing: false) }
    }
}
