import AppKit
import SwiftUI

/// Where a tab's splits and the dividers between them are, and where they're going.
///
/// The tab's tree says where everything goes, and ``follow(_:in:animated:)`` sends it there whenever that changes.
/// Every edge rides a spring on the display link, as the strip's tabs do. The view draws where things are, while
/// clicks land where they're going.
@MainActor @Observable package final class SplitsMotion {
    /// The part of the tab that shows a split.
    package struct Canvas: Identifiable {
        package let id: UUID
        /// The split it shows, or nil for the empty canvas a moved split leaves where it was.
        package let split: Split?
        var frame: SpringRect
        /// Where a new split's grid sits at its final size while its canvas grows to uncover it, until they meet.
        var grid: CGRect?
        /// How much of the split's text shows, which fades as it closes while its canvas stays.
        var ink = SpringValue(1)
        var isClosing = false
    }

    /// A closing split's divider beside the neighbor that takes its room, which rides that neighbor's edge as it grows
    /// across, keeping the line it had, until the neighbor settles.
    struct ClosingDivider {
        let divider: SplitTree.Divider
        /// Where it lay as its split closed.
        let line: CGRect
        /// Whether its ends met other dividers then, where its line runs on to them.
        let joins: (start: Bool, end: Bool)
        /// The neighbor it rides, and on which of its edges.
        let neighbor: UUID
        let edge: SplitTree.Direction
    }

    /// What places the splits.
    private struct Layout: Equatable {
        let tree: SplitTree
        let maximized: UUID?
        let bounds: CGRect
    }

    @ObservationIgnored package private(set) var canvases: [Canvas] = []
    @ObservationIgnored private(set) var dividers: [SplitTree.Divider: SpringRect] = [:]
    @ObservationIgnored private(set) var closingDividers: [ClosingDivider] = []
    /// The split drawn over the others: the maximized one, and the one that was until it's back in its place.
    @ObservationIgnored private(set) var covering: UUID?
    /// Counts the frames the springs have moved, so a view that follows them draws each one.
    private var frames = 0
    @ObservationIgnored private var layout: Layout?
    /// The size the splits were last placed in, which a hidden tab keeps until it shows.
    var size: CGSize? { layout?.bounds.size }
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
    /// The dividers lit because the pointer is within their reach.
    var lit: Set<SplitTree.Divider> = []
    /// The split whose handle shows for a moment as the chip flies back into it.
    private(set) var flashed: UUID?
    @ObservationIgnored private var flashing: Task<Void, Never>?
    /// The glass over what a drop of what's in hand would fill, the split it names, and whether it's fading into its
    /// place as it lands. With Reduce Motion each new place has a new number, so the slab cross-fades rather than
    /// gliding.
    package private(set) var slab: (id: Int, split: Split, frame: CGRect, isLanding: Bool)?
    @ObservationIgnored private var clock: FrameClock!

    init() {
        clock = FrameClock { [weak self] seconds in self?.step(seconds) ?? false }
    }

    /// Follows the display `view` is on, and stops for nil.
    func attach(to view: NSView?) {
        clock.attach(to: view)
    }

    /// Sends every split and divider to where the tab's tree puts them in `bounds` when that has changed, on Settle
    /// when `animated`. A view calls it as it draws, so a change moves in the frame that made it, where a change
    /// made from `onChange` would draw a frame later.
    ///
    /// A new or moved split's divider uncovers it at its final size, and a closing split's text fades while its
    /// canvas stays until its neighbors have crossed it, as does the empty canvas a moved split leaves. The divider
    /// between a closing split and the neighbor taking its room rides that neighbor's edge across. The first layout, a
    /// new size and Reduce Motion put everything in place at once, with nothing fading, since a canvas fading in or out
    /// would show the bare material behind it.
    func follow(_ tab: Tab, in bounds: CGRect, animated: Bool) {
        _ = frames
        let layout = Layout(tree: tab.tree, maximized: tab.isMaximized ? tab.focus : nil, bounds: bounds)
        guard layout != self.layout else { return }
        let before = self.layout
        var targets = tab.tree.frames(in: bounds, spacing: SplitsView.spacing)
        if let maximized = layout.maximized { targets.splits[maximized] = bounds }
        let settles = animated && bounds == self.layout?.bounds && clock.isAttached && !Motion.reducesMotion
        let spring = settles ? Motion.settle : nil
        // The same splits arranged anew means one moved, and a move focuses the split it moves.
        var moved: UUID?
        if spring != nil, let old = self.layout?.tree, Set(old.splits) == Set(tab.tree.splits),
           !tab.tree.isArranged(like: old) {
            moved = tab.focus
        }
        self.layout = layout
        covering = layout.maximized ?? (spring == nil ? nil : covering)

        var canvases = canvases
        for index in canvases.indices {
            guard let frame = targets.splits[canvases[index].id] else {
                // A closing split's canvas stays where it is, even partway through a motion.
                canvases[index].frame = SpringRect(canvases[index].frame.value)
                canvases[index].isClosing = true
                canvases[index].ink.move(to: 0, on: Motion.fade(0.1))
                continue
            }
            if canvases[index].isClosing {
                // ⇧⌘T brings back a split that's still fading.
                canvases[index].isClosing = false
                if spring == nil { canvases[index].ink = SpringValue(1) } else {
                    canvases[index].ink.move(to: 1, on: Motion.fade(0.15))
                }
            }
            if canvases[index].grid != nil { canvases[index].grid = spring == nil ? nil : frame }
            if canvases[index].id == moved {
                canvases.append(Canvas(id: UUID(), split: nil, frame: SpringRect(canvases[index].frame.value),
                                       ink: SpringValue(0), isClosing: true))
                canvases[index].frame = SpringRect(arrival(at: frame, of: canvases[index].id, in: canvases, targets))
                canvases[index].grid = frame
            }
            canvases[index].frame.move(to: frame, on: spring)
        }
        if spring == nil { canvases.removeAll(where: \.isClosing) }
        for split in tab.orderedSplits where !canvases.contains(where: { $0.id == split.id }) {
            let frame = targets.splits[split.id] ?? .zero
            var canvas = Canvas(id: split.id, split: split, frame: SpringRect(frame))
            if let spring {
                canvas.frame = SpringRect(arrival(at: frame, of: split.id, in: canvases, targets))
                canvas.frame.move(to: frame, on: spring)
                canvas.grid = frame
            }
            canvases.append(canvas)
        }
        self.canvases = canvases
        // A moved split's old dividers go with it, and its new ones enter against its canvas. A closing divider whose
        // split comes back, as with ⇧⌘T, goes back from where it has ridden to.
        var previous = self.dividers.filter { $0.key.next != moved }
        var closing: [ClosingDivider] = []
        for divider in closingDividers where spring != nil {
            if targets.dividers[divider.divider] != nil {
                previous[divider.divider] = SpringRect(frame(of: divider))
            } else if canvases.contains(where: { $0.id == divider.neighbor && !$0.isClosing }) {
                closing.append(divider)
            }
        }
        if spring != nil, moved == nil, layout.maximized == nil, let before, before.maximized == nil {
            let frames = before.tree.frames(in: before.bounds, spacing: SplitsView.spacing)
            for (divider, line) in self.dividers where targets.dividers[divider] == nil {
                if let riding = closingDivider(divider, at: line.value, joins: frames.joins(divider)) {
                    closing.append(riding)
                }
            }
        }
        closingDividers = closing
        dividers = targets.dividers.reduce(into: [:]) { dividers, divider in
            var rect = previous[divider.key] ?? SpringRect(entrance(of: divider.key, at: divider.value))
            rect.move(to: divider.value, on: spring)
            dividers[divider.key] = rect
        }
        guard isMoving else { return }
        // A stopped clock would first step on the display's next frame, so the motion takes its first step here, in
        // the frame of the change that started it.
        if !clock.isRunning { advance(clock.interval) }
        clock.start()
    }

    /// Where an arriving split's canvas starts: no wider than a line, against the edge of its place that the
    /// neighbor now lying over that place leaves first, so the neighbor's divider uncovers it.
    private func arrival(at frame: CGRect, of id: UUID, in canvases: [Canvas], _ targets: SplitTree.Frames) -> CGRect {
        func area(_ rect: CGRect) -> CGFloat { rect.isNull ? 0 : rect.width * rect.height }
        let under = canvases.filter { $0.id != id && !$0.isClosing }
            .max { area($0.frame.value.intersection(frame)) < area($1.frame.value.intersection(frame)) }
        guard let under, area(under.frame.value.intersection(frame)) > 0, let to = targets.splits[under.id] else {
            return frame
        }
        let leaves = [SplitTree.Direction.up, .down, .left, .right].first { to.overhang(at: $0, of: under.frame.value) < 0 }
        return leaves.map(frame.line) ?? frame
    }

    /// A divider of a split that has just closed, which rides the edge of the neighbor taking the split's room: the one
    /// beside it, across from the closing split, that grows across the divider. A divider whose neighbors both hold
    /// still on that side, as when it only takes a new name, rides nothing.
    private func closingDivider(_ divider: SplitTree.Divider, at line: CGRect,
                                joins: (start: Bool, end: Bool)) -> ClosingDivider? {
        for edge in [divider.axis.trailing, divider.axis.leading] {
            let hasClosed = canvases.contains {
                $0.isClosing && $0.split != nil && $0.frame.value.contact(with: line, at: edge.opposite) > 0
            }
            let neighbor = canvases.first {
                !$0.isClosing && $0.frame.value.contact(with: line, at: edge) > 0
                    && $0.frame.target.overhang(at: edge, of: $0.frame.value) > 0.5
            }
            if hasClosed, let neighbor {
                return ClosingDivider(divider: divider, line: line, joins: joins, neighbor: neighbor.id, edge: edge)
            }
        }
        return nil
    }

    /// Where a closing divider lies now, on its neighbor's edge.
    func frame(of closing: ClosingDivider) -> CGRect {
        canvases.first { $0.id == closing.neighbor }.map { closing.line.against(closing.edge, of: $0.frame.value) }
            ?? closing.line
    }

    /// How strongly a closing divider's line draws: in full until it nears where it ends, where it dissolves. At the
    /// window's edge it fades out as a line's end does, gone 12 pt short of the edge, and on the divider it reaches it
    /// fades over its last point, so it merges into that one.
    func strength(of closing: ClosingDivider) -> Double {
        guard let neighbor = canvases.first(where: { $0.id == closing.neighbor })?.frame, let bounds = layout?.bounds
        else { return 0 }
        let now = neighbor.value.edge(closing.edge), end = neighbor.target.edge(closing.edge)
        let side = bounds.edge(closing.edge)
        guard abs(end - side) < 0.5 else { return min(abs(end - now), 1) }
        return min(max((abs(side - now) - DividerHandle.short) / DividerHandle.fade, 0), 1)
    }

    /// Where a new divider starts: against the canvas after it, so the two travel together.
    private func entrance(of divider: SplitTree.Divider, at frame: CGRect) -> CGRect {
        guard let canvas = canvases.first(where: { $0.id == divider.next })?.frame.value else { return frame }
        return frame.against(divider.axis.leading, of: canvas)
    }

    /// The part of a closing split's canvas its neighbors haven't grown over yet, from whichever sides they come. Each
    /// side trims from where the others have reached, so one that follows another through the canvas, as a moved split's
    /// old neighbor follows it, trims past it, and one that grows in from a side another has trimmed, as when a split
    /// moves across the axis, trims too. A closing canvas drawn over it trims it as well, as one that closes partway
    /// through growing over it does.
    package func uncovered(_ canvas: Canvas) -> CGRect {
        let index = canvases.firstIndex { $0.id == canvas.id } ?? canvases.endIndex
        let over = canvases.indices.filter { !canvases[$0].isClosing || $0 > index }.map { canvases[$0].frame.value }
        var rest = canvas.frame.value
        while !rest.isEmpty {
            // Every side reads what's left as the pass began, so none waits on the order they're read in.
            let left = Self.reach(of: over, across: rest, from: .left), right = Self.reach(of: over, across: rest, from: .right)
            let top = Self.reach(of: over, across: rest, from: .up), bottom = Self.reach(of: over, across: rest, from: .down)
            let trimmed = CGRect(x: left, y: top, width: max(0, right - left), height: max(0, bottom - top))
            if trimmed == rest { break }
            rest = trimmed
        }
        return rest
    }

    /// Where the neighbors over one side of `rest` have all reached across it from there, or that side itself where
    /// together they don't span it. So one that grows across from beside it trims nothing above or below it, and a
    /// stack growing over it as one, such as a column of rows, trims it as a single neighbor would. Each stretch of the
    /// side has reached as far as the farthest neighbor there. A point at either end of the side, or a divider's gap
    /// between two neighbors, needs no neighbor. One that starts at or before the leading side, or the top, trims only
    /// from there.
    private static func reach(of neighbors: [CGRect], across rest: CGRect, from side: SplitTree.Direction) -> CGFloat {
        let edge = rest.edge(side), far = side.opposite, along = rest.span(along: side)
        func depth(_ neighbor: CGRect) -> CGFloat {
            side.isTrailing ? edge - neighbor.edge(far) : neighbor.edge(far) - edge
        }
        func meets(_ neighbor: CGRect, from start: CGFloat, to end: CGFloat) -> Bool {
            let span = neighbor.span(along: side)
            return span.lowerBound < end && span.upperBound > start
        }
        let over = neighbors.filter {
            $0.overhang(at: side, of: rest) >= -1 && depth($0) >= -SplitsView.spacing - 1
                && meets($0, from: along.lowerBound, to: along.upperBound)
                && !(side.isTrailing && $0.overhang(at: far, of: rest) >= -1)
        }
        let ends = over.map { $0.span(along: side) }.flatMap { [$0.lowerBound, $0.upperBound] }.filter(along.contains)
        let stretches = Set(ends + [along.lowerBound, along.upperBound]).sorted()
        var least: CGRect?
        for (start, end) in zip(stretches, stretches.dropFirst()) {
            let isEnd = start == along.lowerBound || end == along.upperBound
            guard end - start > (isEnd ? 1 : SplitsView.spacing + 0.01) else { continue }
            guard let farthest = over.filter({ meets($0, from: start, to: end) }).max(by: { depth($0) < depth($1) })
            else { return edge }
            if least.map({ depth(farthest) < depth($0) }) ?? true { least = farthest }
        }
        return least.flatMap { depth($0) > 0 ? $0.edge(far) : nil } ?? edge
    }

    /// Whether a handle's menu of both kinds is open, which keeps the handle open under it, though the pointer has left
    /// its glass, until the menu closes.
    @ObservationIgnored var isShowingKinds = false

    /// Lets the handle go with its menu of both kinds once the menu closes, unless nothing was `picked` and the pointer
    /// is back `onHandle`, since the pointer may not move again to let it go.
    func kindsClosed(picked: Bool, onHandle: Bool) {
        isShowingKinds = false
        if picked || !onHandle { hideHandle(pressing: false) }
    }

    /// How long the pointer stays in a split before its handle shows, so sweeping across splits on the way to a tab
    /// shows nothing, how long it rests where the handle would be before the handle comes in under it, and how long it
    /// rests in the focused split before the handle goes, out of the way of what you type.
    static let handleDwell = 0.1, handleRest = 0.15, handleIdle = 0.5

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
                try? await Task.sleep(for: .seconds(Self.handleIdle))
                guard !Task.isCancelled else { return }
                self?.hideHandle(pressing: false)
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
            rest(Self.handleRest) { $0.show(split) }
        } else if reaching != split {
            reaching = split
            resting?.cancel()
            rest(Self.handleDwell) { motion in
                if !motion.isOnHandle { motion.show(split) }
            }
        }
    }

    /// Hides the handle as a person types or scrolls, or presses anywhere but on it to select, drag a divider or
    /// click, until the pointer moves again.
    func hideHandle(pressing: Bool) {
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
        withAnimation(Motion.reducesMotion ? .easeInOut(duration: 0.15) : .spring(Motion.grow)) { opened = split }
    }

    private func rest(_ seconds: Double, then act: @escaping @MainActor (SplitsMotion) -> Void) {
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

    /// Fades the slab in over `frame`, what a drop of what's in hand would fill, with `split`'s icon and title, or glides
    /// it there from where it was. A trackpad ticks at each new place, as a divider's snap does.
    func showSlab(_ split: Split, over frame: CGRect) {
        let frame = frame.insetBy(dx: 6, dy: 6)
        guard slab?.frame != frame || slab?.isLanding == true else { return }
        NSHapticFeedbackManager.defaultPerformer.perform(.alignment, performanceTime: .now)
        guard let current = slab, !current.isLanding else {
            return withAnimation(.easeOut(duration: 0.12)) { slab = ((slab?.id ?? 0) + 1, split, frame, false) }
        }
        if Motion.reducesMotion {
            withAnimation(.easeInOut(duration: 0.15)) { slab = (current.id + 1, split, frame, false) }
        } else {
            withAnimation(Motion.animation(Motion.glide)) { slab?.frame = frame }
        }
    }

    /// Fades the slab out, where a drop would take no edge.
    func hideSlab() {
        guard let slab, !slab.isLanding else { return }
        withAnimation(.easeOut(duration: 0.12)) { self.slab = nil }
    }

    /// How long the slab takes to land.
    static let slabLanding = 0.2

    /// Grows the slab the last of its inset to the split's edges as it fades, as a drop on an edge lands. The slab
    /// animates its own landing, so the drop's other changes go in this update. A transaction of its own would make
    /// SwiftUI update the window once for the slab and again for the drop.
    func landSlab() {
        guard let landing = slab?.frame else { return }
        slab?.isLanding = true
        if !Motion.reducesMotion { slab?.frame = landing.insetBy(dx: -6, dy: -6) }
        let id = slab?.id
        Task { [weak self] in
            try? await Task.sleep(for: .seconds(Self.slabLanding))
            if let self, let slab, slab.id == id, slab.isLanding { self.slab = nil }
        }
    }

    private var isMoving: Bool {
        canvases.contains { $0.frame.isMoving || $0.ink.isMoving } || dividers.values.contains(where: \.isMoving)
    }

    /// Moves everything on by a frame of `seconds` and draws it, and returns whether anything still moves.
    func step(_ seconds: Double) -> Bool {
        frames &+= 1
        return advance(seconds)
    }

    /// Moves everything on by a frame of `seconds`, and returns whether anything still moves.
    @discardableResult private func advance(_ seconds: Double) -> Bool {
        var canvases = canvases
        for index in canvases.indices {
            canvases[index].frame.step(seconds)
            canvases[index].ink.step(seconds)
            if !canvases[index].frame.isMoving { canvases[index].grid = nil }
        }
        // A closing split's canvas goes once its text has faded and its neighbors have settled over it.
        let isSettling = canvases.contains { !$0.isClosing && $0.frame.isMoving }
        canvases.removeAll { $0.isClosing && !$0.ink.isMoving && !isSettling }
        self.canvases = canvases
        closingDividers.removeAll { divider in
            canvases.first { $0.id == divider.neighbor }?.frame.isMoving != true
        }
        if covering != layout?.maximized, canvases.first(where: { $0.id == covering })?.frame.isMoving != true {
            covering = nil
        }
        dividers = dividers.mapValues { rect in
            var rect = rect
            rect.step(seconds)
            return rect
        }
        return isMoving
    }
}
