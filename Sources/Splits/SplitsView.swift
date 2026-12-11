import AppKit
import SwiftUI
import Thrush
import WebKit

/// A tab's splits in one flat stack keyed by split, each placed where its motion has it, so any change to the tree
/// moves splits and none of them leaves the hierarchy as it moves.
package struct SplitsView: View {
    let window: Window
    let tab: Tab
    /// Whether the tab shows. A hidden tab's terminals stay attached and draw nothing.
    let isActive: Bool
    let controller: WindowController

    package static let spacing: CGFloat = 1
    /// How near an even division a divider holds there.
    package static let snap: CGFloat = 8

    /// The grid's padding across and down a terminal's canvas, where it draws no cells.
    static let padding = CGSize(width: 24, height: 20)

    /// The least width or height a divider leaves a split, which is 20 columns or 4 rows of the default font with the
    /// grid's padding. A split along the top keeps its rows below the strip.
    package static func minimum(on axis: SplitTree.Axis) -> CGFloat {
        switch axis {
        case .horizontal: ceil(20 * columnWidth) + padding.width
        case .vertical: ceil(4 * 13 * 18 / 14) + padding.height
        }
    }

    private static let columnWidth = ("M" as NSString)
        .size(withAttributes: [.font: NSFont.monospacedSystemFont(ofSize: 13, weight: .regular)]).width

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
                    // it, so each shows only part of where it lies.
                    let place = canvas.grid ?? canvas.frame.value
                    // A canvas clips to where it shows, so a split's views lie in its own frame, where the window
                    // looks for the view that takes its keyboard. A top split's reaches up under the strip, and its
                    // terminal insets its grid by as much.
                    let shown = canvas.isClosing ? motion.uncovered(canvas) : canvas.frame.value
                    let isMaximized = tab.isMaximized && canvas.id == tab.focus && !canvas.isClosing
                    Group {
                        if let split = canvas.split {
                            SplitView(window: window, tab: tab, split: split, isActive: isActive, controller: controller)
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
                            if canvas.isClosing, canvas.split != nil { EmptyCanvas().opacity(1 - canvas.ink.value) }
                        }
                        .padding(.leading, place.minX - shown.minX)
                        .padding(.top, place.minY - shown.minY)
                        .frame(width: shown.width, height: shown.height, alignment: .topLeading)
                        .clipped()
                        .padding(.leading, shown.minX)
                        .padding(.top, shown.minY)
                        // A maximized split's neighbors keep drawing under it, so they're current when it's restored.
                        .allowsHitTesting(!canvas.isClosing && (!tab.isMaximized || isMaximized))
                        .zIndex(motion.covering == canvas.id ? 2 : canvas.isClosing ? -1 : 0)
                }
                ForEach(motion.dividers.sorted { $0.value.target.minX + $0.value.target.minY
                    < $1.value.target.minX + $1.value.target.minY }, id: \.key) { divider, rect in
                    // A column's divider runs on up under the strip with the canvases beside it, while the strip
                    // keeps the pointer.
                    let frame = rect.value
                    let joins = frames.joins(divider)
                    let isColumn = divider.axis == .horizontal
                    let sides = (before: frames.split(beside: divider, toward: isColumn ? .left : .up),
                                 after: frames.split(beside: divider, toward: isColumn ? .right : .down))
                    DividerHandle(divider: divider, length: isColumn ? frame.height : frame.width,
                                  covered: isColumn ? Self.belowStrip(frame).minY - frame.minY : 0,
                                  joins: joins,
                                  isLit: motion.lit.contains(divider) || resize?.dividers.contains(divider) == true,
                                  isSnapped: resize?.snapped.contains(divider) == true,
                                  sides: isActive ? (sides.before.flatMap { tab.splits[$0] },
                                                     sides.after.flatMap { tab.splits[$0] }) : (nil, nil),
                                  tab: tab, controller: controller)
                        .onTapGesture(count: 2) { even([divider]) }
                        .gesture(resizing([divider], in: bounds))
                        .position(x: frame.midX, y: frame.midY)
                        .zIndex(1)
                        .allowsHitTesting(!tab.isMaximized)
                        // A maximized split covers its tab's dividers.
                        .accessibilityHidden(tab.isMaximized)
                    // Past an end that stops short, where the line doesn't run, the terminals beside it meet as a single
                    // canvas would, so the point between them takes the background of the one before. It comes in as
                    // the line fades, so the glass and the line fade out together.
                    let fills = fills(of: divider, at: rect.value)
                    ForEach(fills.indices, id: \.self) { index in
                        let fill = fills[index]
                        EmptyCanvas(isFocused: fill.split == tab.focus, covers: false)
                            .frame(width: fill.frame.width, height: fill.frame.height)
                            .mask(DividerHandle.strength(along: fill.along, of: frame, divider: divider, joins: joins,
                                                         inverted: true))
                            .position(x: fill.frame.midX, y: fill.frame.midY)
                            .allowsHitTesting(false)
                    }
                }
                // A closing split's divider rides the edge of the neighbor taking its room, as Split's line travels in.
                ForEach(motion.closingDividers, id: \.divider) { closing in
                    let frame = motion.frame(of: closing)
                    let isColumn = closing.divider.axis == .horizontal
                    DividerHandle(divider: closing.divider, length: isColumn ? frame.height : frame.width, covered: 0,
                                  joins: closing.joins, isLit: false, isSnapped: false, sides: (nil, nil), tab: tab,
                                  controller: controller)
                        .opacity(motion.strength(of: closing))
                        .position(x: frame.midX, y: frame.midY)
                        .zIndex(1)
                        .allowsHitTesting(false)
                        .accessibilityHidden(true)
                }
                ForEach(frames.corners.sorted { $0.value.x + $0.value.y < $1.value.x + $1.value.y }, id: \.key.id) {
                    corner, point in
                    CornerHandle()
                        .onTapGesture(count: 2) { even(corner.dividers) }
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
                    !canvas.isClosing && [motion.hovered, motion.flashed, motion.held].contains(canvas.id)
                }) { canvas in
                    if let split = canvas.split {
                        let frame = Self.belowStrip(canvas.frame.value)
                        let isGrip = motion.opened != split.id
                        let handle = Self.handle(on: canvas.frame.value, in: tab, isOpen: !isGrip)
                        SplitHandle(tab: tab, split: split, controller: controller, isGrip: isGrip)
                            .gesture(handling(split))
                            .id(menusShown)
                            .position(x: handle.midX, y: handle.midY)
                            // The handle rides its canvas, so a new split's divider uncovers it with the split.
                            .mask(alignment: .topLeading) {
                                Rectangle().frame(width: frame.width, height: frame.height)
                                    .offset(x: frame.minX, y: frame.minY)
                            }
                            // One in hand is the chip.
                            .opacity(motion.held == split.id ? 0 : 1)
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
                guard case .active(let point) = phase, controller.move == nil else {
                    motion.pointer(reaching: nil, onHandle: false)
                    return light([])
                }
                let reach = handle(near: point)
                if reach?.isOn == true, motion.hovered == reach?.split {
                    motion.pointer(reaching: reach?.split, onHandle: true)
                    return light([])
                }
                let lit = many && !tab.isMaximized ? Self.dividers(at: point, in: frames) : []
                motion.pointer(reaching: lit.isEmpty ? reach?.split : nil, onHandle: reach?.isOn ?? false,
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
            let handle = Self.handle(on: canvas.frame.value, in: tab, isOpen: motion.opened == canvas.id)
            return (canvas.id, handle.contains(point))
        }.first
    }

    /// The dividers a pointer lights: every divider that meets at the square it's on, since a drag there moves them
    /// all, or the one whose reach it's in.
    static func dividers(at point: CGPoint, in frames: SplitTree.Frames) -> Set<SplitTree.Divider> {
        let square = CornerHandle.size / 2, reach = DividerHandle.reach / 2
        if let corner = frames.corners.first(where: { abs($0.value.x - point.x) <= square
            && abs($0.value.y - point.y) <= square }) {
            return Set(corner.key.dividers)
        }
        return Set(frames.dividers.filter { divider, frame in
            let line = belowStrip(frame)
            return divider.axis == .horizontal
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
                tab.resize(held.dividers, from: held.start, by: drag.translation, in: bounds, spacing: Self.spacing,
                           minimum: Self.minimum, covered: StripMotion.height, snap: snap)
                let snapped = snap > 0 ? Set(held.dividers.filter(tab.tree.halves)) : []
                if !snapped.isSubset(of: held.snapped) {
                    NSHapticFeedbackManager.defaultPerformer.perform(.alignment, performanceTime: .now)
                }
                held.snapped = snapped
                if held != resize { resize = held }
            }
            .onEnded { _ in
                resize = nil
                Workspace.shared.save()
            }
    }

    private func even(_ dividers: [SplitTree.Divider]) {
        for divider in dividers { tab.even(divider) }
        Workspace.shared.save()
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
        case .horizontal: Int((frame.width - padding.width) / cell.width)
        case .vertical: Int((belowStrip(frame).height - padding.height) / cell.height)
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
                if holding == nil, controller.move == nil, motion.opened == split.id {
                    let actions = Split.Action.offered(in: tab)
                    if let index = SplitHandle.button(at: drag.startLocation, of: actions.count),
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
                    guard motion.opened == split.id else { return motion.open(split.id) }
                    guard (NSApp.currentEvent?.clickCount ?? 1) < 2 else { return }
                    let actions = Split.Action.offered(in: tab)
                    guard let index = SplitHandle.button(at: drag.startLocation, of: actions.count),
                          SplitHandle.button(at: drag.location, of: actions.count) == index else { return }
                    let otherKind = NSApp.currentEvent?.modifierFlags.contains(.option) == true
                    return actions[index].perform(on: split, in: tab, controller: controller, otherKind: otherKind)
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
        guard NSEvent.pressedMouseButtons & 1 == 1, controller.move == nil, tab.isSelected, motion.opened == split.id,
              let canvas = motion.canvases.first(where: { $0.id == split.id }), !canvas.isClosing,
              let view = controller.window?.contentView else { return }
        let own = split.page == nil ? ("Terminal", Symbol.terminal) : ("Web", Symbol.page)
        let other = split.page == nil ? ("Web", Symbol.page) : ("Terminal", Symbol.terminal)
        let menu = NSMenu()
        for (index, kind) in [own, other].enumerated() {
            menu.addItem(StripControl.Item(kind.0, kind.1) {
                action.perform(on: split, in: tab, controller: controller, otherKind: index == 1)
            })
        }
        let frame = SplitHandle.frame(ofSplitButton: button, in: Self.handle(on: canvas.frame.value, in: tab, isOpen: true))
        motion.isShowingKinds = true
        // The menu hangs 4 pt below the handle, and a menu draws its top edge 4 pt above the point it opens at.
        let picked = menu.popUp(positioning: nil, at: CGPoint(x: frame.minX, y: frame.maxY + 8), in: view)
        let pointer = handle(near: view.convert(view.window?.mouseLocationOutsideOfEventStream ?? .zero, from: nil))
        motion.kindsClosed(picked: picked, onHandle: pointer?.split == split.id && pointer?.isOn == true)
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
                       at rect: CGRect) -> [(split: UUID, frame: CGRect, along: ClosedRange<CGFloat>)] {
        let isColumn = divider.axis == .horizontal
        return motion.canvases.compactMap { canvas in
            let frame = canvas.frame.value
            guard !canvas.isClosing, case .terminal = tab.splits[canvas.id]?.content,
                  abs((isColumn ? frame.maxX : frame.maxY) - (isColumn ? rect.minX : rect.minY)) < 0.5 else { return nil }
            let start = max(isColumn ? rect.minY : rect.minX, isColumn ? frame.minY : frame.minX)
            let end = min(isColumn ? rect.maxY : rect.maxX, isColumn ? frame.maxY : frame.maxX)
            guard start < end else { return nil }
            let origin = isColumn ? rect.minY : rect.minX
            return (canvas.id, isColumn ? CGRect(x: rect.minX, y: start, width: rect.width, height: end - start)
                        : CGRect(x: start, y: rect.minY, width: end - start, height: rect.height),
                    (start - origin)...(end - origin))
        }
    }

    /// Where the handle of a split in `tab` is, centered at the top of its canvas below the strip, clear of what a
    /// program or a site keeps in its corners. It's the grip until it's open, with the same top.
    static func handle(on canvas: CGRect, in tab: Tab, isOpen: Bool = false) -> CGRect {
        let frame = belowStrip(canvas)
        let size = isOpen ? CGSize(width: SplitHandle.width(of: Split.Action.offered(in: tab).count),
                                   height: SplitHandle.height) : SplitHandle.grip
        return CGRect(origin: CGPoint(x: frame.midX - size.width / 2, y: frame.minY + 5), size: size)
    }

    /// The part of a canvas or divider below the strip, where it takes the pointer, since it runs on up under the
    /// strip, which keeps the pointer to drag the window.
    static func belowStrip(_ frame: CGRect) -> CGRect {
        guard frame.minY < StripMotion.height else { return frame }
        return CGRect(x: frame.minX, y: StripMotion.height, width: frame.width,
                      height: max(0, frame.maxY - StripMotion.height))
    }
}

/// What a canvas with nothing in it shows: the theme's background, as an empty terminal draws it. One that covers
/// something draws the window's material under it too. It reads the settings itself, since a view holding them
/// differs from its last one each time its parent runs, and ``SplitsView`` would then run its body for every hidden
/// tab. For the same reason it compares by what it's asked to draw, and the settings update it themselves.
struct EmptyCanvas: View, Equatable {
    var isFocused = false
    var covers = true
    private var settings = TerminalSettings()

    nonisolated static func == (a: Self, b: Self) -> Bool { a.isFocused == b.isFocused && a.covers == b.covers }

    var body: some View {
        let theme = settings.theme(focused: isFocused)
        let background = Color(theme.palette.background)
            .animation(.easeInOut(duration: 0.15)) { $0.opacity(theme.backgroundOpacity) }
        if covers {
            // The canvas fades as one, so the material doesn't show through the background partway.
            ZStack {
                WindowMaterial()
                background
            }
            .compositingGroup()
        } else {
            background
        }
    }
}

/// What a split shows on an empty canvas while it can't show its terminal or page: the system's spinner while it
/// waits, or a symbol once it has failed, then its title, the reason and what a person can do. Nothing in it is
/// colored, since a split that waits or fails isn't an alarm.
struct Notice: View {
    /// The symbol a failure shows, or nil for the spinner while the split waits.
    var symbol: String?
    let title: String
    var reason: String?
    var action: (title: String, perform: () -> Void)?

    var body: some View {
        ZStack {
            EmptyCanvas()
            VStack(spacing: 0) {
                if let symbol {
                    Image(systemName: symbol)
                        .font(.system(size: 28))
                        .foregroundStyle(.secondary)
                    Text(title)
                        .font(.system(size: 15, weight: .semibold))
                        .padding(.top, 10)
                } else {
                    ProgressView().controlSize(.small)
                    // The secondary label color reads under 4.5:1 on a light canvas, so the waiting line and the
                    // reason take the label color at 72%, as the tabs' titles do.
                    Text(title)
                        .foregroundStyle(Color(nsColor: .labelColor).opacity(0.72))
                        .padding(.top, 12)
                }
                if let reason {
                    Text(reason)
                        .foregroundStyle(Color(nsColor: .labelColor).opacity(0.72))
                        .frame(maxWidth: 360)
                        .padding(.top, 4)
                }
                if let action {
                    Button(action.title, action: action.perform)
                        .buttonStyle(.glass)
                        .padding(.top, 14)
                }
            }
            .multilineTextAlignment(.center)
            .padding(.horizontal, 16)
        }
        .font(.system(size: 13))
    }
}

/// A split's handle, a capsule of glass at its top center with the split's buttons, which a drag moves the split by. Its
/// buttons act on its own split. It waits as a grip with an ellipsis, out of the way of what the split shows, until it
/// grows into the buttons.
private struct SplitHandle: View {
    let tab: Tab
    let split: Split
    let controller: WindowController
    let isGrip: Bool
    /// The button under the pointer, which shows a faint circle.
    @State private var hovered: Int?
    /// Whether Option is down, which turns the split buttons to the other kind.
    @State private var flipsKind = false
    @Environment(\.colorScheme) private var scheme

    static let height: CGFloat = 28
    static let grip = CGSize(width: 40, height: 18)
    /// Each button's width, as tall as the handle, and the circle under the pointer.
    private static let button: CGFloat = 26
    private static let circle: CGFloat = 22
    /// The glass before the first button and after the last, which centers each end's circle on the capsule's end.
    private static let end = height / 2 - button / 2
    /// The room the hairline before Maximize or Close takes.
    private static let hairline: CGFloat = 13

    /// How wide a handle with `count` buttons is.
    static func width(of count: Int) -> CGFloat { CGFloat(count) * button + hairline + 2 * end }

    /// Where one of the first two buttons, the split buttons, is in a handle at `handle`.
    static func frame(ofSplitButton index: Int, in handle: CGRect) -> CGRect {
        CGRect(x: handle.minX + end + CGFloat(index) * button, y: handle.minY, width: button, height: height)
    }

    /// Where the other kind's badge sits from the middle of a split button's glyph, over its bottom trailing corner.
    private static let badge = CGSize(width: 6, height: 4.5)

    /// Which of `count` buttons a point in the handle is on, or nil on the hairline or off the handle. Each end's glass
    /// belongs to the button beside it.
    static func button(at point: CGPoint, of count: Int) -> Int? {
        guard (0..<height).contains(point.y), (0..<width(of: count)).contains(point.x) else { return nil }
        let x = point.x - end
        if x < 2 * button { return max(0, Int(x / button)) }
        let rest = x - 2 * button - hairline
        guard rest >= 0 else { return nil }
        return min(count - 1, 2 + Int(rest / button))
    }

    /// How the ellipsis and the buttons cross-fade as the grip grows or shrinks, in the first part of Grow, so the
    /// buttons land as the glass does.
    private static let fade = AnyTransition.opacity.animation(.easeInOut(duration: 0.12))

    var body: some View {
        let actions = Split.Action.offered(in: tab)
        let size = isGrip ? Self.grip : CGSize(width: Self.width(of: actions.count), height: Self.height)
        // Both hang from the top, so the grip grows downward from under the strip.
        ZStack(alignment: .top) {
            if isGrip {
                Image(systemName: "ellipsis")
                    .font(.system(size: 11, weight: .bold))
                    .foregroundStyle(.primary.opacity(0.7))
                    .frame(width: Self.grip.width, height: Self.grip.height)
                    .accessibilityHidden(true)
                    .transition(Self.fade)
            } else {
                buttons(actions)
                    .transition(Self.fade)
            }
        }
        .frame(width: size.width, height: size.height, alignment: .top)
        .clipShape(Capsule())
        .contentShape(Capsule())
        .onContinuousHover(coordinateSpace: .local) { phase in
            guard case .active(let point) = phase else { return hovered = nil }
            // The handle takes the pointer from the splits under it, so it tells their motion the pointer's on it,
            // which keeps it and grows the grip.
            if controller.move == nil { controller.motion(of: tab).pointer(reaching: split.id, onHandle: true) }
            guard !isGrip else { return }
            let index = Self.button(at: point, of: actions.count)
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

    private func buttons(_ actions: [Split.Action]) -> some View {
        HStack(spacing: 0) {
            ForEach(Array(actions.enumerated()), id: \.offset) { index, action in
                if index == 2 {
                    Rectangle().fill(Hairline.ink).frame(width: 1, height: 14)
                        .frame(width: Self.hairline)
                }
                let other = flipsKind ? Split.otherKinds(besidePage: split.page != nil).first { $0.axis == action.axis }
                    : nil
                let title = other?.title ?? action.title(in: tab)
                glyph(action, badge: other?.symbol)
                    .frame(width: Self.button, height: Self.height)
                    .background {
                        if hovered == index {
                            Circle().fill(.primary.opacity(scheme == .dark ? 0.16 : 0.09))
                                .frame(width: Self.circle, height: Self.circle)
                        }
                    }
                    .help(title)
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel(title)
                    .accessibilityAddTraits(.isButton)
                    .accessibilityAction {
                        action.perform(on: split, in: tab, controller: controller, otherKind: other != nil)
                    }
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
            Image(systemName: action.symbol(in: tab))
                .font(.system(size: action.axis == nil ? 10.5 : 11.5, weight: .medium))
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

/// The glass over the half of a canvas a drop would take, washed with the tab's tint as a selected tab is, with the
/// split's icon and title at its center, or its icon alone where the title doesn't fit.
private struct Slab: View {
    let motion: SplitsMotion
    let tab: Tab
    @Environment(\.colorScheme) private var scheme

    /// The slab where the motion has it. It reads the motion in a body of its own, so the slab gliding to another edge
    /// or landing updates only the slab, rather than every canvas and divider of the tab.
    var body: some View {
        if let slab = motion.slab {
            glass(slab.split, tint: tab.shownColor)
                .frame(width: slab.frame.width, height: slab.frame.height)
                .opacity(slab.isLanding ? 0 : 1)
                .offset(x: slab.frame.minX, y: slab.frame.minY)
                .animation(.easeOut(duration: SplitsMotion.slabLanding), value: slab.isLanding)
                .id(slab.id)
                .transition(Motion.reducesMotion ? .opacity : .opacity.combined(with: .scale(scale: 0.96)))
        }
    }

    private func glass(_ split: Split, tint: Tint?) -> some View {
        let shape = RoundedRectangle(cornerRadius: 10, style: .continuous)
        return ViewThatFits(in: .horizontal) {
            HStack(spacing: 8) {
                SplitIcon(split: split, tint: tint, size: 20)
                Text(split.title)
                    .font(.system(size: 15, weight: .medium))
                    .lineLimit(1)
            }
            SplitIcon(split: split, tint: tint, size: 20)
        }
        .padding(12)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(shape.fill((tint?.color(scheme) ?? .clear).opacity(scheme == .dark ? 0.16 : 0.10)))
        .surface(shape)
        .shadow(color: .black.opacity(0.2), radius: 16, y: 6)
    }
}

/// The line between two splits, which a drag moves and a double-click evens. Under the pointer and through a drag a
/// 2 pt line lights over the hairline in the label color, and while a drag holds it at an even division it takes the
/// accent color. VoiceOver reads it as a stepper with the size of the terminals beside it, and steps it a column or row
/// of the split before it at a time.
struct DividerHandle: View {
    let divider: SplitTree.Divider
    let length: CGFloat
    /// How far a column's top runs under the strip, where it takes no pointer.
    let covered: CGFloat
    /// Whether its top or leading end and its bottom or trailing end meet another divider, where the line runs on to
    /// it. An end at the window's edge stops short and fades.
    let joins: (start: Bool, end: Bool)
    let isLit: Bool
    let isSnapped: Bool
    /// The first split on each side of the divider, which a hidden tab leaves out, so its terminals' sizes run
    /// nothing in it.
    let sides: (before: Split?, after: Split?)
    let tab: Tab
    let controller: WindowController

    /// How wide the handle takes the pointer, centered on the line.
    static let reach: CGFloat = 9
    /// How far short of the window's edge the line stops, which is the margin the text keeps, and how long it takes to
    /// fade in from there.
    static let short: CGFloat = 12
    static let fade: CGFloat = 24

    var body: some View {
        let isColumn = divider.axis == .horizontal
        ZStack {
            line(.separator, width: 1)
            // The light fades in over the hairline rather than growing it, so no frame lands on half a pixel.
            line(isSnapped ? AnyShapeStyle(Color.accentColor) : AnyShapeStyle(.primary.opacity(0.4)), width: 2)
                .opacity(isLit || isSnapped ? 1 : 0)
        }
            .frame(width: isColumn ? Self.reach : length, height: isColumn ? length : Self.reach)
            .contentShape(Path(CGRect(x: 0, y: covered, width: isColumn ? Self.reach : length,
                                      height: max(0, (isColumn ? length : Self.reach) - covered))))
            .pointerStyle(isColumn ? .columnResize : .rowResize)
            // SwiftUI gives an adjustable action no role on the Mac, so a stepper stands in for VoiceOver.
            .accessibilityRepresentation { VoiceOverStepper(isColumn: isColumn, sides: sides, step: step) }
    }

    private func step(_ direction: SplitTree.Direction) {
        guard let split = sides.before?.id else { return }
        controller.step(divider, of: tab, resizing: split, toward: direction)
    }

    /// The stepper VoiceOver reads in the divider's place, with the size of each terminal beside it, such as “54
    /// columns left, 32 columns right”. Only it reads their sizes, so a terminal's new grid doesn't rebuild the line.
    private struct VoiceOverStepper: View {
        let isColumn: Bool
        let sides: (before: Split?, after: Split?)
        let step: (SplitTree.Direction) -> Void

        var body: some View {
            Stepper("Divider", onIncrement: { step(isColumn ? .right : .down) },
                    onDecrement: { step(isColumn ? .left : .up) })
                .accessibilityValue(reading)
        }

        private var reading: String {
            func size(_ split: Split?, _ side: String) -> String? {
                guard case .terminal(let client) = split?.content, let size = client.size else { return nil }
                return isColumn ? "\(size.columns) columns \(side)" : "\(size.rows) rows \(side)"
            }
            return [size(sides.before, isColumn ? "left" : "above"), size(sides.after, isColumn ? "right" : "below")]
                .compactMap { $0 }.joined(separator: ", ")
        }
    }

    /// The line along the divider's length, which the hairline, the light and the snap all draw, so its ends are the
    /// same in every look. The pointer still takes the divider along its whole length below the strip.
    private func line(_ style: some ShapeStyle, width: CGFloat) -> some View {
        let isColumn = divider.axis == .horizontal
        return Rectangle()
            .fill(style)
            .frame(width: isColumn ? width : length, height: isColumn ? length : width)
            .mask(Self.strength(along: 0...length, of: length, isColumn: isColumn, joins: joins))
    }

    /// How strongly the line draws at a point `position` along a line of `length`: not at all within 12 pt of an end
    /// that stops short, rising evenly over the next 24 pt to full strength, and full at an end that joins another.
    static func strength(at position: CGFloat, of length: CGFloat, joins: (start: Bool, end: Bool)) -> CGFloat {
        func rise(_ distance: CGFloat) -> CGFloat { min(max((distance - short) / fade, 0), 1) }
        return min(joins.start ? 1 : rise(position), joins.end ? 1 : rise(length - position))
    }

    /// A mask over the part of a line `along` it, opaque as strongly as the line draws there, or as weakly when
    /// `inverted`, which is how much the canvas beside it fills the point between canvases.
    static func strength(along: ClosedRange<CGFloat>, of length: CGFloat, isColumn: Bool,
                         joins: (start: Bool, end: Bool), inverted: Bool = false) -> LinearGradient {
        let span = max(along.upperBound - along.lowerBound, 1)
        let bends = [0, short, short + fade, length - short - fade, length - short, length].filter(along.contains)
        let stops = Set(bends + [along.lowerBound, along.upperBound]).sorted().map { position in
            let strength = strength(at: position, of: length, joins: joins)
            return Gradient.Stop(color: .black.opacity(inverted ? 1 - strength : strength),
                                 location: (position - along.lowerBound) / span)
        }
        return LinearGradient(stops: stops, startPoint: isColumn ? .top : .leading, endPoint: isColumn ? .bottom : .trailing)
    }

    /// The same mask for a divider whose line is `line`.
    static func strength(along: ClosedRange<CGFloat>, of line: CGRect, divider: SplitTree.Divider,
                         joins: (start: Bool, end: Bool), inverted: Bool) -> LinearGradient {
        let isColumn = divider.axis == .horizontal
        return strength(along: along, of: isColumn ? line.height : line.width, isColumn: isColumn, joins: joins,
                        inverted: inverted)
    }
}

/// The square where a row's divider ends at a column's, which takes both: a drag moves every divider that meets there
/// and a double-click evens them.
struct CornerHandle: View {
    static let size: CGFloat = 15

    var body: some View {
        Color.clear
            .frame(width: Self.size, height: Self.size)
            .contentShape(Rectangle())
            .pointerStyle(.image(Image(nsImage: Self.pointer), hotSpot: .center))
    }

    /// Four arrows, black with a white edge as the system's resize pointers are.
    private static let pointer: NSImage = {
        let configuration = NSImage.SymbolConfiguration(pointSize: 13, weight: .bold)
        func arrows(_ color: NSColor) -> NSImage? {
            NSImage(systemSymbolName: "arrow.up.and.down.and.arrow.left.and.right", accessibilityDescription: nil)?
                .withSymbolConfiguration(configuration.applying(.init(paletteColors: [color])))
        }
        guard let black = arrows(.black), let white = arrows(.white) else { return NSImage() }
        let size = NSSize(width: black.size.width + 4, height: black.size.height + 4)
        return NSImage(size: size, flipped: false) { rect in
            let symbol = NSRect(x: 2, y: 2, width: black.size.width, height: black.size.height)
            for dx in [-1.5, 0, 1.5] {
                for dy in [-1.5, 0, 1.5] where dx != 0 || dy != 0 {
                    white.draw(in: symbol.offsetBy(dx: dx, dy: dy))
                }
            }
            black.draw(in: symbol)
            return true
        }
    }()
}
