import AppKit
import SwiftUI

/// The card of glass that hangs under a tab once the pointer has rested on it, or beside a tucked float's sliver, with
/// the tab's whole title over its terminal's folder or its page's address. ``Timing`` says which tab's card shows, and
/// this shows it on the window's overlay, so the card fading in, gliding between tabs and fading out never lays out
/// the window's own views.
/// It's the tab's tooltip, so accessibility finds it as a help tag, as it would the system's, and VoiceOver reads the
/// tab.
///
/// It's AppKit because the same card drawn in SwiftUI, on the same overlay, cost the main thread 4 to 7 times the
/// processor time to show, glide and hide, measured in Release on macOS 27.2.
@MainActor package final class TitleCard {
    /// How far below the tabs' capsule the card hangs, how far its text sits inside it, how wide it grows, how far
    /// inside the window it stays, and its corners.
    static let gap: CGFloat = 6, inset: CGFloat = 12, widest: CGFloat = 320, margin: CGFloat = 8, radius: CGFloat = 12

    /// What the card says under the title: a terminal's folder with `~` for home, or a page's address without its
    /// scheme or `www.`.
    nonisolated static func place(of location: Location?) -> String? {
        guard let location else { return nil }
        let text = location.text
        return !location.isFolder && text.hasPrefix("www.") ? String(text.dropFirst(4)) : text
    }

    private let strip: StripMotion
    private let float: FloatMotion
    /// Two cards, so with Reduce Motion one fades out under the tab it leaves as the other fades in under the next.
    private let views: [View]
    private var current = 0
    /// The tab whose card shows, and the tab whose title and place the card follows as they change.
    private var shown: UUID?
    private var observed: UUID?

    init(strip: StripMotion, float: FloatMotion, in overlay: NSView) {
        self.strip = strip
        self.float = float
        views = [View(), View()]
        for view in views {
            overlay.addSubview(view)
            view.warm()
        }
    }

    /// Where the card shows now, if it does, in the overlay's points from its top leading corner.
    var frame: CGRect? { views.first { $0.isShowing }?.frame }

    /// Shows the card the strip says under its tab or beside the float's sliver, where it's going, or lets it go, at
    /// once or fading out. The first show fades in as it drops 4 pt from under the capsule, or slides 4 pt out of the
    /// sliver. Once it shows, it glides to the next tab, or with Reduce Motion cross-fades there.
    func update(atOnce: Bool = false) {
        let view = views[current]
        guard let id = strip.card.tab, !strip.hoversSound, let overlay = view.superview,
              let (tab, anchor, isSliver) = anchor(of: id, in: overlay.bounds.width) else {
            return hide(atOnce: atOnce)
        }
        let reduces = Motion.reducesMotion
        let (title, place) = follow(tab)
        let leaving = shown != nil && shown != id
        if reduces, leaving {
            view.fadeOut()
            current = 1 - current
        }
        let card = views[current]
        let size = card.set(title: title, place: place, least: isSliver ? 0 : anchor.width,
                            crossFading: !card.isHidden && !reduces)
        let bounds = overlay.bounds.insetBy(dx: Self.margin, dy: Self.margin)
        let isLeading = anchor.minX == 0
        let frame = if isSliver {
            CGRect(x: isLeading ? anchor.maxX + Self.gap : anchor.minX - Self.gap - size.width,
                   y: max(bounds.minY, min(anchor.midY - size.height / 2, bounds.maxY - size.height)),
                   width: size.width, height: size.height)
        } else {
            CGRect(x: max(bounds.minX, min(anchor.minX, bounds.maxX - size.width)),
                   y: StripMotion.capsuleY + StripMotion.capsuleHeight + Self.gap,
                   width: size.width, height: size.height)
        }
        if card.isShowing {
            card.move(to: frame, gliding: !reduces)
        } else {
            // With Reduce Motion the card cross-fades from tab to tab in 0.15 s.
            let offset = isSliver ? CGSize(width: isLeading ? -4 : 4, height: 0) : CGSize(width: 0, height: -4)
            card.fadeIn(at: frame, from: offset, over: reduces && leaving ? 0.15 : 0.12)
        }
        shown = id
    }

    /// The tab whose card shows and what the card hangs from: the tab in the strip, or the part of it the capsule
    /// shows when the capsule's end cuts it off, or the float's sliver in a window `width` wide while it's tucked.
    private func anchor(of id: UUID, in width: CGFloat) -> (tab: Tab, frame: CGRect, isSliver: Bool)? {
        if let slot = strip.slot(id) {
            let frame = strip.frame(of: slot).intersection(strip.capsuleFrame.insetBy(dx: StripMotion.inset, dy: 0))
            return frame.isNull ? nil : (slot.tab, frame, false)
        }
        guard let sheet = float.current, sheet.isTucked, sheet.float.tab.id == id else { return nil }
        return (sheet.float.tab, sheet.sliverFrame(in: width), true)
    }

    private func hide(atOnce: Bool) {
        shown = nil
        observed = nil
        for view in views where view.isShowing || atOnce {
            if atOnce { view.hideAtOnce() } else { view.fadeOut() }
        }
    }

    /// The tab's title and place, which the card follows as they change while it shows.
    private func follow(_ tab: Tab) -> (title: String, place: String?) {
        guard observed != tab.id else { return (tab.shownTitle, Self.place(of: tab.focused.location)) }
        let id = tab.id
        observed = id
        return withObservationTracking {
            (tab.shownTitle, Self.place(of: tab.focused.location))
        } onChange: { [weak self] in
            Task { @MainActor in
                guard let self, self.observed == id else { return }
                self.observed = nil
                if self.shown == id { self.update() }
            }
        }
    }

    /// One card: glass over the popover's material, with the title and place on it, and its shadow.
    private final class View: NSView {
        private let material = NSVisualEffectView()
        private let glass = NSGlassEffectView()
        /// What the glass holds, which clips the text to the card while its size moves.
        private let inGlass = FlippedView()
        private let clip = FlippedView()
        /// The title and place, which cross-fade as they change.
        private let text = FlippedView()
        private let title = NSTextField(wrappingLabelWithString: "")
        private let place = NSTextField(labelWithString: "")
        /// Whether the card shows or is fading in, rather than hidden or fading out.
        private(set) var isShowing = false
        /// Counts each fade out, so one that ends after the card has come back leaves it showing.
        private var fades = 0

        override var isFlipped: Bool { true }

        init() {
            super.init(frame: .zero)
            isHidden = true
            alphaValue = 0
            wantsLayer = true
            layer?.cornerRadius = TitleCard.radius
            layer?.cornerCurve = .continuous
            material.material = .popover
            material.blendingMode = .behindWindow
            material.state = .active
            material.wantsLayer = true
            material.layer?.cornerRadius = TitleCard.radius
            material.layer?.cornerCurve = .continuous
            material.layer?.masksToBounds = true
            glass.cornerRadius = TitleCard.radius
            glass.contentView = inGlass
            for view in [material, glass, clip] as [NSView] { view.autoresizingMask = [.width, .height] }
            addSubview(material)
            addSubview(glass)
            clip.wantsLayer = true
            clip.layer?.cornerRadius = TitleCard.radius
            clip.layer?.cornerCurve = .continuous
            clip.layer?.masksToBounds = true
            clip.addSubview(text)
            inGlass.addSubview(clip)
            title.font = .systemFont(ofSize: 13, weight: .medium)
            title.textColor = .labelColor
            title.maximumNumberOfLines = 3
            title.lineBreakMode = .byWordWrapping
            title.cell?.truncatesLastVisibleLine = true
            place.font = .systemFont(ofSize: 12)
            place.textColor = .secondaryLabelColor
            place.lineBreakMode = .byTruncatingMiddle
            for label in [title, place] {
                label.isSelectable = false
                label.setAccessibilityElement(false)
                text.addSubview(label)
            }
        }

        required init?(coder: NSCoder) { nil }

        override func hitTest(_ point: NSPoint) -> NSView? { nil }

        override func layout() {
            super.layout()
            layer?.shadowPath = CGPath(roundedRect: bounds, cornerWidth: TitleCard.radius, cornerHeight: TitleCard.radius,
                                       transform: nil)
        }

        override func isAccessibilityElement() -> Bool { isShowing }
        override func accessibilityRole() -> NSAccessibility.Role? { .helpTag }
        override func accessibilityLabel() -> String? { title.stringValue }
        override func accessibilityValue() -> Any? { place.isHidden ? nil : place.stringValue }

        /// Sets the card's text and lays it out as wide as its longer line, at least `least` and at most 320 pt, and
        /// returns its size. A title too long for that wraps to three lines, and a place too long is cut in the middle.
        /// While the card shows, its text cross-fades in 0.1 s.
        func set(title: String, place: String?, least: CGFloat, crossFading: Bool) -> CGSize {
            if crossFading, title != self.title.stringValue || (place ?? "") != self.place.stringValue {
                let fade = CATransition()
                fade.type = .fade
                fade.duration = 0.1
                text.layer?.add(fade, forKey: "text")
            }
            self.title.stringValue = title
            self.place.stringValue = place ?? ""
            self.place.isHidden = place == nil
            // A label's cell keeps 2 pt beside its text on each side.
            let padding: CGFloat = 2, inset = TitleCard.inset, unbounded = CGFloat.greatestFiniteMagnitude
            let titleSize = self.title.cell!.cellSize(forBounds: CGRect(x: 0, y: 0, width: TitleCard.widest - 2 * inset + 2 * padding,
                                                                        height: unbounded))
            let placeSize = place == nil ? .zero
                : self.place.cell!.cellSize(forBounds: CGRect(x: 0, y: 0, width: unbounded, height: unbounded))
            let longest = max(titleSize.width, placeSize.width) - 2 * padding
            let width = min(TitleCard.widest, max(least, longest + 2 * inset)).rounded(.up)
            let lines = CGRect(x: inset - padding, y: 9, width: width - 2 * inset + 2 * padding,
                               height: titleSize.height.rounded(.up))
            self.title.frame = lines
            self.place.frame = CGRect(x: lines.minX, y: lines.maxY + 2, width: lines.width, height: placeSize.height.rounded(.up))
            let height = (place == nil ? lines.maxY : self.place.frame.maxY) + 9
            text.frame = CGRect(x: 0, y: 0, width: width, height: height)
            return CGSize(width: width, height: height)
        }

        /// Fades in at `frame` over `duration`, moving into it from `offset` away, or with Reduce Motion where it
        /// hangs. A card still fading out fades back in from where it is, and glides to `frame`.
        func fadeIn(at frame: CGRect, from offset: CGSize, over duration: Double) {
            // Drawn once out of sight, the card has no opacity yet and nothing to fade back from.
            let reduces = Motion.reducesMotion, fadingOut = !isHidden && alphaValue > 0
            if !fadingOut {
                prepare()
                alphaValue = 0
                isHidden = false
            }
            if !fadingOut || reduces {
                self.frame = reduces ? frame : frame.offsetBy(dx: offset.width, dy: offset.height)
            }
            isShowing = true
            NSAnimationContext.animate(.easeOut(duration: duration)) {
                animator().alphaValue = 1
                if !fadingOut, !reduces { animator().frame = frame }
            }
            if fadingOut, !reduces { move(to: frame, gliding: true) }
        }

        /// Glides to `frame` with its size, or with Reduce Motion goes there at once.
        func move(to frame: CGRect, gliding: Bool) {
            guard frame != self.frame else { return }
            if gliding {
                NSAnimationContext.animate(.spring(Motion.glide)) { animator().frame = frame }
            } else {
                self.frame = frame
            }
        }

        /// Fades out over 0.15 s where it is, then hides.
        func fadeOut() {
            guard isShowing else { return }
            isShowing = false
            fades += 1
            let fade = fades
            NSAnimationContext.animate(.easeOut(duration: 0.15)) {
                animator().alphaValue = 0
            } completion: { [weak self] in
                MainActor.assumeIsolated {
                    if let self, self.fades == fade, !self.isShowing { self.isHidden = true }
                }
            }
        }

        /// Hides at once, as a press, a keystroke or the window losing focus does.
        func hideAtOnce() {
            isShowing = false
            fades += 1
            alphaValue = 0
            isHidden = true
        }

        /// Draws the card once while it can't be seen, so its first show only sets its text and frame.
        func warm() {
            prepare()
            _ = set(title: "Title", place: "~", least: 0, crossFading: false)
            frame = CGRect(x: 0, y: 0, width: 100, height: 51)
            isHidden = false
            let fade = fades
            after(0.2) { [weak self] in
                if let self, self.fades == fade, !self.isShowing { self.isHidden = true }
            }
        }

        /// Takes the look of the moment as the card shows: glass over the popover's material, the system's material
        /// that the strip's glass lists are frosted with, or with Reduce Transparency or Increase Contrast the theme's
        /// opaque backing with its outline, as every glass surface is, in the window's appearance.
        private func prepare() {
            let opaque = drawBacking()
            material.isHidden = opaque
            glass.isHidden = opaque
            let holder = opaque ? self : inGlass
            if clip.superview !== holder {
                clip.frame = holder.bounds
                holder.addSubview(clip)
            }
            // AppKit owns the layer's shadow, and clears one set on the layer, so the view takes it, 5 pt down.
            let shadow = NSShadow()
            shadow.shadowColor = .black.withAlphaComponent(effectiveAppearance.scheme == .dark ? 0.36 : 0.18)
            shadow.shadowBlurRadius = 12
            shadow.shadowOffset = NSSize(width: 0, height: -5)
            self.shadow = shadow
        }
    }
}

extension TitleCard {
    /// Which tab's card shows as the pointer moves over the strip, or onto a tucked float's sliver, which is a row of
    /// its own with one tab. A rest on a tab brings its card, and while one shows the pointer on another tab sends it
    /// there at once. It goes once the pointer has been off the tabs' row a moment, or at once with a press, a
    /// keystroke, a scroll or the window losing focus.
    @MainActor package final class Timing {
        /// How long the pointer rests on a tab before its card shows, and how long the card waits once the pointer
        /// leaves the tabs' row, so a slip past the edge doesn't lose it.
        package static let rest = 0.5, grace = 0.3

        /// The tab whose card shows.
        package private(set) var tab: UUID?
        /// Called whenever the card comes, goes, moves to another tab or follows its own, and whether it goes at once.
        var onChange: ((_ atOnce: Bool) -> Void)?
        /// The tab under the pointer.
        private var pointed: UUID?
        /// The float's tab while the pointer is on its sliver.
        private var sliver: UUID?
        /// The tab the card was dismissed from, which brings it back only once the pointer has left it.
        private var dismissed: UUID?
        /// Brings the card once the pointer has rested on a tab, or takes it away once it has stayed off the row.
        private var timer: Timer?

        /// Follows the pointer to a tab, to a gap or the hairline on the tabs' row, which keep the card, or off the row.
        func point(at pointed: UUID?, onRow: Bool, moved: Bool, isPressed: Bool) {
            // The strip finds a pointer on the sliver off its row, and leaves the card to the sliver.
            guard sliver == nil || pointed != nil || onRow else { return }
            self.pointed = pointed
            if !isPressed, pointed != dismissed { dismissed = nil }
            let next = pointed == dismissed ? nil : pointed
            if tab != nil {
                if onRow {
                    stop()
                    if let next { show(next) }
                } else if timer == nil {
                    start(Self.grace)
                }
            } else if next != nil {
                if moved || timer == nil { start(Self.rest) }
            } else {
                stop()
            }
        }

        /// Follows the pointer onto a tucked float's sliver, whose tab is `tab`, or off it.
        func point(atSliver tab: UUID?) {
            sliver = tab
            point(at: tab, onRow: tab != nil, moved: true, isPressed: false)
        }

        /// Takes the card away as the float's sliver goes, if the pointer was on it.
        func leaveSliver() {
            guard let sliver else { return }
            self.sliver = nil
            pointed = nil
            dismissed = nil
            stop()
            if tab == sliver { show(nil) }
        }

        /// Has the card follow its tab, which moved.
        func follow() {
            if tab != nil { onChange?(false) }
        }

        /// Takes the card away as its tab closes.
        func leave() { show(nil) }

        /// Takes the card away at once, and keeps it off the tab under the pointer until the pointer has left it.
        package func dismiss() {
            guard tab != nil || timer != nil else { return }
            stop()
            dismissed = pointed
            show(nil, atOnce: true)
        }

        /// Keeps the card off a tab that lands under the pointer until the pointer has left it.
        func keepAway(from tab: UUID) { dismissed = tab }

        private func show(_ next: UUID?, atOnce: Bool = false) {
            guard next != tab else { return }
            tab = next
            onChange?(atOnce)
        }

        private func start(_ seconds: Double) {
            stop()
            let timer = Timer(timeInterval: seconds, repeats: false) { [weak self] _ in
                MainActor.assumeIsolated {
                    guard let self else { return }
                    self.timer = nil
                    // The rest brings the card of the tab under the pointer, and the wait off the row takes it away.
                    self.show(self.tab == nil && self.pointed != self.dismissed ? self.pointed : nil)
                }
            }
            RunLoop.main.add(timer, forMode: .common)
            self.timer = timer
        }

        private func stop() {
            timer?.invalidate()
            timer = nil
        }
    }
}
