import AppKit
import SwiftUI
import Thrush

/// The line between two splits, which a drag moves and a double-click evens. Under the pointer and through a drag a
/// 2 pt line lights over the hairline in the label color, and while a drag holds it at an even division it takes the
/// accent color. VoiceOver reads it as a stepper with the size of the terminals beside it, and steps it a column or row
/// of the split before it at a time.
struct DividerHandle: View {
    let divider: SplitTree.Divider
    /// Where its line lies in the tab. A column's runs on up under the strip with the canvases beside it, while the
    /// strip keeps the pointer.
    let line: CGRect
    /// Whether its top or leading end and its bottom or trailing end meet another divider, where the line runs on to
    /// it. An end at the window's edge stops short and fades.
    let joins: (start: Bool, end: Bool)
    var isLit = false
    var isSnapped = false
    /// The first split on each side of the divider, which a hidden tab leaves out, so its terminals' sizes run
    /// nothing in it.
    var sides: (before: Split?, after: Split?) = (nil, nil)
    let tab: Tab
    let controller: WindowController

    /// How wide the handle takes the pointer, centered on the line.
    static let reach: CGFloat = 9
    /// How far short of the window's edge the line stops, which is the margin the text keeps, and how long it takes to
    /// fade in from there.
    static let short: CGFloat = 12
    static let fade: CGFloat = 24

    var body: some View {
        let isColumn = divider.isColumn
        ZStack {
            draw(.separator, width: 1)
            // The light fades in over the hairline rather than growing it, so no frame lands on half a pixel.
            draw(isSnapped ? AnyShapeStyle(Color.accentColor) : AnyShapeStyle(.primary.opacity(0.4)), width: 2)
                .opacity(isLit || isSnapped ? 1 : 0)
        }
            .frame(width: isColumn ? Self.reach : length, height: isColumn ? length : Self.reach)
            .contentShape(Path(reach))
            .pointerStyle(isColumn ? .columnResize : .rowResize)
            // SwiftUI gives an adjustable action no role on the Mac, so a stepper stands in for VoiceOver.
            .accessibilityRepresentation { VoiceOverStepper(axis: divider.axis, sides: sides, step: step) }
    }

    private var length: CGFloat { divider.isColumn ? line.height : line.width }

    /// Where the handle takes the pointer in its own frame, which for a column is its length below the strip.
    private var reach: CGRect {
        guard divider.isColumn else { return CGRect(x: 0, y: 0, width: length, height: Self.reach) }
        let below = SplitsView.belowStrip(line)
        return CGRect(x: 0, y: below.minY - line.minY, width: Self.reach, height: below.height)
    }

    private func step(_ direction: SplitTree.Direction) {
        guard let split = sides.before?.id else { return }
        controller.step(divider, of: tab, resizing: split, toward: direction)
    }

    /// The stepper VoiceOver reads in the divider's place, with the size of each terminal beside it, such as “54
    /// columns left, 32 columns right”. Only it reads their sizes, so a terminal's new grid doesn't rebuild the line.
    private struct VoiceOverStepper: View {
        let axis: SplitTree.Axis
        let sides: (before: Split?, after: Split?)
        let step: (SplitTree.Direction) -> Void

        var body: some View {
            Stepper("Divider", onIncrement: { step(axis.trailing) }, onDecrement: { step(axis.leading) })
                .accessibilityValue(reading)
        }

        private var reading: String {
            let isColumn = axis == .horizontal
            func size(_ split: Split?, _ side: String) -> String? {
                guard let size = split?.client?.size else { return nil }
                return isColumn ? "\(size.columns) columns \(side)" : "\(size.rows) rows \(side)"
            }
            return [size(sides.before, isColumn ? "left" : "above"), size(sides.after, isColumn ? "right" : "below")]
                .compactMap { $0 }.joined(separator: ", ")
        }
    }

    /// The line along the divider's length, which the hairline, the light and the snap all draw, so its ends are the
    /// same in every look. The pointer still takes the divider along its whole length below the strip.
    private func draw(_ style: some ShapeStyle, width: CGFloat) -> some View {
        let isColumn = divider.isColumn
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
