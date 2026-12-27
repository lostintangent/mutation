import AppKit
import SwiftUI

/// Where a window's float is and where it's going: lifting out of its tab into its corner, in a person's hand as they
/// drag, throw, tuck or resize it, and leaving as it goes back or closes. Its edges ride springs on the display link,
/// as the splits' do. The view draws where the sheet is, while clicks land where it's going.
@MainActor @Observable package final class FloatMotion {
    /// The float's sheet, or one on its way out.
    package struct Sheet: Identifiable {
        /// Its split's.
        package let id: UUID
        let float: Window.Float
        var frame: SpringRect
        /// How much of the sheet shows, which fades as it closes, or as it comes and goes with Reduce Motion.
        var opacity = SpringValue(1)
        /// How much of its text shows, which fades first as it closes.
        var ink = SpringValue(1)
        /// How much its row, rim and shadow show, which fade in as the split lifts off its tab.
        var chrome = SpringValue(1)
        /// How far it's lifted in a person's hand, from 0 at rest to 1 at 102% with a deeper shadow.
        var lift = SpringValue(0)
        /// How much the sliver's glass shows in its place, which takes over from the sheet as it tucks away, or in hand
        /// past the line where letting go tucks it.
        var sliver = SpringValue(0)
        /// Whether it's tucked away, or going there.
        var isTucked = false
        /// Where it goes once it has faded out, as it fades from place to place with Reduce Motion.
        var pending: CGRect?
        /// Whether it's on its way out, closed or gone back while its tab hides.
        var isLeaving = false

        /// Where it's going.
        var destination: CGRect { pending ?? frame.target }

        /// Where its split is on the sheet at `frame`: under its row, or as the split lifts off its tab, as much nearer
        /// the top as the row hasn't faded in, so its text starts where the tab showed it and moves down under the row.
        func grid(of frame: CGRect) -> CGRect {
            FloatMotion.grid(of: frame).offsetBy(dx: 0, dy: -FloatMotion.row * (1 - chrome.value))
        }

        /// Where it's drawn: where it is, grown to 102% around its middle as it's lifted.
        var drawn: CGRect {
            let frame = frame.value
            return frame.insetBy(dx: -0.01 * lift.value * frame.width, dy: -0.01 * lift.value * frame.height)
        }

        /// Where the sliver is in a window `width` wide: the 24 pt of the float's height at the window's edge on its
        /// corner's side.
        func sliverFrame(in width: CGFloat) -> CGRect {
            let frame = destination
            return CGRect(x: frame.midX < width / 2 ? 0 : width - FloatMotion.sliver, y: frame.minY,
                          width: FloatMotion.sliver, height: frame.height)
        }

        /// Where the sliver's glass is in a window `width` wide: over the part of the sheet in the window, which is the
        /// sliver once it's tucked away, and more of the sheet as it slides there or back, or in hand past the line.
        func glass(in width: CGFloat) -> CGRect {
            let drawn = drawn
            let minX = max(drawn.minX, 0), maxX = min(drawn.maxX, width)
            return CGRect(x: minX, y: drawn.minY, width: max(maxX - minX, 0), height: drawn.height)
        }
    }

    /// Which of the float's edges a resize drags: the one facing into the window across it, the one facing in along
    /// it, or both from the corner between them.
    package struct Edges: OptionSet, Hashable {
        package let rawValue: Int
        package init(rawValue: Int) { self.rawValue = rawValue }
        static let across = Edges(rawValue: 1)
        static let along = Edges(rawValue: 2)
    }

    @ObservationIgnored package private(set) var sheets: [Sheet] = []
    /// Counts the frames the springs have moved, so a view that follows them draws each one.
    private var frames = 0
    /// Where the next float lifts from: its split's canvas below the strip.
    @ObservationIgnored var start: CGRect?
    /// The window size the sheet was last placed in.
    @ObservationIgnored private(set) var size: CGSize?
    /// Where the sheet was as a person took hold of it to drag or resize it, which it stays near until they let go.
    @ObservationIgnored private(set) var grabbed: CGRect?
    /// Whether the float's handle shows.
    let handles = Handles()
    @ObservationIgnored private var clock: FrameClock!

    /// The least, and most, a sheet can be.
    static let margin: CGFloat = 8
    static let size = CGSize(width: 400, height: 260)
    static let cornerRadius: CGFloat = 8
    /// The row across the sheet's top, a tab's height.
    nonisolated static let row: CGFloat = 28
    /// How much of a tucked float stays at the window's edge.
    nonisolated static let sliver: CGFloat = 24
    /// The fastest a throw sends the sheet on its way, in points a second, so a flick can't fling it past the window.
    private static let fastest: CGFloat = 2000

    init() {
        clock = FrameClock { [weak self] seconds in self?.step(seconds) ?? false }
    }

    /// Follows the display `view` is on, and stops for nil.
    func attach(to view: NSView?) {
        clock.attach(to: view)
    }

    /// The float's sheet that isn't leaving.
    var current: Sheet? { sheets.last { !$0.isLeaving } }

    /// Whether the float's sheet, or its sliver while it's tucked, is over `point` in the window, where the pointer is
    /// the float's.
    func covers(_ point: CGPoint) -> Bool {
        guard let current else { return false }
        if current.isTucked { return current.sliverFrame(in: size?.width ?? 0).contains(point) }
        return current.frame.value.contains(point)
    }

    /// Where the float's grown handle is in the window.
    var handle: CGRect? {
        current.map { Self.handle(in: $0.frame.target.width, isGrip: false).offsetBy(dx: $0.frame.target.minX,
                                                                                   dy: $0.frame.target.minY) }
    }

    /// Where a float's grip, or its grown handle, is on a sheet `width` wide: at its row's center, 5 pt from its top.
    static func handle(in width: CGFloat, isGrip: Bool) -> CGRect {
        let size = isGrip ? SplitHandle.grip
            : CGSize(width: SplitHandle.width(of: Split.Action.floated.count), height: SplitHandle.height)
        return CGRect(x: width / 2 - size.width / 2, y: 5, width: size.width, height: size.height)
    }

    /// Where a float's split is on a sheet at `frame`: under its row.
    nonisolated static func grid(of frame: CGRect) -> CGRect {
        CGRect(x: frame.minX, y: frame.minY + row, width: frame.width, height: frame.height - row)
    }

    /// The float's size in a window of `size`: the one the window keeps from the last resize, or 400 × 260 pt, up to
    /// half the window below the strip and down to 20 columns by 4 rows under its row, which wins in a short window. So
    /// a window that shrinks takes the float down with it, and growing again gives back the size it was given.
    static func size(_ kept: CGSize?, in size: CGSize) -> CGSize {
        let least = CGSize(width: SplitsView.minimum(on: .horizontal), height: SplitsView.minimum(on: .vertical) + row)
        let half = CGSize(width: size.width / 2, height: (size.height - StripMotion.height) / 2)
        let wanted = kept ?? Self.size
        return CGSize(width: max(min(wanted.width, half.width), least.width),
                      height: max(min(wanted.height, half.height), least.height))
    }

    /// Where a float rests in a window of `size`: in `corner`, 8 pt inside the window's sides and bottom and 8 pt below
    /// the strip's glass, at the size the window keeps, or tucked off the corner's side until 24 pt shows.
    static func frame(at corner: Window.Float.Corner, size kept: CGSize? = nil, isTucked: Bool = false,
                      in size: CGSize) -> CGRect {
        let float = Self.size(kept, in: size)
        let x = switch (corner.isLeading, isTucked) {
        case (true, false): margin
        case (true, true): sliver - float.width
        case (false, false): size.width - margin - float.width
        case (false, true): size.width - sliver
        }
        return CGRect(x: x, y: corner.isTop ? StripMotion.height : size.height - margin - float.height,
                      width: float.width, height: float.height)
    }

    /// Where a float comes to rest once let go at `released`, when its speed would carry it to `projected`: tucked off
    /// the window's leading or trailing edge when either has more than half its width past it, and otherwise in the
    /// corner nearest `projected`, as picture in picture does.
    static func rest(released: CGRect, projected: CGRect,
                     in size: CGSize) -> (corner: Window.Float.Corner, isTucked: Bool) {
        let isPast = { (frame: CGRect) in Self.isPast(frame, in: size) }
        let isTop = projected.midY < (StripMotion.height + size.height) / 2
        let isLeading = isPast(released) ? released.midX < 0 : projected.midX < size.width / 2
        let corner: Window.Float.Corner = switch (isTop, isLeading) {
        case (true, true): .topLeading
        case (true, false): .topTrailing
        case (false, true): .bottomLeading
        case (false, false): .bottomTrailing
        }
        return (corner, isPast(released) || isPast(projected))
    }

    /// Whether a float at `frame` has more than half its width past the leading or trailing edge of a window of
    /// `size`, where letting it go tucks it away.
    private static func isPast(_ frame: CGRect, in size: CGSize) -> Bool {
        frame.midX < 0 || frame.midX > size.width
    }

    /// Sends the sheet to where the window's float rests in a window of `size` when that has changed, unless it's in a
    /// person's hand. A view calls it as it draws, so a change moves in the frame that made it.
    ///
    /// A new float lifts from ``start`` on Settle, its row and shadow fading in as its text moves down under the row,
    /// or with Reduce Motion fades in at its corner in 0.15 s. Otherwise, as when the window opens with it, it's in
    /// place at once, as it is after a resize. A float that moves to another corner, tucks away or comes back travels
    /// there on Slide, the sliver taking over from the sheet as it tucks, or with Reduce Motion fades out and in there.
    /// A float that goes without ``handOff()`` or ``fadeOut()`` has closed: its text fades in 0.1 s, then its sheet in
    /// 0.15 s.
    func follow(_ float: Window.Float?, corner: Window.Float.Corner, size kept: CGSize?, in size: CGSize) {
        _ = frames
        let isTucked = float?.isTucked ?? false
        let target = Self.frame(at: corner, size: kept, isTucked: isTucked, in: size)
        let resized = size != self.size
        if current?.float === float,
           float == nil || grabbed != nil || current?.destination == target && current?.isTucked == isTucked { return }
        let animated = !resized && clock.isAttached
        self.size = size
        var sheets = sheets
        if let index = sheets.lastIndex(where: { !$0.isLeaving }), sheets[index].float !== float {
            sheets[index].isLeaving = true
            sheets[index].ink.move(to: 0, on: animated ? Motion.fade(0.1) : nil)
            if !animated { sheets[index].opacity.move(to: 0, on: nil) }
        }
        if let float {
            if let index = sheets.lastIndex(where: { !$0.isLeaving }) {
                sheets[index].isTucked = isTucked
                if animated, Motion.reducesMotion {
                    // The sheet fades, or the sliver's glass while it's the sliver, and the sliver takes over or gives
                    // way as it fades in again.
                    sheets[index].opacity.move(to: 0, on: Motion.fade(0.1))
                    sheets[index].pending = target
                } else {
                    sheets[index].frame.move(to: target, on: animated ? Motion.slide : nil)
                    sheets[index].sliver.move(to: isTucked ? 1 : 0, on: animated ? Motion.slide : nil)
                }
            } else {
                var sheet = Sheet(id: float.split.id, float: float, frame: SpringRect(target))
                sheet.isTucked = isTucked
                sheet.sliver = SpringValue(isTucked ? 1 : 0)
                if animated, start != nil, Motion.reducesMotion {
                    sheet.opacity = SpringValue(0)
                    sheet.opacity.move(to: 1, on: Motion.fade(0.15))
                } else if animated, let start {
                    sheet.frame = SpringRect(start)
                    sheet.frame.move(to: target, on: Motion.settle)
                    sheet.chrome = SpringValue(0)
                    sheet.chrome.move(to: 1, on: Motion.fade(0.15))
                }
                // A split that floats again before its last sheet has gone takes its place.
                sheets.removeAll { $0.id == sheet.id }
                sheets.append(sheet)
            }
        }
        start = nil
        sheets.removeAll { $0.isLeaving && !$0.opacity.isMoving && $0.opacity.value == 0 }
        self.sheets = sheets
        run()
    }

    // MARK: In hand

    /// Takes hold of the sheet as a press lands on its row or its sliver, lifting it to 102% on Lift, or without the
    /// lift with Reduce Motion.
    func hold() {
        guard let index = sheets.lastIndex(where: { !$0.isLeaving }) else { return }
        grabbed = sheets[index].destination
        if let pending = sheets[index].pending {
            sheets[index].frame.move(to: pending, on: nil)
            sheets[index].pending = nil
            sheets[index].opacity.move(to: 1, on: nil)
            sheets[index].sliver.move(to: sheets[index].isTucked ? 1 : 0, on: nil)
        }
        if !Motion.reducesMotion { sheets[index].lift.move(to: 1, on: Motion.lift) }
        run()
    }

    /// Carries the held sheet `translation` from where it was taken, on this frame, never past the window's top or
    /// bottom and never further past its sides than the sliver. As it crosses the line where letting go tucks it
    /// away, it becomes the sliver in hand, its row and text fading out before the sliver's mark fades in, over 0.15 s
    /// with a tick, and changes back as it crosses again, so a float pulled out of its sliver shows as it comes inside
    /// the line.
    func drag(by translation: CGSize) {
        guard let grabbed, let size, let index = sheets.lastIndex(where: { !$0.isLeaving }) else { return }
        let x = min(max(grabbed.minX + translation.width, Self.sliver - grabbed.width), size.width - Self.sliver)
        let y = min(max(grabbed.minY + translation.height, 0), size.height - grabbed.height)
        let frame = CGRect(origin: CGPoint(x: x, y: y), size: grabbed.size)
        sheets[index].frame.move(to: frame, on: nil)
        let isPast = Self.isPast(frame, in: size)
        if isPast != (sheets[index].sliver.target == 1) {
            sheets[index].sliver.move(to: isPast ? 1 : 0, on: Motion.fade(0.15))
            NSHapticFeedbackManager.defaultPerformer.perform(.generic, performanceTime: .now)
            run()
        }
        frames &+= 1
    }

    /// Lets the held sheet go, moving at `velocity`, with its speed carrying it `projected` from where it was taken.
    /// It returns where the float comes to rest, which travels there once its window says so. One that tucks away
    /// keeps none of its speed across, so it slides straight to the sliver, never past the window's edge or back.
    func release(velocity: CGSize, projected: CGSize) -> (corner: Window.Float.Corner, isTucked: Bool)? {
        guard let grabbed, let size, let index = sheets.lastIndex(where: { !$0.isLeaving }) else { return nil }
        self.grabbed = nil
        let released = sheets[index].frame.value
        let rest = Self.rest(released: released, projected: grabbed.offsetBy(dx: projected.width, dy: projected.height),
                             in: size)
        sheets[index].lift.move(to: 0, on: Motion.slide)
        if !Motion.reducesMotion {
            let clamp = { (speed: CGFloat) in min(max(speed, -Self.fastest), Self.fastest) }
            sheets[index].frame.fling(CGSize(width: rest.isTucked ? 0 : clamp(velocity.width),
                                             height: clamp(velocity.height)))
        }
        // Where it rests may be where it was, so it follows its window again whether or not the window changes.
        frames &+= 1
        run()
        return rest
    }

    /// Takes hold of the sheet's inner edges to resize it.
    func holdEdges() {
        guard let current else { return }
        grabbed = current.destination
    }

    /// Resizes the held sheet by its inner `edges`, `translation` from where they were taken, from its corner, between
    /// 20 columns by 4 rows under its row and the window less its margins. It returns the sheet's new size.
    @discardableResult
    func resize(_ edges: Edges, by translation: CGSize, at corner: Window.Float.Corner) -> CGSize? {
        guard let grabbed, let size, let index = sheets.lastIndex(where: { !$0.isLeaving }) else { return nil }
        // The edges facing in are the trailing one from a leading corner and the bottom one from a top corner.
        let across = edges.contains(.across) ? (corner.isLeading ? 1 : -1) * translation.width : 0
        let along = edges.contains(.along) ? (corner.isTop ? 1 : -1) * translation.height : 0
        let frame = Self.frame(at: corner, size: CGSize(width: grabbed.width + across, height: grabbed.height + along),
                               in: size)
        sheets[index].frame.move(to: frame, on: nil)
        frames &+= 1
        return frame.size
    }

    /// Lets the inner edges go where they are.
    func releaseEdges() {
        grabbed = nil
    }

    /// Takes the float's sheet away at once, as its split flies on from there into its tab, or lands where the chip
    /// carried it.
    func handOff() {
        sheets.removeAll { !$0.isLeaving }
    }

    /// Fades the float's sheet out in 0.15 s, as its split goes back into a tab that isn't showing.
    func fadeOut() {
        guard let index = sheets.lastIndex(where: { !$0.isLeaving }) else { return }
        sheets[index].isLeaving = true
        sheets[index].ink.move(to: 0, on: nil)
        sheets[index].opacity.move(to: 0, on: clock.isAttached ? Motion.fade(0.15) : nil)
        run()
    }

    private var isMoving: Bool {
        sheets.contains {
            $0.frame.isMoving || $0.opacity.isMoving || $0.ink.isMoving || $0.chrome.isMoving || $0.lift.isMoving
                || $0.sliver.isMoving || $0.pending != nil
        }
    }

    /// Runs the clock while anything moves.
    private func run() {
        guard isMoving else { return }
        if !clock.isRunning { advance(clock.interval) }
        clock.start()
    }

    /// Moves everything on by a frame of `seconds` and draws it, and returns whether anything still moves.
    func step(_ seconds: Double) -> Bool {
        frames &+= 1
        return advance(seconds)
    }

    /// Moves everything on by a frame of `seconds`, and returns whether anything still moves.
    @discardableResult private func advance(_ seconds: Double) -> Bool {
        var sheets = sheets
        for index in sheets.indices {
            sheets[index].frame.step(seconds)
            sheets[index].opacity.step(seconds)
            sheets[index].ink.step(seconds)
            sheets[index].chrome.step(seconds)
            sheets[index].lift.step(seconds)
            sheets[index].sliver.step(seconds)
            // With Reduce Motion a sheet faded out of one place fades into the next, as the sliver if it's tucked.
            if let pending = sheets[index].pending, !sheets[index].opacity.isMoving {
                sheets[index].frame.move(to: pending, on: nil)
                sheets[index].pending = nil
                sheets[index].opacity.move(to: 1, on: Motion.fade(0.15))
                sheets[index].sliver.move(to: sheets[index].isTucked ? 1 : 0, on: nil)
            }
            // A closed float's sheet fades once its text has.
            if sheets[index].isLeaving, !sheets[index].ink.isMoving, sheets[index].opacity.target == 1 {
                sheets[index].opacity.move(to: 0, on: Motion.fade(0.15))
            }
        }
        sheets.removeAll { $0.isLeaving && !$0.opacity.isMoving && $0.opacity.value == 0 }
        self.sheets = sheets
        return isMoving
    }
}
