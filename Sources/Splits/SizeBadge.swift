import AppKit
import SwiftUI
import Thrush

/// A terminal's size in columns and rows, such as 54 × 32, on glass in the middle of its grid while a divider or the
/// window's edge is dragged. It's AppKit glass on the window's overlay, for the title card's measured reason: the same
/// glass drawn in SwiftUI cost the main thread several times as much to show and fade. Its text is a layer, so a new
/// size changes a layer and asks nothing of AppKit's layout, and it follows its terminal by its layer too. It fades in
/// over 0.1 s, and out over 0.25 s once the size has held for 0.6 s. The window keeps a few, and each shows whichever
/// terminal needs it.
final class SizeBadge: NSView {
    private static let font = NSFont.monospacedSystemFont(ofSize: 13, weight: .medium)
    /// The width of each character, all alike in SF Mono, and the height of a line.
    private static let advance = ("0" as NSString).size(withAttributes: [.font: font]).width
    private static let lineHeight = (font.ascender - font.descender + font.leading).rounded(.up)

    /// The split whose size the badge shows, or showed last.
    var split: UUID?
    private let glass = NSGlassEffectView()
    private let text = CATextLayer()
    /// Where the badge's middle is, in its superview's points.
    private var middle = CGPoint.zero
    /// Fades the badge out once its size has held, and starts again with each change.
    private var hold: Timer?

    init() {
        super.init(frame: .zero)
        isHidden = true
        alphaValue = 0
        wantsLayer = true
        layer?.cornerCurve = .continuous
        let content = NSView()
        content.wantsLayer = true
        glass.contentView = content
        addSubview(glass)
        text.font = Self.font
        text.fontSize = Self.font.pointSize
        text.alignmentMode = .center
        // The text draws a new size when the frame commits, outside `show`'s transaction, so without this its old
        // digits would crossfade into the new ones.
        text.actions = ["contents": NSNull()]
        setAccessibilityElement(false)
    }

    required init?(coder: NSCoder) { nil }

    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    /// Reads a size with its middle at `center`, fading in if it was hidden, and fades out once the size holds.
    func show(_ size: Terminal.Size, at center: CGPoint) {
        let string = "\(size.columns) × \(size.rows)"
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        if isHidden { prepare() }
        if text.string as? String != string {
            text.string = string
            measure(string.count)
        }
        self.center(at: center)
        CATransaction.commit()
        if isHidden {
            isHidden = false
            fade(to: 1, over: 0.1)
        }
        // Each change only pushes the hold's end back, rather than making a timer.
        if let hold, hold.isValid {
            hold.fireDate = Date(timeIntervalSinceNow: 0.6)
        } else {
            let hold = Timer(timeInterval: 0.6, repeats: false) { [weak self] _ in
                MainActor.assumeIsolated { self?.fade(to: 0, over: 0.25) }
            }
            RunLoop.main.add(hold, forMode: .common)
            self.hold = hold
        }
    }

    /// Draws the badge once while it can't be seen, so its first show in a drag only sets its text.
    func warm() {
        prepare()
        text.string = "0 × 0"
        measure(5)
        isHidden = false
        WindowController.after(0.2) { [weak self] in
            if let self, self.alphaValue == 0 { self.isHidden = true }
        }
    }

    /// Hides the badge at once, as a size that changes other than by a drag does.
    func hide() {
        hold?.invalidate()
        alphaValue = 0
        isHidden = true
    }

    /// Puts the badge's middle at a point in its superview. A hidden badge moves its frame there, and a shown one
    /// moves only its layer, since moving its frame at each step of a drag had AppKit lay out and commit the overlay
    /// again, at about half a millisecond a frame.
    func center(at point: CGPoint) {
        middle = point
        let origin = CGPoint(x: (point.x - frame.width / 2).rounded(), y: (point.y - frame.height / 2).rounded())
        if isHidden {
            if frame.origin != origin { setFrameOrigin(origin) }
            layer?.transform = CATransform3DIdentity
            return
        }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        layer?.transform = CATransform3DMakeTranslation(origin.x - frame.minX, origin.y - frame.minY, 0)
        CATransaction.commit()
    }

    /// Sizes the badge as a capsule around a number of characters, keeping its middle where it was.
    private func measure(_ characters: Int) {
        let width = (Self.advance * CGFloat(characters)).rounded(.up)
        let size = CGSize(width: width + 24, height: Self.lineHeight + 12)
        guard frame.size != size else { return }
        setFrameSize(size)
        center(at: middle)
        glass.frame = bounds
        glass.cornerRadius = size.height / 2
        layer?.cornerRadius = size.height / 2
        text.frame = CGRect(x: 12, y: 6, width: width, height: Self.lineHeight)
    }

    /// Takes the look of the moment as the badge shows: glass, or the theme's backing and rim where the system reduces
    /// transparency or increases contrast, as every glass surface in the app does, in the window's appearance.
    private func prepare() {
        let workspace = NSWorkspace.shared
        let opaque = workspace.accessibilityDisplayShouldReduceTransparency
            || workspace.accessibilityDisplayShouldIncreaseContrast
        glass.isHidden = opaque
        if let holder = opaque ? layer : glass.contentView?.layer, text.superlayer !== holder {
            holder.addSublayer(text)
        }
        text.contentsScale = window?.backingScaleFactor ?? 2
        let scheme: ColorScheme = effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua ? .dark : .light
        let theme = Gallery.shared.inUse
        effectiveAppearance.performAsCurrentDrawingAppearance {
            text.foregroundColor = NSColor.labelColor.cgColor
        }
        layer?.backgroundColor = opaque ? NSColor(theme.backing(scheme)).cgColor : nil
        layer?.borderWidth = opaque ? 1 : 0
        layer?.borderColor = NSColor(theme.original(scheme).palette.ansi[8]).withAlphaComponent(0.55).cgColor
    }

    private func fade(to alpha: CGFloat, over duration: Double) {
        NSAnimationContext.runAnimationGroup { context in
            context.duration = duration
            context.timingFunction = CAMediaTimingFunction(name: alpha > 0 ? .easeOut : .easeIn)
            animator().alphaValue = alpha
        } completionHandler: { [weak self] in
            MainActor.assumeIsolated {
                // A badge shown again on its way out stays.
                if let self, self.alphaValue == 0 { self.isHidden = true }
            }
        }
    }
}
