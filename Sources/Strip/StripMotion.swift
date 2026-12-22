import AppKit
import SwiftUI

/// Where a window's tabs, selection and capsule are on the strip, and where they're going.
///
/// The window's tabs say what the strip holds, and ``sync(width:)`` lays it out again whenever they change. Every
/// place rides a spring, so the strip draws where things are while clicks land where they're going, which is what
/// lets a person close several tabs in a row without waiting for any of them. The model knows the strip's geometry,
/// and the view only draws it.
@MainActor @Observable package final class StripMotion {
    package static let height: CGFloat = 52
    static let capsuleX: CGFloat = 92
    static let capsuleY: CGFloat = 8
    static let capsuleHeight: CGFloat = 36
    /// How far the tabs sit inside their capsule.
    static let inset: CGFloat = 4
    static let tabsX = capsuleX + inset
    static let tabsY = capsuleY + inset
    static let tabHeight: CGFloat = 28
    /// A tab's width while the row has room for every tab at it.
    static let tabWidth: CGFloat = 140
    /// The width a full row narrows its tabs to before they scroll.
    static let leastTabWidth: CGFloat = 100
    /// The least width a tab shows its shortcut at, which is more than the least a tab narrows to, so a tab cut at a
    /// scrolled end never shows a shortcut without its title.
    static let shortcutWidth: CGFloat = 120
    static let pinnedWidth: CGFloat = 34
    static let tabSpacing: CGFloat = 2
    /// What the line after the pinned tabs adds to the gap there.
    static let hairline: CGFloat = 9
    /// The space between the capsule, New Tab, what the selected tab offers and the corner's capsule.
    static let spacing: CGFloat = 8
    static let newTabWidth: CGFloat = 60
    /// The corner's capsule, which holds Settings' button and the palette's.
    static let cornerWidth: CGFloat = 64
    /// How far what the selected tab offers ends from the window's trailing edge, past the corner's capsule.
    static let offeredInset = spacing + cornerWidth + spacing
    /// The least empty row between New Tab and what the trailing end starts with, which always drags the window.
    static let leastGap: CGFloat = 40
    /// The location field's width at the trailing end.
    static let fieldWidth: CGFloat = 300
    /// How far tabs fade out where they run past an end of their capsule.
    package static let fade: CGFloat = 24
    /// How fast a tab held at a faded end scrolls the row toward it, in points a second, once it's that far in.
    static let heldScrollSpeed: Double = 480
    /// How far a pressed tab travels before it lifts.
    static let liftDistance: CGFloat = 4
    /// How far past the strip, above or below it or past the window's side, a dragged tab leaves the capsule.
    static let tearDistance: CGFloat = 24

    /// A tab's place on the strip.
    @MainActor @Observable package final class Slot: Identifiable {
        package let id: UUID
        let tab: Tab
        package var x: SpringValue
        package var width = SpringValue(0)
        /// How much of its icon and title show, which fade as it opens and closes.
        var ink: SpringValue
        package internal(set) var isPinned: Bool
        var isClosing = false
        /// The width a closing tab keeps while it fades in place, with Reduce Motion, as the rest move at once.
        package var fadeWidth: Double?
        /// Whether its title looks selected. The tab the selection leaves keeps that look until the wash is halfway to
        /// the next, which by then has grown in if it's new, so every frame shows one selected tab.
        fileprivate(set) var looksSelected = false

        init(_ tab: Tab, x: Double = 0, ink: Double = 1) {
            id = tab.id
            self.tab = tab
            self.x = SpringValue(x)
            self.ink = SpringValue(ink)
            isPinned = tab.isPinned
        }

        fileprivate var isMoving: Bool { x.isMoving || width.isMoving || ink.isMoving }

        fileprivate func step(_ seconds: Double) {
            if x.isMoving { x.step(seconds) }
            if width.isMoving { width.step(seconds) }
            if ink.isMoving { ink.step(seconds) }
        }
    }

    /// The window whose tabs the strip shows.
    let window: Window
    /// Every tab the strip draws, those closing included.
    package private(set) var slots: [Slot] = []
    /// The tabs the window still has.
    var live: [Slot] { slots.filter { !$0.isClosing } }
    /// A tab's place, or nil once it's closing or gone.
    func slot(_ id: UUID) -> Slot? { slots.first { $0.id == id && !$0.isClosing } }
    private(set) var selection: UUID?
    package private(set) var selectionX = SpringValue(0)
    package private(set) var selectionWidth = SpringValue(0)
    /// Whether the window has one tab, which draws no fill, since the capsule around it already says it's the tab.
    private(set) var hasOneTab = true
    /// The width each tab that isn't pinned takes, as the last layout left it.
    private var tabsWidth = Double(tabWidth)
    /// The width the tabs keep after a click closes one, while the pointer stays on their row, so the next close
    /// button comes under it.
    private var keptWidth: Double?
    /// The tab the selection is leaving and its tint, and how far the wash has turned to the selected tab's.
    private(set) var selectionFrom: UUID?
    private(set) var washFrom: Tint?
    private(set) var wash = SpringValue(1)
    /// How wide the tabs are together, which the capsule wraps up to the room it has.
    private(set) var content = SpringValue(0)
    /// How far the tabs after the pinned ones have scrolled.
    package private(set) var scroll = SpringValue(0)
    /// Where the tabs after the pinned ones begin, past the pinned tabs and their line, which hold the capsule's
    /// leading end.
    private(set) var lead = SpringValue(0)
    /// Whether the selected tab is pinned, which says how far the fill has scrolled.
    package private(set) var selectsPinned = false
    private(set) var width: Double = 0
    /// The tab under the pointer, which shows its close button.
    private(set) var hover: UUID?
    /// Whether the pointer is on the hovered tab's sound button, which shows its circle.
    private(set) var hoversSound = false
    /// The button under the pointer, which shows a hovered tab's fill.
    private(set) var hoveredButton: Button?
    /// The list open under the strip.
    var list: List?
    /// Whether Settings opened on its first row, as ⌘, opens it, rather than on none, as the gear does.
    var listSelectsFirst = false
    /// The tab a person is dragging, and where.
    private(set) var held: UUID?
    private(set) var heldX: Double = 0
    /// Where the pointer holds the held tab.
    private var heldPoint = CGPoint.zero
    /// The tab that lifted last, and how far it's lifted, which falls back to nothing after a drop.
    private(set) var lifted: UUID?
    private(set) var lift = SpringValue(0)
    /// The tab pulled out of the strip, which keeps no width in it while it's in hand.
    private(set) var torn: UUID?
    /// The gap the strip opens for a tab in hand over it.
    @ObservationIgnored private(set) var gap: Gap?
    /// How wide the row keeps what the selected tab offers at its trailing end: a page's capsule in a window that holds
    /// a page in any tab or split, and a local address's globe in a window of only terminals. It widens on Slide as
    /// the window's first page opens and narrows as its last one closes.
    private(set) var offerWidth = SpringValue(0)
    /// How wide the location field draws, which is 0 while it's closed. It grows out of the trailing end on Glide as
    /// it opens and goes back into it as it closes, and the tabs make room for it on the same spring.
    private(set) var field = SpringValue(0)
    /// Counts the fields opened while the last was still closing, each a new field that takes the keyboard. The view
    /// mounts a field that opens from closed before the strip follows the window, so that one keeps its identity.
    private(set) var fieldOpenings = 0
    /// Where SwiftUI put the trailing end's controls, which take their own clicks.
    @ObservationIgnored var trailingFrame = CGRect.zero
    /// The tab whose title card shows. A rest on a tab brings it, and while it shows the pointer on another tab sends
    /// it there at once. It goes once the pointer has been off the tabs' row a moment, or at once with a press, a
    /// keystroke, a scroll or the window losing focus.
    @ObservationIgnored package private(set) var card: UUID?
    /// The tab a press, a keystroke, a scroll or the window losing focus took the card from, which brings it back only
    /// once the pointer has left it.
    @ObservationIgnored private var dismissed: UUID?
    /// Brings the card once the pointer has rested on a tab, or takes it away once the pointer has stayed off the row.
    @ObservationIgnored private var cardTimer: Timer?
    /// Called whenever the card comes, goes, moves to another tab or follows its own, and whether it goes at once.
    @ObservationIgnored var onCard: ((_ atOnce: Bool) -> Void)?

    @ObservationIgnored private var pointer: CGPoint?
    /// Set when a tab arrives until the pointer moves, so a second click on New Tab can't close the new tab.
    @ObservationIgnored private var quiet = false
    /// The pressed tab, where the press was, how far into the tab, and the tab the window showed before it.
    @ObservationIgnored private var press: (id: UUID, point: CGPoint, grab: Double, shown: UUID)?
    @ObservationIgnored private(set) var clock: FrameClock!
    /// Called whenever the tabs' places change, for what follows them, such as tooltips.
    @ObservationIgnored var onLayout: (() -> Void)?

    /// The strip's buttons: New Tab's `plus` opens a terminal, its chevron opens New Tab's list, and the corner's
    /// `command` and `gearshape` open and close the palette and Settings.
    enum Button: CaseIterable {
        case newTab, newTabList, palette, settings

        /// What it does, as its tooltip says it.
        var help: String {
            switch self {
            case .newTab: "New Tab"
            case .newTabList: "More ways to open a tab"
            case .palette: "Command Palette"
            case .settings: "Settings"
            }
        }

        /// The list that hangs under it.
        var list: List? {
            switch self {
            case .newTab, .newTabList: .newTab
            case .settings: .settings
            case .palette: nil
            }
        }
    }

    /// The lists that hang under the strip, one at a time: New Tab's, and Settings under the corner's capsule.
    enum List { case newTab, settings }

    /// A gap for a tab in hand, before the tab at `index` among the ones the strip shows, and where it's going.
    struct Gap {
        let index: Int
        let isPinned: Bool
        var place = (x: 0.0, width: 0.0)
    }

    init(window: Window) {
        self.window = window
        clock = FrameClock { [weak self] seconds in self?.step(seconds) ?? false }
    }

    /// Follows the display the strip is on, and stops once the strip leaves its window.
    func attach(to view: NSView) {
        clock.attach(to: view)
        if isMoving { clock.start() }
    }

    // MARK: Geometry

    /// The most width the tabs take before they scroll: the row less the window buttons, New Tab and what the trailing
    /// end keeps, which is the least gap, what the selected tab offers and the corner's capsule, or the location field
    /// while it's open. On a short row the tabs keep the pinned tabs and one more while the gap closes and what's
    /// offered shortens to its least, and then give up the rest.
    var room: Double { room(field: field.target, offer: offerWidth.target, lead: lead.target) }

    private func room(field: Double, offer: Double, lead: Double) -> Double {
        let row = width - Self.capsuleX - 2 * Self.inset - Self.spacing - Self.newTabWidth
        let kept = max(Self.leastGap + offer, Self.spacing + field) + Self.offeredInset
        let least = Self.spacing + min(offer, PageControls.compactWidth) + Self.offeredInset
        return max(0, row - kept, min(lead + Self.leastTabWidth, row - least) - field)
    }

    /// The room the tabs have now, beside the field and what's offered as wide as they draw.
    private var shownRoom: Double { room(field: field.value, offer: offerWidth.value, lead: lead.value) }

    /// How far tabs have scrolled as they draw, pinned or not, or where they're going with `going`. The pinned tabs
    /// hold the capsule's leading end, and scroll only as far as a row too short for them and one more tab needs, and
    /// no further than their own width.
    package func scrolled(isPinned: Bool, going: Bool = false) -> Double {
        let scroll = going ? scroll.target : scroll.value
        guard isPinned else { return scroll }
        let lead = going ? lead.target : lead.value
        return min(scroll, Self.pinnedLimit(lead: lead, room: going ? room : shownRoom))
    }

    /// How far the pinned tabs scroll at most, before the tabs after them begin.
    private static func pinnedLimit(lead: Double, room: Double) -> Double {
        min(lead, max(0, lead + leastTabWidth - room))
    }

    /// Where the tabs after the pinned ones begin in the capsule as they draw, and how far they fade at each end they
    /// run past. A fade grows in over the first 24 pt of scroll, and gives way where the capsule is too short to show
    /// the selected tab whole between two.
    var fades: (start: Double, leading: Double, trailing: Double) {
        let pinned = scrolled(isPinned: true)
        let start = lead.value - pinned
        let fade = fadeWidth(around: capsuleWidth - start)
        return (start, min(fade, scroll.value - pinned), min(fade, max(0, scrollLimit - scroll.value)))
    }

    /// How far tabs fade in a scrolling part of the capsule this wide.
    private func fadeWidth(around width: Double) -> Double { min(Self.fade, max(0, (width - Self.leastTabWidth) / 2)) }

    /// How wide the capsule draws now, which leaves room for the field as wide as it draws.
    package var capsuleWidth: Double { Self.capsule(around: min(content.value, shownRoom)) }

    /// The capsule's width around tabs this wide, whose padding closes with them, so a window whose only tab is in
    /// hand keeps no sliver of glass.
    private static func capsule(around tabs: Double) -> Double { max(0, tabs) + min(max(0, tabs), 2 * inset) }
    /// How far the tabs can scroll now.
    var scrollLimit: Double { max(0, content.value - shownRoom) }
    var newTabX: Double { Self.capsuleX + capsuleWidth + Self.spacing }

    /// Where a tab is going, in the strip's coordinates, which is where it takes clicks.
    package func frame(of slot: Slot) -> CGRect {
        CGRect(x: Self.tabsX + slot.x.target - scrolled(isPinned: slot.isPinned, going: true), y: Self.tabsY,
               width: slot.width.target, height: Self.tabHeight)
    }

    /// Where the tabs' capsule rests, as the last layout left it. ``capsuleFrame`` works that out from springs that step on
    /// every frame of a Slide, so a view that only needs where the capsule rests reads this and runs once a layout.
    private(set) var restingCapsuleFrame = CGRect.zero

    /// Where the tabs show, with the capsule's padding, where they're going.
    package var capsuleFrame: CGRect {
        CGRect(x: Self.capsuleX, y: Self.capsuleY, width: Self.capsule(around: min(content.target, room)),
               height: Self.capsuleHeight)
    }

    /// Where the gap for a tab in hand is going.
    var gapFrame: CGRect? {
        guard let gap else { return nil }
        return CGRect(x: Self.tabsX + gap.place.x - scrolled(isPinned: gap.isPinned, going: true), y: Self.tabsY,
                      width: gap.place.width, height: Self.tabHeight)
    }

    var newTabFrame: CGRect { Self.newTab(after: capsuleFrame) }

    /// Where New Tab sits after the tabs' capsule.
    static func newTab(after capsule: CGRect) -> CGRect {
        CGRect(x: capsule.maxX + spacing, y: capsuleY, width: newTabWidth, height: capsuleHeight)
    }

    /// The corner's capsule, which holds the row's trailing corner.
    var cornerFrame: CGRect {
        CGRect(x: width - Self.spacing - Self.cornerWidth, y: Self.capsuleY, width: Self.cornerWidth,
               height: Self.capsuleHeight)
    }

    /// Where a button takes clicks: New Tab's `plus` as a circle's worth of its capsule and its chevron the rest, and
    /// the palette's and Settings' half the corner's each.
    func frame(of button: Button) -> CGRect {
        switch button {
        case .newTab: newTabFrame.divided(atDistance: Self.capsuleHeight, from: .minXEdge).slice
        case .newTabList: newTabFrame.divided(atDistance: Self.capsuleHeight, from: .minXEdge).remainder
        case .palette: cornerFrame.divided(atDistance: Self.cornerWidth / 2, from: .minXEdge).slice
        case .settings: cornerFrame.divided(atDistance: Self.cornerWidth / 2, from: .minXEdge).remainder
        }
    }

    func button(at point: CGPoint) -> Button? { Button.allCases.first { frame(of: $0).contains(point) } }

    /// The tab under a point, by where tabs are going. A tab scrolled under the pinned ones takes no clicks there.
    func slot(at point: CGPoint) -> Slot? {
        let visible = capsuleFrame.insetBy(dx: Self.inset, dy: 0)
        guard visible.contains(point) else { return nil }
        let start = Self.capsuleX + lead.target - scrolled(isPinned: true, going: true)
        return live.first {
            let frame = frame(of: $0)
            return frame.minX <= point.x && point.x < frame.maxX && ($0.isPinned || point.x >= start)
        }
    }

    /// Where a tab's close button takes clicks, around the icon it replaces.
    package func closeFrame(of slot: Slot) -> CGRect {
        let frame = frame(of: slot)
        return CGRect(x: frame.minX + 3, y: frame.minY, width: 28, height: frame.height)
    }

    /// Whether a tab shows its sound button: while a page in it plays sound or every split in it is muted. A pinned tab
    /// has none, since a click on it selects it, and neither has a tab whose title is a field.
    func hasSoundButton(_ slot: Slot) -> Bool {
        !slot.isPinned && (slot.tab.isPlayingSound || slot.tab.isMuted) && window.renaming != slot.id
    }

    /// Where a tab's sound button takes clicks, whether or not it shows: the 22 pt circle around its 16 pt bars, which
    /// sit before its shortcut, inside the label's 9 pt padding with the label's 6 pt between them.
    func soundFrame(of slot: Slot) -> CGRect {
        let frame = frame(of: slot)
        let center = frame.maxX - 9 - (shortcut(slot) == nil ? 0 : Self.shortcutTextWidth + 6) - 8
        return CGRect(x: center - 11, y: frame.midY - 11, width: 22, height: 22)
    }

    /// How wide a tab's shortcut is, ⌘ and a digit, all of which are as wide as each other.
    private static let shortcutTextWidth = NSAttributedString(
        string: "⌘1", attributes: [.font: NSFont.monospacedDigitSystemFont(ofSize: 12, weight: .regular)]).size().width

    /// The number ⌘ selects a tab with, 1 through 8 or 9 for the last, which the tab shows at its end. A pinned tab,
    /// a window's only tab, a tab pulled off the strip and a tab narrower than 120 pt show none.
    func shortcut(_ slot: Slot) -> Int? {
        guard !slot.isPinned, !hasOneTab, slot.id != torn, slot.width.target >= Self.shortcutWidth,
              let index = window.tabs.firstIndex(where: { $0.id == slot.id }) else { return nil }
        return index < 8 ? index + 1 : index == window.tabs.count - 1 ? 9 : nil
    }

    /// Whether a tab shows a close button under the pointer. A pinned tab has none, and neither has a window's
    /// last tab.
    func canClose(_ slot: Slot) -> Bool {
        !slot.isPinned && live.count > 1
    }

    // MARK: Following the window

    /// Lays the strip out again for the window's tabs, selection and location field. New tabs grow from the tab before
    /// them, except the one `landing` in the gap, closed ones close up, and a new selection and the field glide. The
    /// tabs slide when they're `sliding`, as they do when one leaves the strip or comes back.
    func sync(width: Double, landing: UUID? = nil, sliding: Bool = false) {
        let reduces = Motion.reducesMotion
        let fieldWidth = window.isLocating ? Self.fieldWidth : 0
        let located = field.target != fieldWidth
        if located {
            // The field grows out of the trailing end's controls, or out of a circle where there are none. With Reduce
            // Motion it comes and goes at its own width.
            if window.isLocating {
                if field.isMoving {
                    fieldOpenings += 1
                } else {
                    field.jump(to: max(Self.capsuleHeight, trailingFrame.width))
                }
            }
            if reduces { field.jump(to: fieldWidth) } else { field.move(to: fieldWidth, on: Motion.glide) }
        }
        let offer = window.holdsPage ? PageControls.width : Self.capsuleHeight
        let offering = offerWidth.target != offer
        if offering {
            if reduces || slots.isEmpty {
                offerWidth.jump(to: offer)
            } else {
                offerWidth.move(to: offer, on: Motion.slide)
            }
        }
        guard !slots.isEmpty else {
            slots = window.tabs.map { Slot($0) }
            selection = window.selection
            self.width = width
            return relayout(nil)
        }
        var changed = false
        let live = Set(window.tabs.map(\.id))
        for slot in slots where !slot.isClosing && !live.contains(slot.id) {
            slot.isClosing = true
            slot.ink.move(to: 0, on: Motion.fade(reduces ? 0.15 : 0.1))
            if reduces { slot.fadeWidth = slot.width.value }
            if slot.id == press?.id { press = nil }
            if slot.id == torn { torn = nil }
            if slot.id == held {
                // A tab that closes mid-drag fades where it was dragged, and the press is over.
                slot.x.start(at: heldX)
                held = nil
                lifted = nil
                lift.jump(to: 0)
            }
            changed = true
        }

        let existing = Dictionary(uniqueKeysWithValues: slots.map { ($0.id, $0) })
        var ordered: [Slot] = []
        for tab in window.tabs {
            if let slot = existing[tab.id] {
                if slot.isClosing {
                    // ⇧⌘T brings back a tab that's still closing, which grows back from where it is.
                    slot.isClosing = false
                    slot.fadeWidth = nil
                    slot.ink.move(to: 1, on: Motion.fade(reduces ? 0.15 : 0.2))
                    changed = true
                }
                if slot.isPinned != tab.isPinned {
                    carry(&slot.x, from: slot.isPinned)
                    slot.isPinned = tab.isPinned
                    changed = true
                }
                ordered.append(slot)
            } else if let gap, tab.id == landing {
                // A tab dropped in the strip takes the gap opened for it. A drag is a press, so the tab keeps its title
                // card away until the pointer leaves it, as a press does.
                let slot = Slot(tab, x: gap.place.x)
                slot.width.jump(to: gap.place.width)
                self.gap = nil
                dismissed = tab.id
                ordered.append(slot)
                changed = true
            } else {
                // A new tab grows from no width at the trailing edge of the one before it, moving as that edge does.
                let before = ordered.last
                let slot = Slot(tab, x: before.map { $0.x.value + $0.width.value + Self.tabSpacing } ?? 0, ink: 0)
                slot.x.start(at: slot.x.value, velocity: (before?.x.velocity ?? 0) + (before?.width.velocity ?? 0))
                slot.ink.move(to: 1, on: Motion.fade(reduces ? 0.15 : 0.2))
                quiet = true
                ordered.append(slot)
                changed = true
            }
        }
        // A closing tab keeps its place among the rest while it closes.
        var previous: UUID?
        for slot in slots {
            if slot.isClosing {
                let index = previous.flatMap { id in ordered.firstIndex { $0.id == id } }.map { $0 + 1 } ?? 0
                ordered.insert(slot, at: index)
            }
            previous = slot.id
        }
        if !changed, ordered.map(\.id) != slots.map(\.id) { changed = true }
        if changed { slots = ordered }

        var selected = false
        if selection != window.selection {
            // The selection leaves the tab that looks selected, which is still the one it was leaving until halfway.
            if wash.value >= 0.5 {
                selectionFrom = selection
                washFrom = slots.first { $0.id == selection }?.tab.shownColor
            }
            wash.jump(to: 0)
            wash.move(to: 1, on: reduces ? Motion.fade(0.15) : Motion.glide)
            selection = window.selection
            selected = true
        }
        let resized = width != self.width
        if resized { self.width = width }
        if changed || sliding || offering {
            relayout(Motion.slide)
        } else if selected || located {
            relayout(Motion.glide)
        } else if resized {
            relayout(nil)
        }
    }

    /// Gives the selected look to the tab the wash is nearer. Only a tab whose look changes is written, so the wash's
    /// other frames rerun no tab.
    private func turnLook() {
        let looks = wash.value < 0.5 ? selectionFrom : selection
        for slot in slots where slot.looksSelected != (slot.id == looks) { slot.looksSelected = slot.id == looks }
    }

    /// Sends every tab, the selection and the capsule to their places on `spring`, or puts them there for nil. A place
    /// that holds isn't written, so a resize reruns no tab that stays where it was.
    private func relayout(_ spring: Spring?) {
        defer { turnLook() }
        let spring = Motion.reducesMotion ? nil : spring
        func go<Root: AnyObject>(_ root: Root, _ value: ReferenceWritableKeyPath<Root, SpringValue>, _ target: Double) {
            guard root[keyPath: value].isMoving || root[keyPath: value].target != target else { return }
            if let spring {
                root[keyPath: value].move(to: target, on: spring)
            } else {
                root[keyPath: value].jump(to: target)
            }
        }
        let live = live.filter { $0.id != torn }
        // The gap for a tab in hand counts as one more tab.
        let count = live.count + (gap == nil ? 0 : 1)
        let pinned = live.count { $0.isPinned } + (gap?.isPinned == true ? 1 : 0)
        let unpinned = count - pinned
        let separator = pinned > 0 && unpinned > 0 ? Self.hairline : 0
        let leading = Double(pinned) * (Self.pinnedWidth + Self.tabSpacing) + separator
        // The tabs share the row at one width while it's under 140 pt, down to 100 pt, and scroll only past that.
        let fixed = Double(pinned) * Self.pinnedWidth + Double(max(0, count - 1)) * Self.tabSpacing + separator
        let room = room(field: field.target, offer: offerWidth.target, lead: leading)
        let shared = unpinned > 0 ? (room - fixed) / Double(unpinned) : Self.tabWidth
        tabsWidth = min(keptWidth ?? Self.tabWidth, max(Self.leastTabWidth, min(Self.tabWidth, shared)))

        var x = 0.0
        var afterPinned = false
        /// Takes the next place along the row, after the line that ends the pinned tabs.
        func next(isPinned: Bool) -> (x: Double, width: Double) {
            if afterPinned, !isPinned { x += separator }
            afterPinned = isPinned
            let place = (x: x, width: isPinned ? Self.pinnedWidth : tabsWidth)
            x += place.width + Self.tabSpacing
            return place
        }
        var index = 0
        for slot in slots {
            if slot.isClosing || slot.id == torn {
                go(slot, \.x, x)
                go(slot, \.width, 0)
                continue
            }
            if let gap, gap.index == index { self.gap?.place = next(isPinned: gap.isPinned) }
            index += 1
            let place = next(isPinned: slot.isPinned)
            go(slot, \.x, place.x)
            go(slot, \.width, place.width)
            if slot.id == selection {
                // The fill a second tab brings fades in on the selected tab, so it starts there, not where it hid.
                if hasOneTab, count > 1 {
                    selectionX.jump(to: slot.x.value)
                    selectionWidth.jump(to: slot.width.value)
                } else if slot.isPinned != selectsPinned {
                    carry(&selectionX, from: selectsPinned)
                }
                selectsPinned = slot.isPinned
                go(self, \.selectionX, place.x)
                go(self, \.selectionWidth, place.width)
            }
        }
        if let gap, gap.index >= index { self.gap?.place = next(isPinned: gap.isPinned) }
        if hasOneTab != (count < 2) { hasOneTab = count < 2 }
        let total = max(0, x - Self.tabSpacing)
        go(self, \.content, total)
        go(self, \.lead, leading)

        // The selected tab stays in view when the tabs scroll, clear of a faded end, and where the capsule is
        // narrower than it, its leading end shows. The pinned tabs scroll only as far as a short row needs, so a
        // pinned tab asks the row to scroll only then. A tab in hand, this strip's or one from another window, scrolls
        // the row only at a faded end, so the row stays where it is under the pointer as its gap opens and moves.
        let visible = min(content.target, room)
        let pinnedLimit = Self.pinnedLimit(lead: lead.target, room: room)
        var offset = scroll.target
        if held == nil, gap == nil, let slot = live.first(where: { $0.id == selection }) {
            let x = slot.x.target, end = x + slot.width.target
            if slot.isPinned {
                offset = max(offset, end - visible)
                if x < pinnedLimit { offset = min(offset, x) }
            } else {
                let fade = fadeWidth(around: visible + 2 * Self.inset - lead.target + pinnedLimit)
                offset = max(offset, end + fade - Self.inset - visible)
                offset = min(offset, pinnedLimit + max(0, x - lead.target - max(0, fade - Self.inset)))
            }
        }
        go(self, \.scroll, min(max(0, offset), max(0, total - visible)))
        if restingCapsuleFrame != capsuleFrame { restingCapsuleFrame = capsuleFrame }
        updateHover()
        onLayout?()
        if card != nil { onCard?(false) }
        start()
    }

    // MARK: The pointer

    /// Follows the pointer over the strip, or nil once it leaves. The tabs take back the width a close kept once it
    /// leaves their row.
    package func pointerMoved(to point: CGPoint?) {
        let moved = point != pointer
        if point != nil, moved { quiet = false }
        pointer = point
        updateHover(moved: moved)
        if keptWidth != nil, point.map({ $0.y < capsuleFrame.minY || $0.y >= capsuleFrame.maxY }) ?? true {
            stopKeepingWidths()
        }
    }

    /// Keeps every tab at its width as a click closes one, as Safari's tabs do, so the next close button comes under
    /// the pointer.
    func keepWidths() {
        keptWidth = tabsWidth
    }

    /// Lets the tabs take back the room a close left, as the pointer leaves their row or the window stops being key.
    func stopKeepingWidths() {
        guard keptWidth != nil else { return }
        keptWidth = nil
        relayout(Motion.slide)
    }

    private func updateHover(moved: Bool = false) {
        var next: Slot?
        if let pointer, !quiet, held == nil, capsuleFrame.minY <= pointer.y, pointer.y < capsuleFrame.maxY {
            next = slot(at: pointer)
        }
        if next?.id != hover { hover = next?.id }
        let sound = next.flatMap { slot in pointer.map { hasSoundButton(slot) && soundFrame(of: slot).contains($0) } }
            ?? false
        let stepsAside = sound != hoversSound && card != nil
        if sound != hoversSound { hoversSound = sound }
        let button = held == nil ? pointer.flatMap(button(at:)) : nil
        if button != hoveredButton { hoveredButton = button }
        updateCard(moved: moved)
        // The card steps aside for the sound button's own tooltip, and comes back as the pointer leaves the button.
        if stepsAside { onCard?(false) }
    }

    // MARK: The title card

    /// How long the pointer rests on a tab before its card shows, and how long the card waits once the pointer leaves
    /// the tabs' row, so a slip past the edge doesn't lose it.
    package static let cardRest = 0.5, cardGrace = 0.3

    /// Brings the card after a rest on a tab, and while it shows sends it to each tab the pointer reaches, keeps it
    /// anywhere on the tabs' row, the gaps and the hairline included, and takes it away once the pointer has stayed off
    /// the row. A tab the card was dismissed from brings it back only once the pointer has left it.
    private func updateCard(moved: Bool) {
        if let dismissed, press == nil, held == nil, hover != dismissed { self.dismissed = nil }
        if let card, slot(card) == nil { setCard(nil) }
        let tab = hover == dismissed ? nil : hover
        if card != nil {
            if let pointer, capsuleFrame.contains(pointer) {
                stopCardTimer()
                if let tab { setCard(tab) }
            } else if cardTimer == nil {
                startCardTimer(Self.cardGrace)
            }
        } else if tab != nil {
            if moved || cardTimer == nil { startCardTimer(Self.cardRest) }
        } else {
            stopCardTimer()
        }
    }

    /// Takes the card away at once, as a press, a keystroke, a scroll or the window losing focus does. The tab under
    /// the pointer brings it back only once the pointer has left it.
    package func dismissCard() {
        guard card != nil || cardTimer != nil else { return }
        stopCardTimer()
        dismissed = hover
        setCard(nil, atOnce: true)
    }

    private func setCard(_ tab: UUID?, atOnce: Bool = false) {
        guard tab != card else { return }
        card = tab
        onCard?(atOnce)
    }

    private func startCardTimer(_ seconds: Double) {
        cardTimer?.invalidate()
        let timer = Timer(timeInterval: seconds, repeats: false) { [weak self] _ in
            MainActor.assumeIsolated { self?.cardTimerFired() }
        }
        RunLoop.main.add(timer, forMode: .common)
        cardTimer = timer
    }

    private func stopCardTimer() {
        cardTimer?.invalidate()
        cardTimer = nil
    }

    /// The rest brings the card of the tab under the pointer, and the wait off the row takes the card away.
    private func cardTimerFired() {
        cardTimer = nil
        setCard(card == nil && hover != dismissed ? hover : nil)
    }

    /// Moves the tabs under a scroll of the wheel or trackpad, as far as they go.
    func scroll(by delta: Double) {
        let offset = min(max(0, scroll.target + delta), max(0, content.target - room))
        guard offset != scroll.target else { return }
        scroll.jump(to: offset)
        updateHover()
        onLayout?()
        if card != nil { onCard?(false) }
    }

    // MARK: Dragging

    /// A press on a tab, which selects it and may become a drag.
    func press(_ slot: Slot, at point: CGPoint) {
        press = (slot.id, point, point.x - (Self.tabsX + slot.x.value - scrolled(isPinned: slot.isPinned)),
                 window.selection)
        window.selection = slot.id
    }

    /// Lifts the pressed tab once it has traveled, then keeps it under the pointer, moving it in the window past each
    /// neighbor it covers half of, until it's pulled far enough above or below the strip, or past the window's side, to
    /// leave it. Then it returns the tab, its frame and scale as it left, and the point in it the pointer held.
    @discardableResult
    func drag(to point: CGPoint) -> (tab: Tab, frame: CGRect, scale: Double, grab: CGPoint)? {
        guard let press, torn == nil, let slot = slot(press.id) else { return nil }
        // The pointer is where the drag is, so the tab under it shows hovered once the drag ends.
        pointerMoved(to: point)
        if held == nil {
            guard hypot(point.x - press.point.x, point.y - press.point.y) >= Self.liftDistance else { return nil }
            held = slot.id
            lifted = slot.id
            lift.move(to: 1, on: Motion.reducesMotion ? Motion.fade(0.15) : Motion.lift)
            updateHover()
            start()
        }
        heldPoint = point
        // A tab stays among its own, pinned or not.
        let group = live.filter { $0.isPinned == slot.isPinned }
        guard let first = group.first, let last = group.last else { return nil }
        let width = slot.width.target
        heldX = min(max(first.x.target, point.x - Self.tabsX + scrolled(isPinned: slot.isPinned) - press.grab),
                    last.x.target + last.width.target - width)
        // Past the window's side too, so a tab dragged straight across into a window beside it leaves its strip.
        if point.y < -Self.tearDistance || point.y > Self.height + Self.tearDistance || point.x < -Self.tearDistance
            || point.x > self.width + Self.tearDistance {
            return tear(slot, shown: press.shown)
        }
        for _ in 0..<window.tabs.count {
            let live = live
            guard let index = live.firstIndex(where: { $0.id == slot.id }) else { return nil }
            let next = index + 1 < live.count ? live[index + 1] : nil
            let previous = index > 0 ? live[index - 1] : nil
            let neighbor: Slot
            if let next, next.isPinned == slot.isPinned, heldX + width > next.x.target + next.width.target / 2 {
                neighbor = next
            } else if let previous, previous.isPinned == slot.isPinned,
                      heldX < previous.x.target + previous.width.target / 2 {
                neighbor = previous
            } else {
                break
            }
            guard let to = window.tabs.firstIndex(where: { $0.id == neighbor.id }) else { return nil }
            window.move(slot.tab, to: to)
            sync(width: self.width)
        }
        if heldScroll != 0 { clock.start() }
        return nil
    }

    /// How fast the row scrolls under a held tab within 24 pt of a faded end, toward that end, or zero. It speeds up
    /// as the tab goes further in.
    private var heldScroll: Double {
        guard let slot = held.flatMap(slot), !slot.isPinned else { return 0 }
        let minX = Self.tabsX + heldX - scroll.value, maxX = minX + slot.width.value
        let start = Self.capsuleX + lead.value - scrolled(isPinned: true) + Self.fade
        let end = Self.capsuleX + capsuleWidth - Self.fade
        let leading = scroll.value > scrolled(isPinned: true) ? min(1, max(0, start - minX) / Self.fade) : 0
        let trailing = scroll.value < scrollLimit ? min(1, max(0, maxX - end) / Self.fade) : 0
        return (trailing - leading) * Self.heldScrollSpeed
    }

    /// Takes a tab out of the capsule as the handle of its only split lifts it, as a drag off the strip does.
    func tear(_ tab: Tab) {
        guard torn == nil, let slot = slot(tab.id) else { return }
        heldX = slot.x.value
        _ = tear(slot, shown: tab.id)
    }

    /// Takes the held tab out of the capsule, which closes up behind it, and shows the tab the window showed before
    /// the press. When that was this tab, the window shows the one that would take its place had it closed, and a
    /// window's only tab leaves it showing nothing.
    private func tear(_ slot: Slot, shown: UUID) -> (tab: Tab, frame: CGRect, scale: Double, grab: CGPoint) {
        let frame = CGRect(x: Self.tabsX + heldX - scrolled(isPinned: slot.isPinned), y: Self.tabsY,
                           width: slot.width.value, height: Self.tabHeight)
        let torn = (tab: slot.tab, frame: frame, scale: Motion.reducesMotion ? 1 : 1 + 0.04 * lift.value,
                    grab: CGPoint(x: frame.minX + (press?.grab ?? 0), y: press?.point.y ?? frame.midY))
        self.torn = slot.id
        held = nil
        lifted = nil
        lift.jump(to: 0)
        slot.ink.jump(to: 0)
        let tabs = window.tabs
        if shown != slot.id, tabs.contains(where: { $0.id == shown }) {
            window.selection = shown
        } else if tabs.count > 1, let index = tabs.firstIndex(where: { $0.id == slot.id }) {
            window.selection = tabs[index + 1 < tabs.count ? index + 1 : index - 1].id
        }
        sync(width: width, sliding: true)
        return torn
    }

    /// Opens a gap for a tab in hand whose middle is at `x` in the strip, among its own, pinned or not.
    func openGap(isPinned: Bool, at x: Double) {
        let index = index(at: x, isPinned: isPinned)
        guard gap?.index != index || gap?.isPinned != isPinned else { return }
        gap = Gap(index: index, isPinned: isPinned)
        relayout(Motion.slide)
    }

    /// Closes the gap once the tab in hand has gone.
    func closeGap() {
        guard gap != nil else { return }
        gap = nil
        relayout(Motion.slide)
    }

    /// How many of the tabs the strip shows come before a tab in hand whose middle is at `x`.
    private func index(at x: Double, isPinned: Bool) -> Int {
        let shown = live.filter { $0.id != torn }
        // The tabs after the gap measure from where they'd be without it, so the gap doesn't run from the pointer.
        let opened = gap.map { $0.place.width + Self.tabSpacing } ?? 0
        let index = shown.indices.count { i in
            let shift = i >= (gap?.index ?? shown.count) ? opened : 0
            let scrolled = scrolled(isPinned: shown[i].isPinned, going: true)
            return Self.tabsX + shown[i].x.target - shift + shown[i].width.target / 2 - scrolled < x
        }
        let pinned = shown.count { $0.isPinned }
        return isPinned ? min(index, pinned) : max(index, pinned)
    }

    /// Puts the torn off tab back in the strip, in the gap opened for it before the tab at `index`, or with nil where
    /// it was, and selects it. It shows once ``settled()`` says its chip has landed there, and this returns where.
    func putBack(at index: Int?) -> CGRect? {
        guard let id = torn, let slot = slot(id) else { return nil }
        torn = nil
        press = nil
        if let index, let gap {
            slot.x.jump(to: gap.place.x)
            slot.width.jump(to: gap.place.width)
            window.move(slot.tab, to: index)
        }
        gap = nil
        window.selection = id
        sync(width: width, sliding: true)
        return frame(of: slot)
    }

    /// Shows a tab put back once its chip has landed in its place.
    func settled(_ id: UUID) {
        guard torn != id, let slot = slot(id) else { return }
        if Motion.reducesMotion { slot.ink.move(to: 1, on: Motion.fade(0.15)) } else { slot.ink.jump(to: 1) }
        start()
    }

    /// Ends a press, and returns whether it was a drag, whose tab settles into its place.
    @discardableResult func endPress() -> Bool {
        press = nil
        guard let id = held else { return false }
        held = nil
        slot(id)?.x.start(at: heldX)
        if selection == id { selectionX.start(at: heldX) }
        lift.move(to: 0, on: Motion.reducesMotion ? Motion.fade(0.15) : Motion.lift)
        relayout(Motion.slide)
        return true
    }

    /// Keeps a place where it shows as it moves between the pinned tabs and the rest, which scroll apart.
    private func carry(_ place: inout SpringValue, from isPinned: Bool) {
        let shift = scrolled(isPinned: !isPinned) - scrolled(isPinned: isPinned)
        if shift != 0 { place.start(at: place.value + shift, velocity: place.velocity) }
    }

    // MARK: Frames

    /// Everything besides the tabs' places that rides a spring.
    private static let springs = [\StripMotion.selectionX, \.selectionWidth, \.wash, \.content, \.scroll, \.lead, \.field,
                                  \.offerWidth, \.lift]

    private var isMoving: Bool {
        Self.springs.contains { self[keyPath: $0].isMoving } || heldScroll != 0 || slots.contains(where: \.isMoving)
    }

    /// Runs the clock from a change. A stopped clock would first step on the display's next frame, so the motion takes
    /// its first step here, in the frame of the change that started it.
    private func start() {
        if !clock.isRunning { advance(clock.interval) }
        clock.start()
    }

    /// Moves everything one frame on, the row under a held tab included, and returns whether anything still moves.
    func step(_ seconds: Double) -> Bool {
        let speed = heldScroll
        if speed != 0 {
            scroll.jump(to: min(max(0, scroll.value + speed * seconds), scrollLimit))
            drag(to: heldPoint)
        }
        return advance(seconds)
    }

    /// Moves the springs one frame on, and returns whether anything still moves. A spring at rest isn't written, so
    /// what draws from it doesn't run again.
    @discardableResult private func advance(_ seconds: Double) -> Bool {
        for slot in slots { slot.step(seconds) }
        for spring in Self.springs where self[keyPath: spring].isMoving { self[keyPath: spring].step(seconds) }
        let closed: (Slot) -> Bool = { $0.isClosing && !$0.width.isMoving && !$0.ink.isMoving }
        if slots.contains(where: closed) { slots.removeAll(where: closed) }
        turnLook()
        if !lift.isMoving, held == nil, lifted != nil { lifted = nil }
        return isMoving
    }
}
