import AppKit
import SwiftUI
import Thrush

/// The AppKit window that shows one of the workspace's windows. It keeps the window's frame for the next launch,
/// tells the workspace when the window comes to the front or a person closes it, and moves the keyboard between
/// splits.
///
/// Each split marks its place with a ``Marker``. Focusing a split gives the keyboard straight to the split's own view,
/// its terminal or web page, wherever the splits around it are moving. The focus follows the keyboard back to the split
/// whose view is on top where the keyboard is, so a click, a drop, a shortcut and a reopen all leave the keyboard in the
/// split the tab focuses.
///
/// It's an AppKit window rather than a SwiftUI `WindowGroup`, because a `WindowGroup` makes its own hosting view the
/// window's content, and on macOS 27.2 no SwiftUI API does what this one's does:
/// - It places the strip for a new width before SwiftUI lays the window out, so a resize lays the strip out once.
///   `onGeometryChange` reports a new size only after layout.
/// - It answers VoiceOver's hit tests over a tab's splits, which SwiftUI answers with the whole window once there are
///   two.
/// - It has the palette's host beside it rather than inside it, so typing in the palette never lays out the splits.
///
/// Keeping those inside a `WindowGroup` would nest this hosting view in SwiftUI's, with the `NSWindow` still moving the
/// keyboard and keeping the frame, so it would add a layer and take none away.
@MainActor package final class WindowController: NSWindowController, NSWindowDelegate {
    let model: Window
    /// Where the strip's tabs are and where they're going.
    package let strip: StripMotion
    /// The command palette over the window.
    package private(set) lazy var palette = Palette(controller: self)
    /// Where each tab's splits are and where they're going.
    private var motions: [UUID: SplitsMotion] = [:]
    /// When the app last took a key, click or scroll, in seconds of the system's uptime, which work that can wait keeps
    /// clear of.
    private(set) static var lastInput: TimeInterval = 0
    /// What a drag that started in the window holds, which Esc puts back instead of reaching the terminal. It stays
    /// until the drag ends, so the rest of a drag Esc ended does nothing.
    package var move: Move?
    private var markers: [UUID: Weak] = [:]
    /// The borderless window over this one that holds glass that floats over it for a moment, the strip's title card and
    /// the size badges.
    /// It's AppKit because SwiftUI can't put a window over another as its child, and it's a window of its own because
    /// glass in the window's own view made every layout of the window pay about 2 ms more a frame, as measured for the
    /// size badge, so what shows or moves there never lays out this window's views. It's transparent, takes no clicks
    /// and is no window to the Window menu, Mission Control or accessibility, and once made it stays over the window.
    private var overlay: NSPanel?
    private var titleCard: TitleCard?
    /// The size badges on the overlay, each showing whichever terminal needs it.
    private var badges: [SizeBadge] = []
    /// Sizes for badges that aren't showing yet, which start one a frame, so badges that first show together don't
    /// land in one frame.
    private var waitingBadges: [UUID: Terminal.Size] = [:]
    /// Whether a badge started showing since the window last laid out.
    private var startedBadge = false
    /// The terminals whose next change of size the badges hear about.
    private var watched: Set<UUID> = []
    /// When a drag last changed a terminal's size, in seconds of the system's uptime.
    private var dragged: TimeInterval = 0
    private var isPreparingOverlay = false
    private var monitor: Any?
    /// The split the keyboard is on its way to, until it takes it, another focus takes its place or it closes.
    private var pendingFocus: UUID?
    private var focusing: Task<Void, Never>?
    /// Keys typed while the keyboard is on its way to a split, which reach it once it takes the keyboard.
    private var heldKeys: [NSEvent] = []
    private var firstResponder: NSKeyValueObservation?
    /// Ends a run of keyboard steps of a divider once its key stops repeating.
    private var stepping: Task<Void, Never>?

    private struct Weak { weak var view: NSView? }

    /// Where a tab's splits are and where they're going, made when its view first asks.
    package func motion(of tab: Tab) -> SplitsMotion {
        if let motion = motions[tab.id] { return motion }
        let motion = SplitsMotion()
        motions[tab.id] = motion
        return motion
    }

    /// Whether the selected tab's splits have been laid out, which is where its terminals connect.
    var hasLaidOutSelection: Bool { motions[model.selection]?.size != nil }

    /// Lets a tab's motion go once the tab has left the window, closed or moved to another, so a tab that comes back
    /// starts from where its splits are then.
    func release(motionOf tab: Tab) {
        if !model.tabs.contains(where: { $0 === tab }) { motions[tab.id] = nil }
    }

    /// Moves a tab's divider by one column or row of `split` toward `direction`, as ⌃⌘ and an arrow and VoiceOver do,
    /// and no further than a drag could. The splits follow at once as they follow a drag, until the key stops repeating.
    func step(_ divider: SplitTree.Divider, of tab: Tab, resizing split: UUID, toward direction: SplitTree.Direction) {
        guard let size = motion(of: tab).size, let resized = tab.splits[split] else { return }
        let bounds = CGRect(origin: .zero, size: size)
        let cell = TerminalSettings.cell(zoom: resized.zoom, scale: window?.backingScaleFactor ?? 2)
        guard let distance = SplitsView.step(divider, toward: direction, resizing: split, cell: cell, in: tab.tree,
                                             bounds: bounds) else { return }
        tab.isResizing = true
        tab.resize([divider], from: tab.tree, by: CGSize(width: distance, height: distance), in: bounds,
                   spacing: SplitsView.spacing, minimum: SplitsView.minimum, covered: StripMotion.height, snap: 0)
        stepping?.cancel()
        stepping = Task { [weak tab] in
            try? await Task.sleep(for: .seconds(0.5))
            guard !Task.isCancelled, let tab else { return }
            tab.isResizing = false
            Workspace.shared.save()
        }
    }

    /// The name the window's frame is saved under.
    static func frameName(_ id: UUID) -> String { "Window \(id)" }

    init(window model: Window, frame: CGRect? = nil) {
        self.model = model
        strip = StripMotion(window: model)
        let window = NSWindow(contentRect: CGRect(x: 0, y: 0, width: 900, height: 600),
                              styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
                              backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.collectionBehavior.insert(.fullScreenPrimary)
        // The strip draws the window's whole titlebar, and an empty toolbar seats the window buttons in its row.
        window.titlebarAppearsTransparent = true
        window.titleVisibility = .hidden
        window.toolbar = NSToolbar(identifier: "Strip")
        window.toolbarStyle = .unified
        window.isOpaque = false
        window.backgroundColor = .clear
        window.minSize = CGSize(width: 420, height: 200)
        super.init(window: window)
        // The window opens with the keyboard on its way to the selected tab's focus, whichever terminal mounts first.
        pendingFocus = model.selectedTab.focus
        firstResponder = window.observe(\.firstResponder) { [weak self] _, _ in
            MainActor.assumeIsolated { self?.followKeyboard(onClick: NSApp.currentEvent?.type == .leftMouseDown) }
        }
        let hosting = HostingView(rootView: WindowContent(window: model, controller: self))
        hosting.sceneBridgingOptions = [.title]
        hosting.sizingOptions = []
        window.contentView = ContentView(hosting, palette: PaletteHost(palette))
        window.delegate = self
        palette.attach(to: window.contentView)
        let name = Self.frameName(model.id)
        if let frame {
            window.setFrame(Self.onScreen(frame), display: false)
        } else if !window.setFrameUsingName(name) {
            place(window)
        }
        window.setFrameAutosaveName(name)
        strip.onCard = { [weak self] atOnce in self?.showTitleCard(atOnce: atOnce) }
        let input: NSEvent.EventTypeMask = [.keyDown, .leftMouseDown, .rightMouseDown, .otherMouseDown, .scrollWheel]
        monitor = NSEvent.addLocalMonitorForEvents(matching: input) { [weak self] event in
            let handled = MainActor.assumeIsolated {
                Self.lastInput = event.timestamp
                // A key a menu could take finds the menus showing what changed: they update now, and the key comes
                // back a moment later, once SwiftUI has rebuilt them.
                if event.type == .keyDown, event.modifierFlags.contains(.command), Workspace.shared.updateMenus() {
                    DispatchQueue.main.async { NSApp.postEvent(event, atStart: true) }
                    return true
                }
                // A press, a keystroke or a scroll anywhere takes the title card away at once.
                self?.strip.dismissCard()
                guard let self, event.window === self.window else { return false }
                // A keystroke or a scroll hides a split's handle with the pointer, and a press anywhere but on it hides
                // it for the selection, divider or click it starts.
                let pressing = event.type != .keyDown && event.type != .scrollWheel
                self.motion(of: self.model.selectedTab).hideHandle(pressing: pressing)
                guard event.type == .keyDown else { return false }
                // 53 is Esc.
                if event.keyCode == 53, let move = self.move, !move.isDone {
                    move.cancel()
                    return true
                }
                return self.holds(event) || Self.repeatsMenuItem(for: event) || Self.zoomsIn(event)
            }
            return handled ? nil : event
        }
    }

    /// Takes ⌘= as ⌘+, which shares its key, so a split zooms in without Shift as in Safari and Terminal.
    private static func zoomsIn(_ event: NSEvent) -> Bool {
        guard event.modifierFlags.intersection([.command, .shift, .option, .control]) == .command,
              event.charactersIgnoringModifiers == "=",
              let plus = NSEvent.keyEvent(with: .keyDown, location: event.locationInWindow,
                                          modifierFlags: event.modifierFlags.union(.shift), timestamp: event.timestamp,
                                          windowNumber: event.windowNumber, context: nil, characters: "+",
                                          charactersIgnoringModifiers: "+", isARepeat: event.isARepeat,
                                          keyCode: event.keyCode)
        else { return false }
        return NSApp.mainMenu?.performKeyEquivalent(with: plus) == true
    }

    // MARK: Menu keys

    /// How long AppKit flashes a menu's title for a key that runs one of its items. A menu key within it of the last
    /// one makes `NSMenu.performKeyEquivalent` sleep the main thread 25 to 37 ms until the flash has shown. It's AppKit's
    /// own timing, measured on macOS 27.2, which no document gives.
    private static let menuFlash: TimeInterval = 0.125
    /// The last key that ran a menu item, and the item it ran.
    private static var lastMenuKey: (key: NSEvent, item: NSMenuItem)?

    /// Notes each key that runs a menu item, as AppKit matched it, so the same key pressed again can run it at once.
    static func noteMenuKeys() {
        NotificationCenter.default.addObserver(self, selector: #selector(noteMenuKey(_:)),
                                               name: NSMenu.didSendActionNotification, object: nil)
    }

    @objc private static func noteMenuKey(_ note: Notification) {
        guard let key = NSApp.currentEvent, key.type == .keyDown,
              let item = note.userInfo?["MenuItem"] as? NSMenuItem else { return }
        lastMenuKey = (key, item)
    }

    /// Runs the item the same key last ran when the key comes again within AppKit's flash, as a quick ⌘T⌘T or a held
    /// ⌘⇧] does, so the main thread doesn't sleep through the frames that show it. A key on its own goes to the menus,
    /// which flash its menu's title. Returns whether it ran the item.
    private static func repeatsMenuItem(for key: NSEvent) -> Bool {
        let modifiers: NSEvent.ModifierFlags = [.command, .shift, .option, .control]
        guard let (last, item) = lastMenuKey, key.keyCode == last.keyCode,
              key.modifierFlags.intersection(modifiers) == last.modifierFlags.intersection(modifiers),
              key.timestamp - last.timestamp < menuFlash, let menu = item.menu, let action = item.action
        else { return false }
        lastMenuKey = (key, item)
        // The window's views take a key before the menus do.
        if key.window?.performKeyEquivalent(with: key) == true { return true }
        menu.update()
        return item.isEnabled && NSApp.sendAction(action, to: item.target, from: item)
    }

    required init?(coder: NSCoder) { nil }

    /// Puts a new window a step down and across from the one in front, or in the middle of the screen.
    private func place(_ window: NSWindow) {
        guard let front = NSApp.mainWindow, front !== window else { return window.center() }
        window.setFrame(front.frame, display: false)
        window.setFrameTopLeftPoint(front.cascadeTopLeft(from: CGPoint(x: front.frame.minX, y: front.frame.maxY)))
    }

    /// Moves a frame inside the visible part of the screen its top leading corner is on.
    static func onScreen(_ frame: CGRect) -> CGRect {
        let corner = CGPoint(x: frame.minX, y: frame.maxY)
        guard let visible = (NSScreen.screens.first { $0.frame.contains(corner) } ?? NSScreen.main)?.visibleFrame
        else { return frame }
        var frame = frame
        frame.size = CGSize(width: min(frame.width, visible.width), height: min(frame.height, visible.height))
        frame.origin = CGPoint(x: min(max(frame.minX, visible.minX), visible.maxX - frame.width),
                               y: min(max(frame.minY, visible.minY), visible.maxY - frame.height))
        return frame
    }

    package func windowDidBecomeMain(_ notification: Notification) {
        Workspace.shared.front = model
    }

    // In full screen the strip takes the top of the screen, where the empty toolbar would draw its band over it.
    package func windowWillEnterFullScreen(_ notification: Notification) {
        window?.toolbar?.isVisible = false
    }

    package func windowDidFailToEnterFullScreen(_ window: NSWindow) {
        window.toolbar?.isVisible = true
    }

    package func windowWillExitFullScreen(_ notification: Notification) {
        window?.toolbar?.isVisible = true
    }

    /// A click in another window closes the palette as a click outside it does, so a theme it previews doesn't outlast
    /// it, and closes New Tab's list and Settings. The title card goes at once, and the tabs take back the width a
    /// close kept.
    package func windowDidResignKey(_ notification: Notification) {
        palette.cancel()
        closeNewTabList(refocus: true)
        closeSettings(refocus: true)
        strip.dismissCard()
        strip.stopKeepingWidths()
    }

    package func windowWillClose(_ notification: Notification) {
        if let monitor { NSEvent.removeMonitor(monitor) }
        monitor = nil
        firstResponder = nil
        cancelFocus()
        palette.cancel()
        palette.attach(to: nil)
        closeSettings(refocus: false)
        strip.onCard = nil
        if let overlay {
            window?.removeChildWindow(overlay)
            overlay.orderOut(nil)
        }
        Workspace.shared.windowWillClose(model)
        // ⇧⌘T makes a new window under the same name, which only one window can hold at a time.
        window?.setFrameAutosaveName("")
        // The window's views hold its controller, so they go with it.
        window?.contentView = nil
    }

    // MARK: Focus

    /// Gives the keyboard to a split. A split already in the window, as a shown tab's is, takes it in this update, so
    /// the frame that shows the split draws it with the keyboard. A new split's views are placed by SwiftUI after this
    /// update, and a busy window can take a while to place them, so the keyboard waits for them however long they take,
    /// until another focus takes its place or the split closes. A split that holds the keyboard already keeps it where
    /// it is, in its find field say. The keys typed on the way reach the split once it takes the keyboard.
    func focus(_ split: UUID) {
        if pendingFocus != split { heldKeys = [] }
        pendingFocus = split
        takeKeyboard(split)
        settleFocus()
    }

    /// Finishes the keyboard's way to a split once the update that sent it there, or that placed the split's views,
    /// has landed. The split takes the keyboard and the keys typed for it, or it waits for its views to reach the
    /// window or move, or the focus ends as the split closes.
    private func settleFocus() {
        focusing?.cancel()
        focusing = Task { @MainActor in
            await Task.yield()
            guard !Task.isCancelled, let split = pendingFocus else { return }
            if hasClosed(split) { return cancelFocus() }
            guard takeKeyboard(split) else { return }
            pendingFocus = nil
            releaseKeys()
            palette.prepare()
            prepareOverlayWhenQuiet()
        }
    }

    /// Gives the keyboard to the split a tab focuses in place of `previous`. Once `previous` has closed, as its program
    /// ends say, the keyboard moves on only from that split or the window itself, so the palette, the location field or
    /// another split's find bar keeps it.
    func focus(_ split: UUID, after previous: UUID) {
        if hasClosed(previous), pendingFocus == nil, let responder = window?.firstResponder, responder !== window,
           !hasKeyboard(previous) { return }
        focus(split)
    }

    /// Whether a view takes the keyboard for a split that has closed, as a closing split's do until they've moved out
    /// of the window.
    func isClosing(_ view: NSView) -> Bool {
        markers.keys.contains { hasClosed($0) && keyboardViews(of: $0).contains { $0 === view } }
    }

    private func hasClosed(_ split: UUID) -> Bool {
        !model.tabs.contains { $0.splits[split] != nil }
    }

    /// Gives the keyboard to a split's own view now, if it's in the window, and returns whether the split has it.
    @discardableResult func takeKeyboard(_ split: UUID) -> Bool {
        if hasKeyboard(split) { return true }
        guard let view = keyboardView(of: split) else { return false }
        return window?.makeFirstResponder(view) == true
    }

    /// The view that takes a split's keyboard, its terminal or web page: the largest of the split's keyboard views.
    private func keyboardView(of split: UUID) -> NSView? {
        keyboardViews(of: split).max { $0.bounds.width * $0.bounds.height < $1.bounds.width * $1.bounds.height }
    }

    /// The views that take the keyboard in a split's frame, of those nearest the split's marker, such as its terminal
    /// and its find field. A view counts by the frame SwiftUI gives the view it lies in, since a terminal keeps its own
    /// size while it's hidden and takes its split's as it shows. Each tab keeps its views in a container of its own, so
    /// a hidden tab's split in the same place never answers, and a closing split's view lies outside the frames of the
    /// splits taking its space until they've grown over it.
    private func keyboardViews(of split: UUID) -> [NSView] {
        guard let marker = markers[split]?.view, marker.window === window,
              let content = window?.contentView as? ContentView else { return [] }
        let frame = marker.convert(marker.bounds, to: nil).insetBy(dx: -1, dy: -1)
        func keyboards(in view: NSView) -> [NSView] {
            guard !view.isHidden else { return [] }
            return (view.acceptsFirstResponder ? [view] : []) + view.subviews.flatMap(keyboards)
        }
        var container = marker.superview
        while let view = container, view !== content, view !== content.hosting {
            let views = view.subviews.filter { frame.contains($0.convert($0.bounds, to: nil)) }.flatMap(keyboards)
            if !views.isEmpty { return views }
            container = view.superview
        }
        return []
    }

    /// Whether the keyboard is in a split, which a new terminal can take for itself as it lands. It asks the split's
    /// own views, since a hit test through the window's SwiftUI views costs the frame that adds a split half a
    /// millisecond.
    private func hasKeyboard(_ split: UUID) -> Bool {
        guard let responder = window?.firstResponder as? NSView else { return false }
        return keyboardViews(of: split).contains { $0 === responder }
    }

    /// Stops moving the keyboard to a split and drops the keys typed for it, as the location field opens to take the
    /// keyboard itself.
    func cancelFocus() {
        pendingFocus = nil
        focusing?.cancel()
        heldKeys = []
    }

    /// Closes New Tab's list, and gives the keyboard back to the focused split unless something else is taking it.
    func closeNewTabList(refocus: Bool) {
        guard strip.showsNewTabList else { return }
        strip.showsNewTabList = false
        guard refocus else { return }
        // The list's view lets the keyboard go now, while it fades out, rather than when it leaves the window.
        window?.makeFirstResponder(nil)
        focus(model.selectedTab.focus)
    }

    /// Opens Settings, with its first row selected for ⌘,, or closes it. It closes the palette and New Tab's list,
    /// which hang in the same place.
    func toggleSettings(selectingFirst: Bool) {
        guard !strip.showsSettings else { return closeSettings(refocus: true) }
        palette.cancel()
        closeNewTabList(refocus: false)
        if model.isLocating { model.isLocating = false }
        strip.settingsSelectsFirst = selectingFirst
        strip.showsSettings = true
    }

    /// Closes Settings, and gives the keyboard back to the focused split unless something else is taking it.
    func closeSettings(refocus: Bool) {
        guard strip.showsSettings else { return }
        strip.showsSettings = false
        guard refocus else { return }
        window?.makeFirstResponder(nil)
        focus(model.selectedTab.focus)
    }

    /// Holds a key typed while the keyboard is on its way to a split, so what someone types right after ⌘T, ⌘D or
    /// Return in the location field reaches the new split, which SwiftUI hasn't placed yet, rather than the window or
    /// the split they left. The palette's field takes the keys typed right after ⇧⌘P the same way. Shortcuts go on to
    /// the menus. Each key typed on the way sends the keyboard after the split again.
    private func holds(_ key: NSEvent) -> Bool {
        guard !key.modifierFlags.contains(.command) else { return false }
        if palette.isOpen, !palette.hasKeyboard {
            heldKeys.append(key)
            return true
        }
        guard let split = pendingFocus else { return false }
        settleFocus()
        if heldKeys.isEmpty, hasKeyboard(split) { return false }
        heldKeys.append(key)
        return true
    }

    func releaseKeys() {
        let keys = heldKeys
        heldKeys = []
        for key in keys { NSApp.sendEvent(key) }
    }

    /// Focuses the split that took the keyboard, unless the keyboard is in the palette, New Tab's list or Settings,
    /// which float over the splits. While the keyboard is on its way to another split, only a click takes it elsewhere,
    /// since AppKit hands it on by itself as views come and go.
    func followKeyboard(onClick: Bool) {
        guard !palette.isOpen, !strip.showsNewTabList, !strip.showsSettings,
              let view = window?.firstResponder as? NSView, let split = split(holding: view)
        else { return }
        if let pending = pendingFocus, pending != split {
            guard onClick else { return }
            cancelFocus()
        }
        let tab = model.selectedTab
        if tab.focus != split { tab.focus = split }
    }

    /// The selected tab's split a view lies in, once the view is on top at its middle. Hidden tabs keep their views
    /// in the window, right where the selected tab's might be, and the splits around a new one can be moving over it.
    private func split(holding view: NSView) -> UUID? {
        guard view.window === window else { return nil }
        let frame = view.convert(view.bounds, to: nil)
        guard let top = responder(at: middle(belowStrip: frame)),
              top === view || top.isDescendant(of: view) || view.isDescendant(of: top) else { return nil }
        let tab = model.selectedTab
        return ([tab.focus] + tab.tree.splits).first { split in
            guard let marker = markers[split]?.view, marker.window === window else { return false }
            return marker.convert(marker.bounds, to: nil).insetBy(dx: -1, dy: -1).contains(frame)
        }
    }

    /// The view that takes the keyboard at a point in the window.
    private func responder(at point: CGPoint?) -> NSView? {
        guard let point, let content = window?.contentView as? ContentView else { return nil }
        var view = content.hitTest(content.superview?.convert(point, from: nil) ?? point)
        while let candidate = view, !candidate.acceptsFirstResponder { view = candidate.superview }
        return view === content || view === content.hosting ? nil : view
    }

    /// The middle of the part of a frame in the window below the strip, which the window's top holds.
    private func middle(belowStrip frame: CGRect) -> CGPoint? {
        guard let content = window?.contentView else { return nil }
        let top = min(frame.maxY, content.frame.maxY - StripMotion.height)
        return top > frame.minY ? CGPoint(x: frame.midX, y: (frame.minY + top) / 2) : nil
    }

    fileprivate func mark(_ split: UUID, with view: NSView) {
        markers = markers.filter { $0.value.view != nil }
        markers[split] = Weak(view: view)
        if pendingFocus == split { focus(split) }
        watchSize(of: split)
    }

    /// Settles the keyboard's way to a split whose marker has moved, or left the window as the split closes.
    fileprivate func markerMoved(_ split: UUID) {
        if pendingFocus == split { settleFocus() }
    }

    // MARK: The overlay

    /// Where the title card shows now, if it does, in the window's points from its top leading corner.
    package var titleCardFrame: CGRect? { titleCard?.frame }

    /// Shows the title card as it comes, moves or goes. A card that comes before the window has been quiet long enough
    /// to make the overlay ahead makes it now.
    private func showTitleCard(atOnce: Bool) {
        if titleCard == nil, strip.card != nil { prepareOverlay() }
        followWindow(exactly: true)
        titleCard?.update(atOnce: atOnce)
    }

    /// Makes the overlay once the window has been quiet a second, so the first title card only shows.
    private func prepareOverlayWhenQuiet() {
        guard overlay == nil, !isPreparingOverlay else { return }
        isPreparingOverlay = true
        Self.whenQuiet(since: ProcessInfo.processInfo.systemUptime) { [weak self] in
            self?.isPreparingOverlay = false
            self?.prepareOverlay()
        }
    }

    /// Puts the overlay over the window, with the title card and a few size badges on it drawn once out of sight.
    private func prepareOverlay() {
        guard overlay == nil, let window, window.isVisible else { return }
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
        overlay = panel
        window.addChildWindow(panel, ordered: .above)
        titleCard = TitleCard(strip: strip, in: content)
        for _ in 0..<4 { content.addSubview(makeBadge()) }
    }

    // MARK: Size badges

    private func makeBadge() -> SizeBadge {
        let badge = SizeBadge()
        badges.append(badge)
        badge.warm()
        return badge
    }

    /// Listens for the next change of a terminal's size, which its badge shows while a divider or the window's edge
    /// drags.
    private func watchSize(of id: UUID) {
        guard !watched.contains(id), let split = model.tabs.lazy.compactMap({ $0.splits[id] }).first,
              case .terminal(let client) = split.content else { return }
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
        guard let marker = markers[id]?.view, marker.window === window else { return }
        watchSize(of: id)
        let now = ProcessInfo.processInfo.systemUptime
        let tab = model.selectedTab
        let shown = badges.first { $0.split == id && !$0.isHidden }
        if tab.isResizing || window?.inLiveResize == true {
            dragged = now
        } else if shown == nil || now - dragged > 0.4 {
            shown?.hide()
            return
        }
        guard let size, tab.splits[id] != nil, TerminalSettings().showsSizeWhileResizing else { return }
        if let shown {
            followWindow(exactly: false)
            if let center = center(of: marker) { shown.show(size, at: center) }
        } else if startedBadge {
            waitingBadges[id] = size
        } else {
            startBadge(for: id, size, over: marker)
        }
    }

    /// Shows a terminal's size on a badge that isn't showing, or a new one.
    private func startBadge(for id: UUID, _ size: Terminal.Size, over marker: NSView) {
        if overlay == nil { prepareOverlay() }
        followWindow(exactly: false)
        guard let content = overlay?.contentView, let center = center(of: marker) else { return }
        let badge = badges.first { $0.split == id && $0.isHidden } ?? badges.first { $0.isHidden } ?? {
            let badge = makeBadge()
            content.addSubview(badge)
            return badge
        }()
        badge.split = id
        startedBadge = true
        badge.show(size, at: center)
    }

    /// Keeps each shown badge in the middle of its terminal's grid as the splits move under it, starts at most one
    /// waiting badge, and hides any whose terminal no longer shows.
    fileprivate func placeBadges() {
        startedBadge = false
        guard !waitingBadges.isEmpty || badges.contains(where: { !$0.isHidden }) else { return }
        followWindow(exactly: false)
        let tab = model.selectedTab
        if let (id, size) = waitingBadges.first {
            waitingBadges[id] = nil
            if let marker = markers[id]?.view, marker.window === window, tab.splits[id] != nil {
                startBadge(for: id, size, over: marker)
            }
        }
        for badge in badges where !badge.isHidden {
            if let id = badge.split, tab.splits[id] != nil, let marker = markers[id]?.view, marker.window === window,
               let center = center(of: marker) {
                badge.center(at: center)
            } else {
                badge.hide()
            }
        }
    }

    /// The middle of the part of a split's canvas below the strip, in the overlay's points, which run down from its
    /// top leading corner.
    private func center(of marker: NSView) -> CGPoint? {
        guard let window, let overlay, let point = middle(belowStrip: marker.convert(marker.bounds, to: nil))
        else { return nil }
        let corner = CGPoint(x: window.frame.minX - overlay.frame.minX, y: overlay.frame.maxY - window.frame.maxY)
        return CGPoint(x: corner.x + point.x, y: corner.y + window.frame.height - point.y)
    }

    /// Keeps the overlay over the window as a resize changes it, exactly, as the title card needs, or with room around
    /// the window, so badges that show while its edge is dragged move no window until the window outgrows that room.
    /// Each resize of a window costs the main thread a couple of milliseconds.
    private func followWindow(exactly: Bool) {
        guard let overlay, let window else { return }
        let frame = window.frame
        guard exactly ? overlay.frame != frame : !overlay.frame.contains(frame) else { return }
        overlay.setFrame(exactly ? frame : frame.insetBy(dx: -frame.width / 2, dy: -frame.height / 2), display: false)
    }

    /// Runs an action on the display's frame after the one that first shows a window's selected tab, the window in
    /// front unless another is given, so work a launch can put off holds back neither that frame nor the terminals that
    /// connect as it lays them out. A window no one can see draws no frames, so the action waits a second at most, and
    /// with no window it runs at once.
    static func afterFirstFrame(in window: NSWindow? = nil, _ action: @escaping @MainActor () -> Void) {
        let workspace = Workspace.shared
        let window = window ?? (workspace.front ?? workspace.windows.last).flatMap { workspace.controller(of: $0)?.window }
        let controller = window?.windowController as? WindowController
        var frames = 0
        var clock: FrameClock?
        let run = {
            guard let waiting = clock else { return }
            waiting.attach(to: nil)
            clock = nil
            action()
        }
        clock = FrameClock { _ in
            // The display ticks before the window's first frame too, so the count starts once its tab is laid out.
            if frames > 0 || controller?.hasLaidOutSelection != false { frames += 1 }
            if frames == 2 { run() }
            return frames < 2
        }
        clock?.attach(to: window?.contentView)
        guard clock?.isAttached == true else {
            clock = nil
            return action()
        }
        clock?.start()
        Task { try? await Task.sleep(for: .seconds(1)); run() }
    }

    /// Runs an action once the app has gone a second since a time with no key, click or scroll and no frame of a
    /// motion, so its work lands on no one's typing or motion. It looks a moment from now at the soonest, so what the
    /// last step changed has been drawn, and again whenever something has happened since.
    static func whenQuiet(since start: TimeInterval = 0, _ action: @escaping @MainActor () -> Void) {
        func wait() -> TimeInterval {
            max(start, lastInput, FrameClock.lastFrame) + 1 - ProcessInfo.processInfo.systemUptime
        }
        after(max(wait(), 0.3)) { wait() > 0 ? whenQuiet(since: start, action) : action() }
    }

    /// Runs an action once no motion has stepped for a few frames, so work a motion's change needs, but not in its
    /// frames, lands once it settles.
    static func whenStill(_ action: @escaping @MainActor () -> Void) {
        after(0.1) {
            ProcessInfo.processInfo.systemUptime - FrameClock.lastFrame < 0.05 ? whenStill(action) : action()
        }
    }

    /// Runs an action after a time in the run loop's default mode, which a drag holds off.
    static func after(_ seconds: Double, _ action: @escaping @MainActor () -> Void) {
        RunLoop.main.add(Timer(timeInterval: seconds, repeats: false) { _ in MainActor.assumeIsolated(action) },
                         forMode: .default)
    }


    /// The window's content, which holds its SwiftUI view and keeps the system from moving the window. The empty
    /// toolbar's band reaches 14 points below the strip, over the splits' handles and the terminals' top rows, and the
    /// window server moves the window from a press anywhere in it that no view claims. AppKit only counts a view that
    /// takes the keyboard and overrides `mouseDown(with:)`, and SwiftUI leaves the band unclaimed when a view spans the
    /// window's top. So this view claims the whole window and passes every press through, and only the strip's empty
    /// row moves the window, on its own. The palette floats over it all in a SwiftUI view of its own, so what it
    /// changes as someone types never lays out the window's splits.
    private final class ContentView: NSView {
        let hosting: HostingView
        let palette: PaletteHost

        init(_ hosting: HostingView, palette: PaletteHost) {
            self.hosting = hosting
            self.palette = palette
            super.init(frame: .zero)
            hosting.autoresizingMask = [.width, .height]
            addSubview(hosting)
            addSubview(palette)
        }

        required init?(coder: NSCoder) { nil }

        override func resizeSubviews(withOldSize oldSize: NSSize) {
            super.resizeSubviews(withOldSize: oldSize)
            palette.palette.fit()
        }

        /// Flipped like the SwiftUI view, so a point means the same in both.
        override var isFlipped: Bool { true }
        override var acceptsFirstResponder: Bool { true }
        override var canBecomeKeyView: Bool { false }
        override var mouseDownCanMoveWindow: Bool { false }
        override func mouseDown(with event: NSEvent) {}
        override func hitTest(_ point: NSPoint) -> NSView? {
            let view = super.hitTest(point)
            return view === self ? nil : view
        }
    }

    /// The window's SwiftUI view, which takes every press itself.
    private final class HostingView: NSHostingView<WindowContent> {
        /// VoiceOver finds the strip and the splits in the window itself, not in a nameless group that spans it.
        override func isAccessibilityElement() -> Bool { false }

        /// SwiftUI answers a hit test over a tab's splits with the window once there are two, so VoiceOver and the UI
        /// tests would find nothing there. The view a click reaches answers instead, or else the element whose frame
        /// holds the point, as a divider's middle does.
        override func accessibilityHitTest(_ point: NSPoint) -> Any? {
            let element = super.accessibilityHitTest(point)
            guard element as AnyObject === window, let window else { return element }
            let local = convert(window.convertPoint(fromScreen: point), from: nil)
            let view = subviews.reversed().lazy.compactMap { $0.hitTest(local) }.first
            if let found = view?.accessibilityHitTest(point), found as AnyObject !== window { return found }
            return accessibilityChildren()?.last {
                ($0 as? NSAccessibilityElementProtocol)?.accessibilityFrame().contains(point) == true
            } ?? element
        }

        /// The strip places its tabs for a new width before SwiftUI lays the window out for it, so a resize lays the
        /// strip out once.
        override func setFrameSize(_ size: NSSize) {
            rootView.controller.strip.sync(width: size.width)
            super.setFrameSize(size)
        }

        /// Keeps the terminals' grids right under the strip, whatever the toolbar keeps. In a window the empty toolbar
        /// seats the window buttons in the strip's 52 points and keeps from 38 to 66 points by the version of macOS, so
        /// the inset can be negative, and in full screen there's no toolbar.
        override func layout() {
            let top = StripMotion.height - (safeAreaInsets.top - additionalSafeAreaInsets.top)
            if additionalSafeAreaInsets.top != top { additionalSafeAreaInsets.top = top }
            super.layout()
            rootView.controller.placeBadges()
        }
    }

    /// The palette's SwiftUI view over the window, which takes the pointer only while the palette is open.
    private final class PaletteHost: NSHostingView<PaletteView> {
        let palette: Palette

        init(_ palette: Palette) {
            self.palette = palette
            super.init(rootView: PaletteView(palette: palette))
            sizingOptions = []
            palette.host = self
        }

        required init(rootView: PaletteView) { fatalError() }
        required init?(coder: NSCoder) { nil }

        /// VoiceOver finds the open palette in the window itself, not in a nameless group that spans it.
        override func isAccessibilityElement() -> Bool { false }

        /// A closed palette shows nothing, so it gives accessibility nothing, as it takes no clicks. Otherwise the window
        /// lists what's left of it as its own, though none of it says the window is its parent.
        override func accessibilityChildren() -> [Any]? {
            palette.isOpen ? super.accessibilityChildren() : []
        }

        override func hitTest(_ point: NSPoint) -> NSView? {
            palette.isOpen ? super.hitTest(point) : nil
        }
    }

    /// A view behind a split that marks where it is in the window.
    struct Marker: NSViewRepresentable {
        let controller: WindowController
        let split: UUID

        func makeNSView(context: Context) -> NSView { Probe(controller: controller, split: split) }
        func updateNSView(_ view: NSView, context: Context) {}

        private final class Probe: NSView {
            let controller: WindowController
            let split: UUID
            init(controller: WindowController, split: UUID) {
                self.controller = controller
                self.split = split
                super.init(frame: .zero)
            }
            required init?(coder: NSCoder) { nil }
            override func viewDidMoveToWindow() {
                super.viewDidMoveToWindow()
                if window != nil { controller.mark(split, with: self) } else { controller.markerMoved(split) }
            }
            override func setFrameSize(_ size: NSSize) {
                super.setFrameSize(size)
                controller.markerMoved(split)
            }
            override func hitTest(_ point: NSPoint) -> NSView? { nil }
        }
    }
}

/// A view whose points run down from its top leading corner, as the strip's and SwiftUI's do.
final class FlippedView: NSView {
    override var isFlipped: Bool { true }
}
