import AppKit
import SwiftUI

/// The sheet's window: a window with no title bar or buttons that takes the keyboard without bringing Mutation forward,
/// on every Space and over full-screen apps, below the menu bar. It reaches from where the sheet rests up to the top of
/// the screen and holds still while the sheet slides and fades inside it on Core Animation, which moves it on every
/// frame of the display whatever the main thread is doing. A window under it draws the sheet's shadow and lets clicks
/// through to what's under it, as a window's shadow does. It's an AppKit panel because only a nonactivating panel
/// takes the keyboard without bringing the app forward, and SwiftUI's windows have no such style.
final class Sheet: NSPanel {
    /// How far above where it rests the sheet shows, and how opaque.
    struct Place {
        var rise: Double
        var opacity: Double
    }

    /// A window's corner radius.
    static let radius: CGFloat = 16

    private let clip: Clip
    private let shadowWindow = ShadowWindow(contentRect: .zero, styleMask: .borderless, backing: .buffered,
                                            defer: false)
    private let shadow = Shadow()
    /// The sheet's last slide, which Core Animation plays.
    private var slide: Slide?

    init(content: SheetContent, rest: CGRect, under top: CGFloat) {
        let hosting = HostingView(rootView: content)
        hosting.sizingOptions = []
        clip = Clip(content: hosting)
        super.init(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        title = "Quick Terminal"
        for window in [self, shadowWindow] {
            window.level = .floating
            window.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]
            window.hidesOnDeactivate = false
            // It stays where it is when Mutation hides, since it shows over other apps.
            window.canHide = false
            window.isOpaque = false
            window.backgroundColor = .clear
            window.hasShadow = false
            window.isMovable = false
            window.isReleasedWhenClosed = false
            window.animationBehavior = .none
        }
        shadowWindow.ignoresMouseEvents = true
        let above = Above()
        above.wantsLayer = true
        above.addSubview(clip)
        contentView = above
        let under = NSView()
        under.wantsLayer = true
        under.addSubview(shadow)
        shadowWindow.contentView = under
        place(rest, under: top)
    }

    /// Puts the sheet at `rest`, in a window that reaches up to `top`, where it slides in from.
    func place(_ rest: CGRect, under top: CGFloat) {
        let margin = Shadow.margin
        setFrame(CGRect(x: rest.minX, y: rest.minY, width: rest.width, height: top - rest.minY), display: isVisible)
        clip.frame = CGRect(origin: .zero, size: rest.size)
        shadowWindow.setFrame(CGRect(x: rest.minX - margin, y: rest.minY - margin, width: rest.width + 2 * margin,
                                     height: top - rest.minY + margin), display: shadowWindow.isVisible)
        shadow.frame = CGRect(x: 0, y: 0, width: rest.width + 2 * margin, height: rest.height + 2 * margin)
    }

    /// Where the sheet shows on the screen and how opaque in the display frame shown at `time`.
    func shown(at time: CFTimeInterval) -> (frame: CGRect, opacity: Double) {
        let place = place(at: time).place
        return (convertToScreen(clip.frame).offsetBy(dx: 0, dy: place.rise), place.opacity)
    }

    /// Slides the sheet to `rise` above where it rests, or keeps it as high as it shows without one, and fades it to
    /// `opacity`, on `spring`. It goes from where it shows at the speed it's going, or from `start` at rest, and calls
    /// `done` once it's there.
    func move(rise: Double?, opacity: Double, from start: Place? = nil, on spring: Spring, done: (() -> Void)? = nil) {
        let now = CACurrentMediaTime()
        let (from, velocity) = start.map { ($0, Place(rise: 0, opacity: 0)) } ?? place(at: now)
        let slide = Slide(from: from, to: Place(rise: rise ?? from.rise, opacity: opacity), velocity: velocity,
                          spring: spring, begin: now)
        self.slide = slide
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        CATransaction.setCompletionBlock(done)
        for layer in [clip.layer, shadow.layer].compactMap(\.self) {
            layer.transform = CATransform3DMakeTranslation(0, slide.to.rise, 0)
            layer.opacity = Float(slide.to.opacity)
            let values: [(key: String, keyPath: String, value: KeyPath<Place, Double>)] =
                [("rise", "transform.translation.y", \.rise), ("opacity", "opacity", \.opacity)]
            for (key, keyPath, value) in values {
                layer.removeAnimation(forKey: key)
                if let animation = slide.animation(keyPath, of: value) { layer.add(animation, forKey: key) }
            }
        }
        CATransaction.commit()
    }

    /// Where the sheet shows at `time` and how fast it's going.
    private func place(at time: CFTimeInterval) -> (place: Place, velocity: Place) {
        slide?.place(at: time) ?? (Place(rise: 0, opacity: 0), Place(rise: 0, opacity: 0))
    }

    /// Orders the shadow's window in under the sheet's, and out with it.
    override func order(_ place: NSWindow.OrderingMode, relativeTo otherWindow: Int) {
        super.order(place, relativeTo: otherWindow)
        if place == .out {
            removeChildWindow(shadowWindow)
            shadowWindow.orderOut(nil)
        } else if shadowWindow.parent == nil {
            addChildWindow(shadowWindow, ordered: .below)
        }
    }

    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }

    /// The sheet slides in from under the menu bar, where AppKit would otherwise keep a window from going.
    override func constrainFrameRect(_ frameRect: NSRect, to screen: NSScreen?) -> NSRect { frameRect }

    /// VoiceOver outlines the sheet, not the room above it.
    override func accessibilityFrame() -> NSRect { convertToScreen(clip.frame) }

    /// Close in the menu bar, while Mutation is in front, sends the sheet away.
    override func performClose(_ sender: Any?) {
        QuickTerminal.shared.dismiss()
    }

    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        QuickTerminal.shared.performKeyEquivalent(event, in: self) || super.performKeyEquivalent(with: event)
    }

    /// A slide of the sheet on a spring, from where it showed at a time and how fast it was going then, as Core
    /// Animation plays it. Core Animation's spring draws it, and this works out the same curve because nothing else
    /// tells the app where the sheet is: the presentation layer gives no speed for a summon that interrupts a dismiss
    /// to carry on with, and learns a new slide only after the frame commits, later than the benchmark's sample.
    private struct Slide {
        let from: Place, to: Place, velocity: Place
        let spring: Spring
        let begin: CFTimeInterval

        /// Where the sheet shows at `time` and how fast it's going.
        func place(at time: CFTimeInterval) -> (place: Place, velocity: Place) {
            let (rise, riseVelocity) = value(\.rise, at: time), (opacity, opacityVelocity) = value(\.opacity, at: time)
            return (Place(rise: rise, opacity: opacity), Place(rise: riseVelocity, opacity: opacityVelocity))
        }

        /// The animation that plays one of the slide's values, or nil when it doesn't change.
        func animation(_ keyPath: String, of value: KeyPath<Place, Double>) -> CASpringAnimation? {
            let distance = to[keyPath: value] - from[keyPath: value]
            guard abs(distance) > 1e-6 else { return nil }
            let animation = CASpringAnimation(perceptualDuration: spring.duration, bounce: spring.bounce)
            animation.keyPath = keyPath
            animation.fromValue = from[keyPath: value]
            animation.toValue = to[keyPath: value]
            // Core Animation's speed is a share of the distance each second.
            animation.initialVelocity = velocity[keyPath: value] / distance
            animation.beginTime = begin
            animation.fillMode = .backwards
            animation.duration = duration(of: value)
            return animation
        }

        private func value(_ value: KeyPath<Place, Double>, at time: CFTimeInterval) -> (Double, Double) {
            let distance = to[keyPath: value] - from[keyPath: value], elapsed = max(0, time - begin)
            guard abs(distance) > 1e-6, elapsed < duration(of: value) else { return (to[keyPath: value], 0) }
            let speed = velocity[keyPath: value]
            return (from[keyPath: value] + spring.value(target: distance, initialVelocity: speed, time: elapsed),
                    spring.velocity(target: distance, initialVelocity: speed, time: elapsed))
        }

        /// It lasts until it's within a fiftieth of a point, or of full opacity, as the app's springs do.
        private func duration(of value: KeyPath<Place, Double>) -> Double {
            spring.settlingDuration(target: to[keyPath: value] - from[keyPath: value],
                                    initialVelocity: velocity[keyPath: value], epsilon: 0.02)
        }
    }

    /// The window under the sheet's that draws its shadow, which reaches up under the menu bar with it. It only draws,
    /// so accessibility finds nothing in it, as the pointer doesn't.
    private final class ShadowWindow: NSWindow {
        override func constrainFrameRect(_ frameRect: NSRect, to screen: NSScreen?) -> NSRect { frameRect }
        override func isAccessibilityElement() -> Bool { false }
        override func accessibilityHitTest(_ point: NSPoint) -> Any? { nil }
    }

    /// The room above the sheet, where a click is a click outside it and sends it away.
    private final class Above: NSView {
        override func mouseDown(with event: NSEvent) {
            QuickTerminal.shared.dismiss()
        }
    }

    /// The sheet's view.
    private final class HostingView: NSHostingView<SheetContent> {
        /// VoiceOver finds the terminal in the sheet itself, not in a nameless group that spans it.
        override func isAccessibilityElement() -> Bool { false }
    }

    /// The sheet's content in a window's corners, with a window's rim, which fade together.
    private final class Clip: NSView {
        init(content: NSView) {
            super.init(frame: .zero)
            wantsLayer = true
            layerContentsRedrawPolicy = .onSetNeedsDisplay
            // It's away until a summon.
            alphaValue = 0
            layer?.allowsGroupOpacity = true
            content.autoresizingMask = [.width, .height]
            addSubview(content)
        }

        required init?(coder: NSCoder) { nil }

        override var wantsUpdateLayer: Bool { true }

        override func updateLayer() {
            guard let layer else { return }
            layer.cornerRadius = Sheet.radius
            layer.cornerCurve = .continuous
            layer.masksToBounds = true
            layer.borderWidth = 1
            layer.borderColor = Shadow.look(effectiveAppearance).rim
        }
    }

    /// The shadow of a window in front, with a window's outline, drawn once around a hole the sheet covers and
    /// stretched along its sides.
    private final class Shadow: NSView {
        /// How far the shadow reaches past the sheet's sides and bottom.
        static let margin: CGFloat = 80

        override init(frame: NSRect) {
            super.init(frame: frame)
            wantsLayer = true
            layerContentsRedrawPolicy = .onSetNeedsDisplay
            alphaValue = 0
        }

        required init?(coder: NSCoder) { nil }

        /// A window's rim, its outline and how wide it is, and its shadow's parts: how soft each is and how far down
        /// it falls, in points, and how dark it is. A dark window's shadow is darker than a light one's.
        static func look(_ appearance: NSAppearance) -> (rim: CGColor, outline: CGColor, outlineWidth: CGFloat,
                                                          shadows: [(blur: CGFloat, down: CGFloat, opacity: CGFloat)]) {
            if appearance.scheme == .dark {
                return (CGColor(gray: 1, alpha: 0.1), CGColor(gray: 0, alpha: 0.95), 0.6,
                        [(42.5, 18.6, 0.66), (37.5, 11.2, 0.08)])
            }
            return (CGColor(gray: 0, alpha: 0), CGColor(gray: 0, alpha: 0.3), 0.7, [(43, 18, 0.4)])
        }

        override var wantsUpdateLayer: Bool { true }

        override func updateLayer() {
            guard let layer else { return }
            let look = Self.look(effectiveAppearance)
            let scale = window?.backingScaleFactor ?? 2
            // The hole is as small as the sheet gets, so its sides' middles stretch along every sheet.
            let margin = Self.margin, hole = QuickTerminal.minimumHeight, side = 2 * margin + hole
            guard let context = CGContext(data: nil, width: Int(side * scale), height: Int(side * scale),
                                          bitsPerComponent: 8, bytesPerRow: 0,
                                          space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                          bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return }
            context.scaleBy(x: scale, y: scale)
            let sheet = CGRect(x: margin, y: margin, width: hole, height: hole)
            func corners(_ rect: CGRect, _ radius: CGFloat) -> CGPath {
                RoundedRectangle(cornerRadius: radius, style: .continuous).path(in: rect).cgPath
            }
            // A shadow's offset and blur are in pixels.
            for shadow in look.shadows {
                context.saveGState()
                context.setShadow(offset: CGSize(width: 0, height: -shadow.down * scale), blur: shadow.blur * scale,
                                  color: CGColor(gray: 0, alpha: shadow.opacity))
                context.addPath(corners(sheet, Sheet.radius))
                context.fillPath()
                context.restoreGState()
            }
            // The outline lies just outside the sheet's corners.
            context.setFillColor(look.outline)
            let outline = look.outlineWidth
            context.addPath(corners(sheet.insetBy(dx: -outline, dy: -outline), Sheet.radius + outline))
            context.fillPath()
            context.setBlendMode(.clear)
            context.addPath(corners(sheet, Sheet.radius))
            context.fillPath()
            layer.contents = context.makeImage()
            layer.contentsScale = scale
            let middle = (side / 2 - 0.5) / side
            layer.contentsCenter = CGRect(x: middle, y: middle, width: 1 / side, height: 1 / side)
        }
    }
}
