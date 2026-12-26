import AppKit
import SwiftUI
import Thrush
import WebKit

/// A tab's splits in one flat stack keyed by split, each placed where its motion has it, so any change to the tree
/// moves splits and none of them leaves the hierarchy as it moves.
package struct SplitsView: View {
    let tab: Tab
    /// Whether the tab shows. A hidden tab's terminals stay attached and draw nothing.
    let isActive: Bool
    let controller: WindowController

    package static let spacing: CGFloat = 1
    /// How near an even division a divider holds there.
    package static let snap: CGFloat = 8

    /// The least width or height a divider leaves a split, which is 20 columns or 4 rows of the default font with the
    /// grid's padding. A split along the top keeps its rows below the strip.
    package static func minimum(on axis: SplitTree.Axis) -> CGFloat {
        switch axis {
        case .horizontal: ceil(20 * defaultCell.width) + TerminalSettings.gridPadding.width
        case .vertical: 4 * defaultCell.height + TerminalSettings.gridPadding.height
        }
    }

    /// The default font's cell where its rows are tallest, on a screen of one pixel to a point.
    private static let defaultCell = TerminalSettings.cell(family: nil, size: 13, scale: 1)

    /// Whether a drag on a split's handle is under way, which goes back to false when a drag ends or is cancelled.
    @GestureState private var isMoving = false
    /// What opens the menu of both kinds once a press holds still on a split button, and how many times that menu has
    /// opened. The menu takes the rest of the press, release included, so once it closes the handles take a new
    /// identity, which ends the press's gesture, and the next press starts afresh.
    @State private var holding: Task<Void, Never>?
    @State private var menusShown = 0
    /// The dividers a person is dragging by a divider or a corner.
    @State private var resize: Resize?
    /// Whether a drag on a divider or corner is under way, which goes back to false when a drag ends or is cancelled.
    @GestureState private var isResizing = false
    /// Where the splits and dividers are and where they're going. The window keeps it, since a view that made its own
    /// would differ from the last one each time the window builds its tabs, and every hidden tab would run its body.
    private var motion: SplitsMotion { controller.motion(of: tab) }
    private var handles: Handles { motion.handles }
    /// What each split's handle offers.
    private var offered: [Split.Action] { Split.Action.offered(in: tab, of: controller.model) }

    package var body: some View {
        GeometryReader { proxy in
            let bounds = CGRect(origin: .zero, size: proxy.size)
            let frames = tab.tree.frames(in: bounds, spacing: Self.spacing)
            let many = tab.splits.count > 1
            let _ = motion.follow(tab, in: bounds, animated: isActive && !tab.isResizing)
            ZStack(alignment: .topLeading) {
                ForEach(motion.canvases) { canvas in
                    // A new or moved split's grid holds its final size while its divider uncovers it, and a closing
                    // split or the empty canvas a moved one leaves keeps its place while its neighbors' dividers cross
                    // it, so each shows only part of where it lies. One flying in from the float carries its grid.
                    let shown = canvas.isClosing ? motion.uncovered(canvas) : canvas.frame.value
                    let place = canvas.flies ? Self.flying(canvas.grid ?? shown, at: shown)
                        : canvas.grid ?? canvas.frame.value
                    // A canvas clips to where it shows, so a split's views lie in its own frame, where the window
                    // looks for the view that takes its keyboard. A top split's reaches up under the strip, and its
                    // terminal insets its grid by as much. SwiftUI gives a terminal only as much of the strip as its
                    // clip covers, so a canvas whose top lies under the strip clips from the window's top, and the grid
                    // starts right under the strip in every frame of a motion that carries the canvas up under it.
                    let top = shown.minY <= StripMotion.height && place.minY >= shown.minY ? bounds.minY : shown.minY
                    let isMaximized = tab.isMaximized && canvas.id == tab.focus && !canvas.isClosing
                    // The split a canvas leaves as it floats shows in the float instead.
                    let isFloated = canvas.isClosing && canvas.split != nil
                        && controller.model.float?.split === canvas.split
                    Group {
                        if let split = canvas.split, !isFloated {
                            SplitView(tab: tab, split: split, isActive: isActive, controller: controller)
                        } else {
                            // The place a moved split leaves lies over the window's material, so it draws only the
                            // theme's background, as an empty terminal does.
                            EmptyCanvas(covers: false)
                        }
                    }
                        .frame(width: place.width, height: place.height)
                        // What the maximized split covers isn't drawn through its glass.
                        .background { if motion.covering == canvas.id { WindowMaterial() } }
                        .overlay {
                            if canvas.isClosing, canvas.split != nil, !isFloated {
                                EmptyCanvas().opacity(1 - canvas.ink.value)
                            }
                        }
                        .padding(.leading, place.minX - shown.minX)
                        .padding(.top, place.minY - top)
                        .frame(width: shown.width, height: shown.maxY - top, alignment: .topLeading)
                        .background(alignment: .topLeading) {
                            // The canvas around a flying grid.
                            if canvas.flies {
                                EmptyCanvas(isFocused: tab.focus == canvas.id)
                                    .mask {
                                        Hole(place.offsetBy(dx: -shown.minX, dy: -shown.minY))
                                            .fill(style: FillStyle(eoFill: true))
                                    }
                                    .frame(width: shown.width, height: shown.height)
                                    .offset(y: shown.minY - top)
                            }
                        }
                        .clipped()
                        .padding(.leading, shown.minX)
                        .padding(.top, top)
                        // A maximized split's neighbors keep drawing under it, so they're current when it's restored.
                        .allowsHitTesting(!canvas.isClosing && (!tab.isMaximized || isMaximized))
                        .zIndex(motion.covering == canvas.id ? 2 : canvas.isClosing ? -1 : 0)
                }
                ForEach(motion.dividers.sorted { $0.value.target.minX + $0.value.target.minY
                    < $1.value.target.minX + $1.value.target.minY }, id: \.key) { divider, rect in
                    let line = rect.value, joins = frames.joins(divider)
                    let sides = (before: frames.split(beside: divider, toward: divider.axis.leading),
                                 after: frames.split(beside: divider, toward: divider.axis.trailing))
                    DividerView(divider: divider, line: line, joins: joins,
                                  isLit: motion.lit.contains(divider) || resize?.dividers.contains(divider) == true,
                                  isSnapped: resize?.snapped.contains(divider) == true,
                                  sides: isActive ? (sides.before.flatMap { tab.splits[$0] },
                                                     sides.after.flatMap { tab.splits[$0] }) : (nil, nil),
                                  tab: tab, controller: controller)
                        .onTapGesture(count: 2) { tab.even(divider) }
                        .gesture(resizing([divider], in: bounds))
                        .position(x: line.midX, y: line.midY)
                        .zIndex(1)
                        .allowsHitTesting(!tab.isMaximized)
                        // A maximized split covers its tab's dividers.
                        .accessibilityHidden(tab.isMaximized)
                    // Past an end that stops short, where the line doesn't run, the terminals beside it meet as a single
                    // canvas would, so the point between them takes the background of the one before. It comes in as
                    // the line fades, so the glass and the line fade out together.
                    let fills = fills(of: divider, at: line)
                    ForEach(fills.indices, id: \.self) { index in
                        let fill = fills[index]
                        EmptyCanvas(isFocused: fill.split == tab.focus, covers: false)
                            .frame(width: fill.frame.width, height: fill.frame.height)
                            .mask(DividerView.strength(along: fill.along, of: divider.isColumn ? line.height : line.width,
                                                         isColumn: divider.isColumn, joins: joins, inverted: true))
                            .position(x: fill.frame.midX, y: fill.frame.midY)
                            .allowsHitTesting(false)
                    }
                }
                // A closing split's divider rides the edge of the neighbor taking its room, as Split's line travels in.
                ForEach(motion.closingDividers, id: \.divider) { closing in
                    let line = motion.frame(of: closing)
                    DividerView(divider: closing.divider, line: line, joins: closing.joins, tab: tab,
                                  controller: controller)
                        .opacity(motion.strength(of: closing))
                        .position(x: line.midX, y: line.midY)
                        .zIndex(1)
                        .allowsHitTesting(false)
                        .accessibilityHidden(true)
                }
                ForEach(frames.corners.sorted { $0.value.x + $0.value.y < $1.value.x + $1.value.y }, id: \.key.id) {
                    corner, point in
                    CornerView()
                        .onTapGesture(count: 2) { for divider in corner.dividers { tab.even(divider) } }
                        .gesture(resizing(corner.dividers, in: bounds))
                        .position(point)
                        .zIndex(1.2)
                        .allowsHitTesting(!tab.isMaximized)
                        // VoiceOver steps the dividers that meet here one at a time.
                        .accessibilityHidden(true)
                }
                // Only a shown handle is in the stack, so a hidden one costs nothing, and one in hand stays so its
                // drag goes on.
                ForEach(motion.canvases.filter { canvas in
                    !canvas.isClosing && [handles.hovered, handles.flashed, handles.held].contains(canvas.id)
                }) { canvas in
                    if let split = canvas.split {
                        let frame = Self.belowStrip(canvas.frame.value)
                        let isGrip = handles.opened != split.id
                        let actions = offered
                        let handle = Self.handle(on: canvas.frame.value, offering: isGrip ? nil : actions)
                        SplitHandle(tab: tab, split: split, controller: controller, actions: actions,
                                    handles: handles, isGrip: isGrip)
                            .gesture(handling(split))
                            .id(menusShown)
                            .position(x: handle.midX, y: handle.midY)
                            // The handle rides its canvas, so a new split's divider uncovers it with the split.
                            .mask(alignment: .topLeading) {
                                Rectangle().frame(width: frame.width, height: frame.height)
                                    .offset(x: frame.minX, y: frame.minY)
                            }
                            // One in hand is the chip.
                            .opacity(handles.held == split.id ? 0 : 1)
                            .zIndex(2.5)
                            .transition(.opacity)
                            // With Reduce Motion the grip and the handle are two views, so one fades into the other
                            // rather than growing.
                            .id(Motion.reducesMotion && isGrip)
                    }
                }
                Slab(motion: motion, tab: tab)
                    .zIndex(3)
                    .allowsHitTesting(false)
            }
            .frame(width: proxy.size.width, height: proxy.size.height, alignment: .topLeading)
            // A divider lights under the pointer, and a split's handle shows as the pointer moves in it. A divider
            // being dragged keeps its light, and nothing else lights mid-drag.
            .onContinuousHover(coordinateSpace: .local) { phase in
                guard !isResizing else { return }
                guard case .active(let point) = phase, controller.move == nil,
                      !controller.floatMotion.covers(point) else {
                    handles.pointer(reaching: nil, onHandle: false)
                    return light([])
                }
                let reach = handle(near: point)
                if reach?.isOn == true, handles.hovered == reach?.split {
                    handles.pointer(reaching: reach?.split, onHandle: true)
                    return light([])
                }
                let lit = many && !tab.isMaximized ? Self.dividers(at: point, in: frames) : []
                handles.pointer(reaching: lit.isEmpty ? reach?.split : nil, onHandle: reach?.isOn ?? false,
                               isFocused: reach?.split == tab.focus)
                light(lit)
            }
            .onAppear { motion.attach(to: controller.window?.contentView) }
            .onDisappear {
                letGo()
                motion.attach(to: nil)
                controller.release(motionOf: tab)
            }
            .onChange(of: isResizing) { _, isResizing in
                guard !isResizing else { return }
                resize = nil
                tab.isResizing = false
            }
            .onChange(of: isActive) { _, isActive in
                // A split can't be carried out of a tab that's no longer showing, so it goes back, and nothing can drop
                // into one.
                guard !isActive else { return }
                motion.hideSlab()
                if let move = controller.move, move.tab === tab, move.split != nil { move.cancel() }
            }
            .onChange(of: isMoving) { _, isMoving in
                // A drag that ends without a drop, as when its handle goes, puts the split back.
                if !isMoving { letGo() }
            }
        }
    }

    // MARK: Showing a split's handle

    /// The split a pointer is in below the strip, which reaches for its handle, and whether it's on the handle's own
    /// glass. A maximized split covers the others.
    private func handle(near point: CGPoint) -> (split: UUID, isOn: Bool)? {
        motion.canvases.lazy.compactMap { canvas -> (split: UUID, isOn: Bool)? in
            guard !canvas.isClosing, canvas.split != nil, !tab.isMaximized || canvas.id == tab.focus,
                  Self.belowStrip(canvas.frame.value).contains(point) else { return nil }
            let handle = Self.handle(on: canvas.frame.value, offering: handles.opened == canvas.id ? offered : nil)
            return (canvas.id, handle.contains(point))
        }.first
    }

    /// The dividers a pointer lights: every divider that meets at the square it's on, since a drag there moves them
    /// all, or the one whose reach it's in.
    static func dividers(at point: CGPoint, in frames: SplitTree.Frames) -> Set<SplitTree.Divider> {
        let square = CornerView.size / 2, reach = DividerView.reach / 2
        if let corner = frames.corners.first(where: { abs($0.value.x - point.x) <= square
            && abs($0.value.y - point.y) <= square }) {
            return Set(corner.key.dividers)
        }
        return Set(frames.dividers.filter { divider, frame in
            let line = belowStrip(frame)
            return divider.isColumn
                ? abs(line.midX - point.x) <= reach && (line.minY...line.maxY).contains(point.y)
                : abs(line.midY - point.y) <= reach && (line.minX...line.maxX).contains(point.x)
        }.keys)
    }

    /// Fades in the dividers the pointer reaches over 0.1 s, and those it left out over 0.15 s.
    private func light(_ dividers: Set<SplitTree.Divider>) {
        if motion.lit != dividers {
            withAnimation(dividers.isEmpty ? .easeOut(duration: 0.15) : .easeIn(duration: 0.1)) { motion.lit = dividers }
        }
    }

    // MARK: Resizing splits

    /// Dividers being dragged, the tree they started from, and which of them hold at an even division.
    private struct Resize: Equatable {
        let dividers: [SplitTree.Divider]
        let start: SplitTree
        var snapped: Set<SplitTree.Divider> = []
    }

    /// Moves dividers with the pointer, each along its own axis and holding near an even division on its own, unless ⌘
    /// is down. The dividers are the ones under the pointer when the drag began, however the corners change under it.
    private func resizing(_ dividers: [SplitTree.Divider], in bounds: CGRect) -> some Gesture {
        DragGesture(minimumDistance: 1, coordinateSpace: .global)
            .updating($isResizing) { _, isResizing, _ in isResizing = true }
            .onChanged { drag in
                var held = resize ?? Resize(dividers: dividers, start: tab.tree)
                tab.isResizing = true
                let snap = NSEvent.modifierFlags.contains(.command) ? 0 : Self.snap
                tab.resize(held.dividers, from: held.start, by: drag.translation, in: bounds, snap: snap)
                let snapped = snap > 0 ? Set(held.dividers.filter(tab.tree.halves)) : []
                if !snapped.isSubset(of: held.snapped) {
                    NSHapticFeedbackManager.defaultPerformer.perform(.alignment, performanceTime: .now)
                }
                held.snapped = snapped
                if held != resize { resize = held }
            }
            .onEnded { _ in resize = nil }
    }

    /// How far to move a divider toward `direction`, in the fewest whole points, for `split` to show one column or row
    /// more or less with cells `cell` points in size, as ⌃⌘ and an arrow and VoiceOver move it. It's nil where a split's
    /// least size stops the divider first.
    static func step(_ divider: SplitTree.Divider, toward direction: SplitTree.Direction, resizing split: UUID,
                     cell: CGSize, in tree: SplitTree, bounds: CGRect) -> CGFloat? {
        let sign: CGFloat = direction == .right || direction == .down ? 1 : -1
        func count(_ tree: SplitTree) -> Int? {
            tree.frames(in: bounds, spacing: spacing).splits[split].map { cells(in: $0, on: divider.axis, cell: cell) }
        }
        guard let start = count(tree) else { return nil }
        var last = tree
        for distance in 1...Int(bounds.width + bounds.height) {
            var moved = tree
            moved.move(divider, by: sign * CGFloat(distance), in: bounds, spacing: spacing,
                       minimum: minimum(on: divider.axis), covered: StripMotion.height)
            // A divider that held still has reached a split's least size.
            if moved == last { return nil }
            if count(moved) != start { return sign * CGFloat(distance) }
            last = moved
        }
        return nil
    }

    /// How many columns or rows a terminal shows across a canvas `frame` with cells `cell` points in size, counting
    /// below the strip.
    static func cells(in frame: CGRect, on axis: SplitTree.Axis, cell: CGSize) -> Int {
        switch axis {
        case .horizontal: Int((frame.width - TerminalSettings.gridPadding.width) / cell.width)
        case .vertical: Int((belowStrip(frame).height - TerminalSettings.gridPadding.height) / cell.height)
        }
    }

    // MARK: Moving a split

    /// A press on a split's handle, which focuses the split. Once it has moved 4 pt it takes the split in hand as the
    /// chip, or the whole tab when the split is its only one, and lands it where the pointer lets it go. One that
    /// doesn't move is a click on the button it's on.
    private func handling(_ split: Split) -> some Gesture {
        DragGesture(minimumDistance: 0, coordinateSpace: .local)
            .updating($isMoving) { drag, isMoving, _ in
                if Self.travels(drag) { isMoving = true }
            }
            .onChanged { drag in
                if tab.focus != split.id { tab.focus = split.id }
                if holding == nil, controller.move == nil, handles.opened == split.id {
                    let actions = offered
                    if let index = SplitHandle.button(at: drag.startLocation, in: actions),
                       actions[index].axis != nil {
                        holding = Task { await showKinds(of: split, splitting: actions[index], button: index) }
                    }
                }
                guard Self.travels(drag) else { return }
                if controller.move == nil {
                    controller.move = tab.splits.count > 1 ? Move(split, of: tab, from: controller)
                        : Move(lifting: tab, from: controller)
                }
                controller.move?.drag(to: NSEvent.mouseLocation)
            }
            .onEnded { drag in
                holding?.cancel()
                holding = nil
                guard Self.travels(drag) else {
                    // A click on the grip grows it, and the buttons wait for a fresh click, so a double click on the
                    // grip never lands on one.
                    guard handles.opened == split.id else { return handles.open(split.id) }
                    guard (NSApp.currentEvent?.clickCount ?? 1) < 2 else { return }
                    let actions = offered
                    guard let index = SplitHandle.button(at: drag.startLocation, in: actions),
                          SplitHandle.button(at: drag.location, in: actions) == index else { return }
                    let isOther = NSApp.currentEvent?.modifierFlags.contains(.option) == true
                    return actions[index].perform(on: split, in: tab, controller: controller,
                                                  opening: isOther ? split.kind.other : nil)
                }
                guard let move = controller.move, move.tab === tab, move.split != nil else { return }
                controller.move = nil
                move.end()
            }
    }

    /// How long a press holds still on a split button before it opens the menu of both kinds, as a system
    /// click-and-hold waits, longer than any click.
    static let hold = 0.5

    /// Once a press has held still on a split button, opens a menu under it with both kinds, the split's own first,
    /// which takes the rest of the press as a system menu does, so letting go on a kind splits that way. The handle
    /// stays open while the menu is, and closes with it unless the pointer is back on it with nothing picked.
    private func showKinds(of split: Split, splitting action: Split.Action, button: Int) async {
        try? await Task.sleep(for: .seconds(Self.hold))
        guard !Task.isCancelled else { return }
        holding = nil
        // A press can end, or lose its handle as you type, scroll or change tabs, without its gesture hearing of it, so
        // the menu opens only for a press still down and still, on the open handle of a split on screen.
        guard NSEvent.pressedMouseButtons & 1 == 1, controller.move == nil, tab.isSelected, handles.opened == split.id,
              let canvas = motion.canvases.first(where: { $0.id == split.id }), !canvas.isClosing,
              let view = controller.window?.contentView else { return }
        let menu = NSMenu()
        for kind in [split.kind, split.kind.other] {
            menu.addItem(MenuItem(kind.title, kind.symbol) {
                action.perform(on: split, in: tab, controller: controller, opening: kind)
            })
        }
        let frame = SplitHandle.frame(ofSplitButton: button, in: Self.handle(on: canvas.frame.value, offering: offered))
        handles.isShowingKinds = true
        // The menu hangs 4 pt below the handle, and a menu draws its top edge 4 pt above the point it opens at.
        let picked = menu.popUp(positioning: nil, at: CGPoint(x: frame.minX, y: frame.maxY + 8), in: view)
        let pointer = handle(near: view.convert(view.window?.mouseLocationOutsideOfEventStream ?? .zero, from: nil))
        handles.kindsClosed(picked: picked, onHandle: pointer?.split == split.id && pointer?.isOn == true)
        menusShown += 1
    }

    /// Whether a press on a handle has traveled far enough to pick its split up.
    private static func travels(_ drag: DragGesture.Value) -> Bool {
        hypot(drag.translation.width, drag.translation.height) >= 4
    }

    /// Puts back a split this tab's handle still holds once its drag has gone, as when the handle goes.
    private func letGo() {
        guard let move = controller.move, move.tab === tab, move.split != nil else { return }
        controller.move = nil
        move.cancel()
    }

    /// Where a drop at a point would put the splits `item` arranges, which are a split of the tab or another tab's:
    /// beside the group of splits at the level under the point, on one of its edges, filling `frame`. Another split's
    /// canvas holds the levels, and a level counts only if the drop there would change how the splits are arranged
    /// and would leave no split narrower or shorter than the least a divider leaves it, unless it already was.
    static func drop(for item: SplitTree, at point: CGPoint, in tree: SplitTree,
                     bounds: CGRect) -> (group: Set<UUID>, edge: SplitTree.Direction, frame: CGRect)? {
        // The canvases tile the tab with no gap between them, so crossing a divider never drops the slab.
        let tiles = tree.frames(in: bounds, spacing: 0).splits.filter { !item.contains($0.key) }.mapValues(belowStrip)
        guard let (group, edge) = tree.level(at: point, in: tiles) else { return nil }
        var moved = tree
        moved.move(item, beside: group, at: edge)
        guard !moved.isArranged(like: tree) else { return nil }
        let before = tree.frames(in: bounds, spacing: spacing).splits.mapValues(belowStrip)
        let after = moved.frames(in: bounds, spacing: spacing).splits.mapValues(belowStrip)
        // A split that rounds a point smaller hasn't shrunk, and one from another tab had no size here.
        let shrinks = after.contains { id, frame in
            let old = before[id]?.size ?? CGSize(width: CGFloat.infinity, height: .infinity)
            return frame.width < minimum(on: .horizontal) && frame.width < old.width - 1
                || frame.height < minimum(on: .vertical) && frame.height < old.height - 1
        }
        guard !shrinks else { return nil }
        return (group, edge, item.splits.compactMap { after[$0] }.reduce(CGRect.null) { $0.union($1) })
    }

    /// The point between canvases along a divider, beside each terminal before it, which fills it. `along` is where
    /// each part lies along the divider's line.
    private func fills(of divider: SplitTree.Divider,
                       at line: CGRect) -> [(split: UUID, frame: CGRect, along: ClosedRange<CGFloat>)] {
        let edge = divider.axis.trailing
        return motion.canvases.compactMap { canvas in
            let frame = canvas.frame.value
            guard !canvas.isClosing, tab.splits[canvas.id]?.client != nil, frame.contact(with: line, at: edge) > 0
            else { return nil }
            let fill = line.intersection(divider.isColumn ? frame.insetBy(dx: -2, dy: 0) : frame.insetBy(dx: 0, dy: -2))
            let span = fill.span(along: edge), start = line.span(along: edge).lowerBound
            return (canvas.id, fill, (span.lowerBound - start)...(span.upperBound - start))
        }
    }

    /// Where a split's handle is, centered at the top of its canvas below the strip, clear of what a program or a site
    /// keeps in its corners. It's the grip until it's open with the `actions` it offers, with the same top.
    static func handle(on canvas: CGRect, offering actions: [Split.Action]? = nil) -> CGRect {
        let frame = belowStrip(canvas)
        let size = actions.map { CGSize(width: SplitHandle.width(of: $0.count), height: SplitHandle.height) }
            ?? SplitHandle.grip
        return CGRect(origin: CGPoint(x: frame.midX - size.width / 2, y: frame.minY + 5), size: size)
    }

    /// The part of a canvas or divider below the strip, where it takes the pointer, since it runs on up under the
    /// strip, which keeps the pointer to drag the window.
    static func belowStrip(_ frame: CGRect) -> CGRect {
        guard frame.minY < StripMotion.height else { return frame }
        return CGRect(x: frame.minX, y: StripMotion.height, width: frame.width,
                      height: max(0, frame.maxY - StripMotion.height))
    }

    /// Where a split flying in from the float draws, at the top leading corner of its canvas as `shown`. Its grid keeps
    /// the size it lands at below the strip, which a terminal at the top insets its rows from, so its rows don't
    /// change as it lands.
    static func flying(_ grid: CGRect, at shown: CGRect) -> CGRect {
        let below = belowStrip(grid)
        return CGRect(x: shown.minX, y: max(shown.minY, StripMotion.height), width: below.width, height: below.height)
    }
}

/// A rectangle with a hole, which masks what lies around something drawn in the hole when filled even-odd.
struct Hole: Shape {
    let hole: CGRect
    var cornerRadius: CGFloat = 0

    init(_ hole: CGRect, cornerRadius: CGFloat = 0) {
        self.hole = hole
        self.cornerRadius = cornerRadius
    }

    func path(in rect: CGRect) -> Path {
        var path = Path(rect)
        path.addPath(RoundedRectangle(cornerRadius: cornerRadius, style: .continuous).path(in: hole))
        return path
    }
}
