import AppKit
import SwiftUI

/// Where a window's float is and where it's going: lifting out of its tab into its corner, and leaving as it goes back
/// or closes. Its edges ride springs on the display link, as the splits' do. The view draws where the sheet is, while
/// clicks land where it's going.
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
        /// Whether it's on its way out, closed or gone back while its tab hides.
        var isLeaving = false
    }

    @ObservationIgnored package private(set) var sheets: [Sheet] = []
    /// Counts the frames the springs have moved, so a view that follows them draws each one.
    private var frames = 0
    /// Where the next float lifts from: its split's canvas below the strip.
    @ObservationIgnored var start: CGRect?
    /// The window size the sheet was last placed in.
    @ObservationIgnored private var size: CGSize?
    /// Whether the float's handle shows.
    let handles = Handles()
    @ObservationIgnored private var clock: FrameClock!

    /// The least, and most, a sheet can be.
    static let margin: CGFloat = 8
    static let size = CGSize(width: 400, height: 260)
    static let cornerRadius: CGFloat = 8
    /// The row across the sheet's top, a tab's height.
    static let row: CGFloat = 28

    init() {
        clock = FrameClock { [weak self] seconds in self?.step(seconds) ?? false }
    }

    /// Follows the display `view` is on, and stops for nil.
    func attach(to view: NSView?) {
        clock.attach(to: view)
    }

    /// The float's sheet that isn't leaving.
    var current: Sheet? { sheets.last { !$0.isLeaving } }

    /// Whether the float's sheet is over `point` in the window, where the pointer is the float's.
    func covers(_ point: CGPoint) -> Bool {
        current?.frame.value.contains(point) == true
    }

    /// Where a float rests in a window of `size`: in `corner`, 8 pt inside the window's sides and bottom and 8 pt below
    /// the strip's glass, 400 × 260 pt or half the window below the strip where that's less, and never smaller than a
    /// split can be with its row.
    static func frame(at corner: Window.Float.Corner, in size: CGSize) -> CGRect {
        let width = max(min(Self.size.width, size.width / 2), SplitsView.minimum(on: .horizontal))
        let height = max(min(Self.size.height, (size.height - StripMotion.height) / 2),
                         SplitsView.minimum(on: .vertical) + row)
        return CGRect(x: corner.isLeading ? margin : size.width - margin - width,
                      y: corner.isTop ? StripMotion.height : size.height - margin - height,
                      width: width, height: height)
    }

    /// Sends the sheet to where the window's float rests in a window of `size` when that has changed. A view calls it as
    /// it draws, so a change moves in the frame that made it.
    ///
    /// A new float lifts from ``start`` on Settle, its row and shadow fading in, or with Reduce Motion fades in at its
    /// corner in 0.15 s. Otherwise, as when the window opens with it, it's in place at once, as it is after a resize. A
    /// float that goes without ``handOff()`` or ``fadeOut()`` has closed: its text fades in 0.1 s, then its sheet in
    /// 0.15 s.
    func follow(_ float: Window.Float?, corner: Window.Float.Corner, in size: CGSize) {
        _ = frames
        let target = Self.frame(at: corner, in: size)
        let resized = size != self.size
        if current?.float === float, current?.frame.target == target || float == nil { return }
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
                sheets[index].frame.move(to: target, on: animated ? Motion.settle : nil)
            } else {
                var sheet = Sheet(id: float.split.id, float: float, frame: SpringRect(target))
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
        guard isMoving else { return }
        if !clock.isRunning { advance(clock.interval) }
        clock.start()
    }

    /// Takes the float's sheet away at once, as its split flies on from there into its tab.
    func handOff() {
        sheets.removeAll { !$0.isLeaving }
    }

    /// Fades the float's sheet out in 0.15 s, as its split goes back into a tab that isn't showing.
    func fadeOut() {
        guard let index = sheets.lastIndex(where: { !$0.isLeaving }) else { return }
        sheets[index].isLeaving = true
        sheets[index].ink.move(to: 0, on: nil)
        sheets[index].opacity.move(to: 0, on: clock.isAttached ? Motion.fade(0.15) : nil)
        if !clock.isRunning { advance(clock.interval) }
        clock.start()
    }

    private var isMoving: Bool {
        sheets.contains { $0.frame.isMoving || $0.opacity.isMoving || $0.ink.isMoving || $0.chrome.isMoving }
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
