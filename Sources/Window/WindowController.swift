import AppKit
import SwiftUI
import Thrush

/// The AppKit window that shows one of the workspace's windows. It keeps the window's frame for the next launch,
/// tells the workspace when the window comes to the front or a person closes it, and hands each press, key and scroll in
/// the window to whatever takes it first.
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
    /// The keyboard, on its way between the window's splits.
    private(set) lazy var keyboard = Keyboard(of: self)
    /// The glass over the window, its title card and size badges.
    package private(set) lazy var overlay = Overlay(over: self)
    /// Where each tab's splits are and where they're going.
    private var motions: [UUID: SplitsMotion] = [:]
    /// Where the window's float is and where it's going.
    package let floatMotion = FloatMotion()
    /// When the app last took a key, click or scroll, in seconds of the system's uptime, which work that can wait keeps
    /// clear of.
    private(set) static var lastInput: TimeInterval = 0
    /// What a drag that started in the window holds, which Esc puts back instead of reaching the terminal. It stays
    /// until the drag ends, so the rest of a drag Esc ended does nothing.
    package var move: Move?
    private var monitor: Any?
    /// Ends a run of keyboard steps of a divider once its key stops repeating.
    private var stepping: Task<Void, Never>?

    /// Where a tab's splits are and where they're going, made when its view first asks.
    package func motion(of tab: Tab) -> SplitsMotion {
        if let motion = motions[tab.id] { return motion }
        let motion = SplitsMotion()
        motion.clock.attach(to: window?.contentView)
        motions[tab.id] = motion
        return motion
    }

    /// Whether the selected tab's splits have been laid out, which is where its terminals connect.
    var hasLaidOutSelection: Bool { motions[model.selection]?.size != nil }

    /// Lets a tab's motion go with its view, as the tab or its window closes or the tab moves to another, so a tab that
    /// comes back starts from where its splits are then.
    func release(motionOf tab: Tab) {
        motions.removeValue(forKey: tab.id)?.clock.attach(to: nil)
    }

    /// What steps the strip, the float and the palette, which follow the window's display until it closes.
    private var clocks: [FrameClock] { [strip.clock, floatMotion.clock, palette.clock] }

    /// Moves a tab's divider by one column or row of `split` toward `direction`, as ⌃⌘ and an arrow and VoiceOver do,
    /// and no further than a drag could. The splits follow at once as they follow a drag, until the key stops repeating.
    func step(_ divider: SplitTree.Divider, of tab: Tab, resizing split: UUID, toward direction: SplitTree.Direction) {
        guard let size = motion(of: tab).size, let resized = tab.splits[split] else { return }
        let bounds = CGRect(origin: .zero, size: size)
        let cell = TerminalSettings.cell(size: TerminalSettings().size(zoom: resized.zoom),
                                         scale: window?.backingScaleFactor ?? 2)
        guard let distance = SplitsView.step(divider, toward: direction, resizing: split, cell: cell, in: tab.tree,
                                             bounds: bounds) else { return }
        tab.isResizing = true
        tab.resize([divider], from: tab.tree, by: CGSize(width: distance, height: distance), in: bounds)
        stepping?.cancel()
        stepping = Task { [weak tab] in
            try? await Task.sleep(for: .seconds(0.5))
            guard !Task.isCancelled, let tab else { return }
            tab.isResizing = false
        }
    }

    // MARK: Floating

    /// Floats a split of the selected tab over the window's tabs. Its canvas lifts off the tab into the float's corner,
    /// while a split floating there already goes back in the same motion.
    func float(_ split: Split) {
        let tab = model.selectedTab
        guard tab.splits[split.id] != nil else { return }
        let canvas = motion(of: tab).canvases.first { $0.id == split.id && !$0.isClosing }
        let previous = model.float
        Workspace.shared.float(split)
        guard model.float?.split === split else { return }
        if let previous { land(previous) }
        floatMotion.start = canvas.map { SplitsView.belowStrip($0.frame.value) }
    }

    /// Puts the window's float back where it came from. A float with the keyboard keeps it when it goes back into the
    /// tab that shows.
    func putBack() {
        guard let float = model.float else { return }
        Workspace.shared.putBack(in: model)
        land(float)
        // The selected tab focuses it, as the float had the keyboard, so nothing else sends the keyboard after it.
        if float.hasKeyboard, model.selectedTab.splits[float.split.id] != nil { keyboard.focus(float.split.id) }
    }

    /// Sends a float's sheet after its split as the split goes into a tab: on Settle from its corner into its place in
    /// the tab that shows, or as the chip out of its handle that settles into another tab in the strip on Slide, as a
    /// dropped chip does. With Reduce Motion, or with a chip already in hand, it fades out.
    func land(_ float: Window.Float) {
        guard floatMotion.current?.float === float else { return }
        let tab = model.selectedTab, splits = motion(of: tab), chip = ChipPanel.shared
        let home = model.tabs.first { $0.splits[float.split.id] != nil }
        if tab.splits[float.split.id] != nil, !Motion.reducesMotion, let sheet = floatMotion.current {
            splits.arrive(float.split.id, from: sheet.grid(of: sheet.frame.value))
            floatMotion.handOff()
        } else if !Motion.reducesMotion, !chip.isShown, let window, let handle = floatMotion.handle,
                  let home, let slot = strip.slot(home.id) {
            let start = Move.screen(handle, in: window)
            chip.pickUp(home, split: float.split, at: CGPoint(x: start.midX, y: start.midY))
            floatMotion.handOff()
            chip.settle(into: Move.screen(strip.frame(of: slot), in: window), sliding: true) {}
        } else {
            floatMotion.fadeOut()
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
        window.contentView = ContentView(HostingView(rootView: WindowContent(controller: self)),
                                         palette: PaletteHost(palette))
        window.delegate = self
        for clock in clocks { clock.attach(to: window.contentView) }
        let name = Self.frameName(model.id)
        if let frame {
            window.setFrame(Self.onScreen(frame), display: false)
        } else if !window.setFrameUsingName(name) {
            place(window)
        }
        window.setFrameAutosaveName(name)
        strip.card.onChange = { [weak self] atOnce in self?.overlay.showTitleCard(atOnce: atOnce) }
        let input: NSEvent.EventTypeMask = [.keyDown, .leftMouseDown, .rightMouseDown, .otherMouseDown, .scrollWheel]
        monitor = NSEvent.addLocalMonitorForEvents(matching: input) { [weak self] event in
            let handled = MainActor.assumeIsolated {
                Self.lastInput = event.timestamp
                // A key a menu could take finds the menus showing what changed: they update now, and the key comes
                // back a moment later, once SwiftUI has rebuilt them.
                if event.type == .keyDown, event.modifierFlags.contains(.command), Menus.shared.update() {
                    DispatchQueue.main.async { NSApp.postEvent(event, atStart: true) }
                    return true
                }
                // A press, a keystroke or a scroll anywhere takes the title card away at once.
                self?.strip.card.dismiss()
                guard let self, event.window === self.window else { return false }
                // A keystroke or a scroll hides a split's handle with the pointer, and a press anywhere but on it hides
                // it for the selection, divider or click it starts.
                let pressing = event.type != .keyDown && event.type != .scrollWheel
                if pressing { self.keyboard.pressed() }
                self.motion(of: self.model.selectedTab).handles.hide(pressing: pressing)
                self.floatMotion.handles.hide(pressing: pressing)
                guard event.type == .keyDown else { return false }
                // 53 is Esc.
                if event.keyCode == 53, let move = self.move, !move.isDone {
                    move.cancel()
                    return true
                }
                return self.keyboard.holds(event) || MenuKeys.run(event)
            }
            return handled ? nil : event
        }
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
    /// it, and closes the list under the strip. The title card goes at once, and the tabs take back the width a close
    /// kept.
    package func windowDidResignKey(_ notification: Notification) {
        palette.cancel()
        closeList()
        strip.card.dismiss()
        strip.stopKeepingWidths()
    }

    package func windowWillClose(_ notification: Notification) {
        if let monitor { NSEvent.removeMonitor(monitor) }
        monitor = nil
        keyboard.cancel()
        palette.cancel(refocus: false)
        for clock in clocks { clock.attach(to: nil) }
        closeList(refocus: false)
        strip.card.onChange = nil
        overlay.close()
        Workspace.shared.windowWillClose(model)
        // ⇧⌘T makes a new window under the same name, which only one window can hold at a time.
        window?.setFrameAutosaveName("")
        // The window's views hold its controller, so they go with it.
        window?.contentView = nil
    }

    /// Opens Settings, with its first row selected for ⌘,, or closes it. It takes the place of the palette, the location
    /// field and New Tab's list, which hang there too.
    func toggleSettings(selectingFirst: Bool) {
        guard strip.list != .settings else { return closeList() }
        palette.cancel()
        if model.isLocating { model.isLocating = false }
        strip.listSelectsFirst = selectingFirst
        strip.list = .settings
    }

    /// Closes the list under the strip, and gives the keyboard back to the focused split unless something else is
    /// taking it.
    func closeList(refocus: Bool = true) {
        guard strip.list != nil else { return }
        strip.list = nil
        if refocus { keyboard.returnToSplit() }
    }

    /// The window's content, which holds its SwiftUI view and keeps the system from moving the window. The empty
    /// toolbar's band reaches 14 points below the strip, over the splits' handles and the terminals' top rows, and the
    /// window server moves the window from a press anywhere in it that no view claims. AppKit only counts a view that
    /// takes the keyboard and overrides `mouseDown(with:)`, and SwiftUI leaves the band unclaimed when a view spans the
    /// window's top. So this view claims the whole window and passes every press through, and only the strip's empty
    /// row moves the window, on its own. The palette floats over it all in a SwiftUI view of its own, so what it
    /// changes as someone types never lays out the window's splits.
    final class ContentView: NSView {
        let palette: PaletteHost

        init(_ hosting: HostingView, palette: PaletteHost) {
            self.palette = palette
            super.init(frame: .zero)
            hosting.sceneBridgingOptions = [.title]
            hosting.sizingOptions = []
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
    final class HostingView: NSHostingView<WindowContent> {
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
            rootView.controller.overlay.placeBadges()
        }
    }

    /// The palette's SwiftUI view over the window, which takes the pointer only while the palette is open.
    final class PaletteHost: NSHostingView<PaletteView> {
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
}

/// A view whose points run down from its top leading corner, as the strip's and SwiftUI's do.
final class FlippedView: NSView {
    override var isFlipped: Bool { true }
}
