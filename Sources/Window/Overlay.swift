import AppKit
import SwiftUI
import Thrush

/// The borderless window over one of the app's windows that holds glass that floats over it for a moment, the strip's
/// title card and the size badges.
///
/// It's AppKit because SwiftUI can't put a window over another as its child, and it's a window of its own because glass
/// in the window's own view made every layout of the window pay about 2 ms more a frame, as measured for the size badge,
/// so what shows or moves there never lays out the window's views. It's transparent, takes no clicks and is no window to
/// the Window menu, Mission Control or accessibility, and once made it stays over the window.
@MainActor package final class Overlay {
    private unowned let controller: WindowController
    private var panel: NSPanel?
    private var isPreparing = false
    private var titleCard: TitleCard?
    /// The size badges, each showing whichever terminal needs it.
    private var badges: [SizeBadge] = []
    /// Sizes for badges that aren't showing yet, which start one a frame, so badges that first show together don't
    /// land in one frame.
    private var waiting: [UUID: Terminal.Size] = [:]
    /// Whether a badge started showing since the window last laid out.
    private var hasStarted = false
    /// The terminals whose next change of size the badges hear about.
    private var watched: Set<UUID> = []
    /// When a drag last changed a terminal's size, in seconds of the system's uptime.
    private var dragged: TimeInterval = 0

    init(over controller: WindowController) {
        self.controller = controller
    }

    /// Makes the overlay once the window has been quiet a second, so the first title card only shows.
    func prepareWhenQuiet() {
        guard panel == nil, !isPreparing else { return }
        isPreparing = true
        whenQuiet(since: ProcessInfo.processInfo.systemUptime) { [weak self] in
            self?.isPreparing = false
            self?.prepare()
        }
    }

    /// Puts the overlay over the window, with the title card and a few size badges on it drawn once out of sight.
    private func prepare() {
        guard panel == nil, let window = controller.window, window.isVisible else { return }
        let panel = NSPanel(contentRect: window.frame, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered,
                            defer: true)
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false
        panel.ignoresMouseEvents = true
        panel.isReleasedWhenClosed = false
        panel.hidesOnDeactivate = false
        panel.isExcludedFromWindowsMenu = true
        panel.animationBehavior = .none
        panel.collectionBehavior = [.transient, .ignoresCycle, .fullScreenAuxiliary]
        // What it shows, such as the title card, a help tag, stands for itself.
        panel.setAccessibilityElement(false)
        let content = FlippedView()
        content.wantsLayer = true
        panel.contentView = content
        self.panel = panel
        window.addChildWindow(panel, ordered: .above)
        titleCard = TitleCard(strip: controller.strip, in: content)
        for _ in 0..<4 { makeBadge(in: content) }
    }

    /// Takes the overlay off the window as it closes.
    func close() {
        guard let panel else { return }
        controller.window?.removeChildWindow(panel)
        panel.orderOut(nil)
    }

    /// Keeps the overlay over the window as a resize changes it, exactly, as the title card needs, or with room around
    /// the window, so badges that show while its edge is dragged move no window until the window outgrows that room.
    /// Each resize of a window costs the main thread a couple of milliseconds.
    private func followWindow(exactly: Bool) {
        guard let panel, let frame = controller.window?.frame else { return }
        guard exactly ? panel.frame != frame : !panel.frame.contains(frame) else { return }
        panel.setFrame(exactly ? frame : frame.insetBy(dx: -frame.width / 2, dy: -frame.height / 2), display: false)
    }

    // MARK: The title card

    /// Where the title card shows now, if it does, in the window's points from its top leading corner.
    package var titleCardFrame: CGRect? { titleCard?.frame }

    /// Shows the title card as it comes, moves or goes. A card that comes before the window has been quiet long enough
    /// to make the overlay ahead makes it now.
    func showTitleCard(atOnce: Bool) {
        if titleCard == nil, controller.strip.card.tab != nil { prepare() }
        followWindow(exactly: true)
        titleCard?.update(atOnce: atOnce)
    }

    // MARK: Size badges

    @discardableResult private func makeBadge(in content: NSView) -> SizeBadge {
        let badge = SizeBadge()
        badges.append(badge)
        badge.warm()
        content.addSubview(badge)
        return badge
    }

    /// Listens for the next change of a terminal's size, which its badge shows while a divider or the window's edge
    /// drags.
    func watchSize(of id: UUID) {
        let window = controller.model, tabs = window.tabs + (window.float.map { [$0.tab] } ?? [])
        guard !watched.contains(id), let split = tabs.lazy.compactMap({ $0.splits[id] }).first,
              let client = split.client else { return }
        watched.insert(id)
        withObservationTracking { _ = client.size } onChange: { [weak self] in
            // The size is about to change, so the badge reads it a turn later.
            Task { @MainActor in self?.resized(id, to: client.size) }
        }
    }

    /// Shows a terminal's new size on a badge when a drag or a step changed it, or when it lands within 0.4 s of the
    /// drag's last change, as the program's answer to the drag's last grid can, unless Settings turn the badges off.
    /// Any other change, such as a zoom's, hides a shown badge at once. A badge that isn't showing yet waits for a
    /// frame no other badge has started in.
    private func resized(_ id: UUID, to size: Terminal.Size?) {
        watched.remove(id)
        watchSize(of: id)
        let now = ProcessInfo.processInfo.systemUptime
        let shown = badges.first { $0.split == id && !$0.isHidden }
        let window = controller.model, float = window.float.map { [$0.tab] } ?? []
        if (float + [window.selectedTab]).contains(where: \.isResizing) || controller.window?.inLiveResize == true {
            dragged = now
        } else if shown == nil || now - dragged > 0.4 {
            shown?.hide()
            return
        }
        guard let size, (float + [window.selectedTab]).contains(where: { $0.splits[id] != nil }),
              TerminalSettings().showsSizeWhileResizing else { return }
        if let shown {
            followWindow(exactly: false)
            if let center = center(of: id) { shown.show(size, at: center) }
        } else if hasStarted {
            waiting[id] = size
        } else {
            startBadge(for: id, size)
        }
    }

    /// Shows a terminal's size on a badge that isn't showing, or a new one.
    private func startBadge(for id: UUID, _ size: Terminal.Size) {
        prepare()
        followWindow(exactly: false)
        guard let content = panel?.contentView, let center = center(of: id) else { return }
        let badge = badges.first { $0.split == id && $0.isHidden } ?? badges.first { $0.isHidden }
            ?? makeBadge(in: content)
        badge.split = id
        hasStarted = true
        badge.show(size, at: center)
    }

    /// Keeps each shown badge in the middle of its terminal's grid as the splits move under it, starts at most one
    /// waiting badge, and hides any whose terminal no longer shows.
    func placeBadges() {
        hasStarted = false
        guard !waiting.isEmpty || badges.contains(where: { !$0.isHidden }) else { return }
        followWindow(exactly: false)
        if let (id, size) = waiting.first {
            waiting[id] = nil
            startBadge(for: id, size)
        }
        for badge in badges where !badge.isHidden {
            if let center = badge.split.flatMap(center) { badge.center(at: center) } else { badge.hide() }
        }
    }

    /// The middle of the part of a split's canvas below the strip, or of the float's below its row, in the overlay's
    /// points, which run down from its top leading corner. It's nil for a split the selected tab doesn't have and
    /// doesn't float, or one with no canvas there.
    private func center(of id: UUID) -> CGPoint? {
        guard let window = controller.window?.frame, let panel = panel?.frame else { return nil }
        let frame: CGRect
        if let sheet = controller.floatMotion.current, sheet.id == id, !sheet.isTucked {
            let float = sheet.frame.value
            frame = CGRect(x: float.minX, y: float.minY + FloatMotion.row, width: float.width,
                           height: float.height - FloatMotion.row)
        } else {
            let motion = controller.motion(of: controller.model.selectedTab)
            guard let canvas = motion.canvases.first(where: { $0.id == id && !$0.isClosing }) else { return nil }
            frame = SplitsView.belowStrip(canvas.grid ?? canvas.frame.value)
        }
        guard frame.height > 0 else { return nil }
        return CGPoint(x: window.minX - panel.minX + frame.midX, y: panel.maxY - window.maxY + frame.midY)
    }
}
