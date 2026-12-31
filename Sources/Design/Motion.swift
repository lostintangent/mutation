import AppKit
import SwiftUI

/// The springs every motion in the app rides, from [the design](../../docs/design.md).
package enum Motion {
    /// Tabs making room, closing a gap and settling after a drop.
    static let slide = Spring(duration: 0.35, bounce: 0.15)
    /// The selection moving between tabs.
    static let glide = Spring(duration: 0.25, bounce: 0.10)
    /// A tab leaving its place under the pointer.
    static let lift = Spring(duration: 0.20, bounce: 0.30)
    /// A split's grip growing into its handle and shrinking back.
    static let grow = Spring(duration: 0.20, bounce: 0.10)
    /// Dividers, which never overshoot, because the text beside them would reflow twice.
    package static let settle = Spring(duration: 0.30, bounce: 0)

    /// A change that eases in place over `duration`, which is what every motion becomes with Reduce Motion.
    static func fade(_ duration: Double) -> Spring { Spring(duration: duration, bounce: 0) }

    /// Whether a person turned on Reduce Motion, which leaves only fades.
    package static var reducesMotion: Bool { NSWorkspace.shared.accessibilityDisplayShouldReduceMotion }

    /// The SwiftUI animation that rides a spring, for motions SwiftUI lays out itself. With Reduce Motion there's none,
    /// so edges change at once and only the fades a transition carries play.
    package static func animation(_ spring: Spring) -> Animation? {
        reducesMotion ? nil : .spring(spring)
    }
}

extension Spring {
    /// This spring, or with Reduce Motion a short fade in place.
    var orFade: Spring { Motion.reducesMotion ? Motion.fade(0.15) : self }
}

/// A number on a spring. A new target keeps the velocity it had, as SwiftUI's springs do, so a motion interrupted by
/// the next never restarts or snaps.
package struct SpringValue {
    package private(set) var value: Double
    private(set) var velocity = 0.0
    private(set) var target: Double
    private var spring = Motion.slide

    init(_ value: Double) {
        self.value = value
        target = value
    }

    var isMoving: Bool { value != target || velocity != 0 }

    /// Sends it to `target` on `spring`, or puts it there for nil.
    mutating func move(to target: Double, on spring: Spring?) {
        guard let spring else { return jump(to: target) }
        self.target = target
        self.spring = spring
    }

    /// Starts from `value`, moving at `velocity`, without leaving where it's going.
    mutating func start(at value: Double, velocity: Double = 0) {
        self.value = value
        self.velocity = velocity
    }

    mutating func jump(to value: Double) {
        self.value = value
        target = value
        velocity = 0
    }

    mutating func step(_ seconds: Double) {
        guard isMoving else { return }
        spring.update(value: &value, velocity: &velocity, target: target, deltaTime: seconds)
        // Past a fiftieth of a point, or of full opacity, a spring has nothing left to show.
        if abs(value - target) < 0.02, abs(velocity) < 0.5 { jump(to: target) }
    }
}

/// A rectangle whose four edges each ride a spring, so each side of a canvas moves with the divider beside it.
struct SpringRect {
    private var minX, minY, maxX, maxY: SpringValue

    init(_ rect: CGRect) {
        minX = SpringValue(rect.minX)
        minY = SpringValue(rect.minY)
        maxX = SpringValue(rect.maxX)
        maxY = SpringValue(rect.maxY)
    }

    var value: CGRect {
        CGRect(x: minX.value, y: minY.value, width: max(0, maxX.value - minX.value),
               height: max(0, maxY.value - minY.value))
    }
    var target: CGRect {
        CGRect(x: minX.target, y: minY.target, width: maxX.target - minX.target, height: maxY.target - minY.target)
    }
    var isMoving: Bool { minX.isMoving || minY.isMoving || maxX.isMoving || maxY.isMoving }

    /// Sends each edge to `rect`'s on `spring`, or puts it there for nil.
    mutating func move(to rect: CGRect, on spring: Spring?) {
        minX.move(to: rect.minX, on: spring)
        minY.move(to: rect.minY, on: spring)
        maxX.move(to: rect.maxX, on: spring)
        maxY.move(to: rect.maxY, on: spring)
    }

    /// Sets the rect moving at `velocity` in points a second, as a throw lets it go, without leaving where it's going.
    mutating func fling(_ velocity: CGSize) {
        minX.start(at: minX.value, velocity: velocity.width)
        maxX.start(at: maxX.value, velocity: velocity.width)
        minY.start(at: minY.value, velocity: velocity.height)
        maxY.start(at: maxY.value, velocity: velocity.height)
    }

    mutating func step(_ seconds: Double) {
        minX.step(seconds)
        minY.step(seconds)
        maxX.step(seconds)
        maxY.step(seconds)
    }
}

/// Calls back on every frame of the display a view is on, at that display's rate, and only while asked to.
@MainActor @Observable final class FrameClock: NSObject {
    /// When any clock last stepped its motion, in seconds of the system's uptime, which work that can wait keeps clear
    /// of.
    private(set) static var lastFrame: TimeInterval = 0
    /// Counts the frames, so a view that follows a motion draws each one.
    var frames = 0
    @ObservationIgnored private var link: CADisplayLink?
    @ObservationIgnored private var last: CFTimeInterval = 0
    /// Steps the motion by a number of seconds, and returns whether anything still moves.
    @ObservationIgnored private let frame: (Double) -> Bool
    /// The seconds between the display's frames.
    @ObservationIgnored private(set) var interval = 1.0 / 60

    init(_ frame: @escaping (Double) -> Bool) {
        self.frame = frame
    }

    /// Follows the display `view` is on. A view without a window stops the clock.
    func attach(to view: NSView?) {
        link?.invalidate()
        link = nil
        guard let view, let window = view.window else { return }
        if let screen = window.screen { interval = 1 / Double(max(1, screen.maximumFramesPerSecond)) }
        let link = view.displayLink(target: self, selector: #selector(tick))
        link.isPaused = true
        link.add(to: .main, forMode: .common)
        self.link = link
    }

    /// Whether the clock has a display to follow, without which nothing it drives would move.
    var isAttached: Bool { link != nil }

    /// Whether the clock steps on the display's next frame.
    var isRunning: Bool { link?.isPaused == false }

    func start() {
        guard let link, link.isPaused else { return }
        last = 0
        link.isPaused = false
    }

    /// Starts the clock with a step now, in the frame of the change that started it, rather than on the display's next.
    func startNow() {
        if !isRunning { _ = frame(interval) }
        start()
    }

    @objc private func tick(_ link: CADisplayLink) {
        Self.lastFrame = ProcessInfo.processInfo.systemUptime
        let now = link.targetTimestamp
        interval = link.targetTimestamp - link.timestamp
        let seconds = last == 0 ? interval : min(1.0 / 30, now - last)
        last = now
        frames &+= 1
        if !frame(seconds) { link.isPaused = true }
    }
}
