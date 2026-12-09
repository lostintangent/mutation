import AppKit
import Carbon.HIToolbox
import SwiftUI
import Thrush

/// The quick terminal: one terminal a keystroke away from any app, on a sheet of the window's glass that hangs under
/// the menu bar of the screen you're typing on. Its hotkey, its menu bar item and the palette bring it and send it
/// away, and so do ⌘W and a click in another window. It takes the keyboard without bringing Mutation forward, so the
/// app in front stays in front and has the keyboard back when the sheet leaves.
@MainActor @Observable package final class QuickTerminal: NSObject, NSWindowDelegate {
    package static let shared = QuickTerminal()

    /// The defaults Settings keeps the hotkey and the menu bar item in.
    package nonisolated static let hotkeyKey = "quickTerminalHotkey"
    nonisolated static let menuBarItemKey = "showsMenuBarItem"
    /// The share of each screen's height the sheet takes there, by the screen's name.
    private static let sharesKey = "quickTerminalHeights"

    /// How far inside the screen's sides and under its menu bar the sheet hangs.
    static let inset = CGSize(width: 8, height: 6)
    /// The share of a screen's height the sheet takes until its bottom edge is dragged.
    static let share = 0.45
    /// The least height the bottom edge leaves, a few rows with the grid's padding.
    static let minimumHeight: CGFloat = 96

    @ObservationIgnored private let workspace = Workspace.shared
    @ObservationIgnored fileprivate private(set) var sheet: Sheet?
    /// The sheet's window, once a summon or a terminal kept from before has made it.
    package var window: NSWindow? { sheet }
    /// Where the sheet shows on the screen and how opaque in the display frame shown at `time`, as Core Animation draws
    /// it, while its window is ordered in.
    package func onScreen(at time: CFTimeInterval) -> (frame: CGRect, opacity: Double)? {
        sheet?.isVisible == true ? sheet?.shown(at: time) : nil
    }
    @ObservationIgnored private var item: NSStatusItem?
    @ObservationIgnored private var hotkey: Hotkey?
    /// Whether the sheet shows, or is on its way in, which the menus watch so their commands act on its terminal.
    private(set) var isShown = false
    /// Whether the sheet has slid away and shows nothing, so its terminal lets go of what it draws into.
    fileprivate private(set) var isAway = true
    /// Whether Settings is recording a new hotkey, while the old one types into it rather than calling the sheet.
    private(set) var isRecordingHotkey = false { didSet { applySettings() } }
    @ObservationIgnored private var recorder: Any?
    /// Where the sheet rests.
    @ObservationIgnored private var rest = CGRect.zero
    /// Counts the sheet's moves, so a dismissal another move interrupts never orders it out.
    @ObservationIgnored private var moves = 0
    /// Orders the sheet out a frame after it's away.
    @ObservationIgnored private lazy var clock = FrameClock { [weak self] _ in self?.orderOut() ?? false }
    /// The sheet's height, and how far down the screens the pointer was, as a drag on its bottom edge began.
    @ObservationIgnored private var resizing: (height: CGFloat, pointer: CGFloat)?

    /// Puts the item in the menu bar and listens for the hotkey, as Settings say. Once the launch first leaves the main
    /// thread idle, the sheet's terminal starts and the sheet is made, so the first summon makes neither in its frames
    /// and its text is there the moment it comes.
    func start() {
        applySettings()
        NotificationCenter.default.addObserver(forName: UserDefaults.didChangeNotification, object: nil,
                                               queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.applySettings() }
        }
        // It runs once, last as the main thread goes to wait, after Core Animation commits the launch's frame.
        let idle = CFRunLoopObserverCreateWithHandler(nil, CFRunLoopActivity.beforeWaiting.rawValue, false,
                                                      .max) { [weak self] _, _ in
            MainActor.assumeIsolated { self?.prepare() }
        }
        CFRunLoopAddObserver(CFRunLoopGetMain(), idle, .defaultMode)
    }

    /// Starts the sheet's terminal and makes the sheet ahead of a summon, unless no hotkey or menu bar item can summon
    /// it and no terminal was kept from before.
    private func prepare() {
        guard sheet == nil, hotkey != nil || item != nil || workspace.quick != nil else { return }
        if workspace.quick?.hasEnded ?? true { startTerminal() }
        _ = makeSheet()
    }

    func toggle() {
        isShown ? dismiss() : summon()
    }

    /// Slides the sheet down under the menu bar of the screen you're typing on, with its terminal's text already there
    /// and the keyboard in it from the first frame. Its terminal starts in the home folder the first time.
    func summon() {
        if workspace.quick?.hasEnded ?? true { startTerminal() }
        let sheet = self.sheet ?? makeSheet()
        guard let screen = NSScreen.main ?? NSScreen.screens.first else { return }
        rest = Self.frame(on: screen.frame, visible: screen.visibleFrame, share: share(on: screen))
        sheet.place(rest, under: screen.frame.maxY)
        let reducesMotion = Motion.reducesMotion
        // It comes from a height above where it rests, clear, or from where it shows on its way out.
        let start = sheet.isVisible ? nil : Sheet.Place(rise: reducesMotion ? 0 : rest.height, opacity: 0)
        isShown = true
        isAway = false
        moves += 1
        sheet.move(rise: 0, opacity: 1, from: start, on: reducesMotion ? Motion.fade(0.15) : Motion.settle)
        sheet.makeKeyAndOrderFront(nil)
        // A sheet summoned again on its way out is key already.
        workspace.quick?.isInFront = sheet.isKeyWindow
    }

    /// Slides the sheet back up as it fades, and gives the keyboard back to the app that had it.
    func dismiss() {
        guard isShown, let sheet else { return }
        isShown = false
        resizing = nil
        workspace.quick?.isInFront = false
        let reducesMotion = Motion.reducesMotion
        moves += 1
        let move = moves
        // Both take 0.2 s, without a bounce. With Reduce Motion it fades where it is.
        sheet.move(rise: reducesMotion ? nil : rest.height, opacity: 0, on: Motion.fade(reducesMotion ? 0.15 : 0.2)) {
            [weak self] in
            guard let self, move == moves else { return }
            // The window server keeps the last frame of a window ordered out, so the sheet's terminal lets its
            // surfaces go while the sheet shows nothing, and the sheet orders out a frame later.
            isAway = true
            clock.attach(to: sheet.contentView)
            clock.start()
        }
    }

    private func orderOut() -> Bool {
        guard isAway, let sheet else { return false }
        sheet.orderOut(nil)
        if workspace.quick?.hasEnded == true { startTerminal() }
        return false
    }

    /// The sheet's terminal is in front of a person while the sheet has the keyboard, so its bells ring rather than
    /// notify.
    package func windowDidBecomeKey(_ notification: Notification) {
        workspace.quick?.isInFront = isShown
    }

    /// A click in another window, or another app coming forward, sends the sheet away.
    package func windowDidResignKey(_ notification: Notification) {
        // The paste sheet takes the keyboard from the sheet it asks on, which stays.
        guard sheet?.attachedSheet == nil else { return }
        workspace.quick?.isInFront = false
        dismiss()
    }

    /// The sheet leaves when its terminal's program ends, and a new terminal starts once it's away.
    fileprivate func ended(_ split: Split) {
        guard workspace.quick === split else { return }
        if isShown {
            dismiss()
        } else if sheet?.isVisible != true {
            startTerminal()
        }
    }

    /// Starts a terminal in the home folder in place of one whose program ended. The sheet's view attaches it while
    /// the sheet is away, so the next summon finds its prompt already there.
    private func startTerminal() {
        workspace.quick?.isClosed = true
        workspace.quick = workspace.terminal()
        workspace.save()
    }

    private func makeSheet() -> Sheet {
        let screen = NSScreen.main ?? NSScreen.screens.first
        if let screen { rest = Self.frame(on: screen.frame, visible: screen.visibleFrame, share: share(on: screen)) }
        // It's made where it first shows, so its terminal measures its grid and attaches while it's away. A window
        // made with no size is on no screen, and its terminal's layer would keep a scale of 0 and show nothing.
        let sheet = Sheet(content: SheetContent(workspace: workspace), rest: rest,
                          under: screen?.frame.maxY ?? rest.maxY)
        sheet.delegate = self
        sheet.contentView?.layoutSubtreeIfNeeded()
        self.sheet = sheet
        return sheet
    }

    // MARK: Where it hangs

    /// Where the sheet rests on a screen: inside its sides and under its menu bar, `share` of the screen's height tall,
    /// and never shorter than a few rows or longer than the screen leaves below the menu bar.
    static func frame(on screen: CGRect, visible: CGRect, share: Double) -> CGRect {
        let top = visible.maxY - inset.height
        let tallest = max(minimumHeight, top - visible.minY - inset.height)
        let height = min(max((screen.height * share).rounded(), minimumHeight), tallest)
        return CGRect(x: visible.minX + inset.width, y: top - height, width: visible.width - 2 * inset.width,
                      height: height)
    }

    /// Moves the sheet's bottom edge with the pointer, at `pointer` points down the screens, and keeps the height for
    /// the screen once the drag ends.
    fileprivate func resize(to pointer: CGFloat, ended: Bool) {
        guard let sheet, let screen = sheet.screen else { return }
        let start = resizing ?? (rest.height, pointer)
        resizing = ended ? nil : start
        rest = Self.frame(on: screen.frame, visible: screen.visibleFrame,
                          share: (start.height + pointer - start.pointer) / screen.frame.height)
        sheet.place(rest, under: screen.frame.maxY)
        guard ended else { return }
        var shares = UserDefaults.standard.dictionary(forKey: Self.sharesKey) ?? [:]
        shares[screen.localizedName] = rest.height / screen.frame.height
        UserDefaults.standard.set(shares, forKey: Self.sharesKey)
    }

    private func share(on screen: NSScreen) -> Double {
        UserDefaults.standard.dictionary(forKey: Self.sharesKey)?[screen.localizedName] as? Double ?? Self.share
    }

    // MARK: Keys

    /// The menu commands the sheet answers itself, since the menu bar is the app in front's while it shows: Close, the
    /// zoom, and the edits the terminal takes. Find's keys reach the terminal on their own.
    fileprivate func performKeyEquivalent(_ event: NSEvent, in sheet: NSWindow) -> Bool {
        let modifiers = event.modifierFlags.intersection([.command, .option, .control, .shift])
        guard let key = event.charactersIgnoringModifiers?.lowercased(),
              // ⌘+ is ⇧⌘= on most keyboards, and every other shortcut here is ⌘ alone.
              modifiers == .command || modifiers == [.command, .shift] && key == "+" else { return false }
        let edit: Selector? = switch key {
        case "c": #selector(NSText.copy(_:))
        case "v": #selector(NSText.paste(_:))
        case "a": #selector(NSResponder.selectAll(_:))
        default: nil
        }
        if let edit { return sheet.firstResponder?.tryToPerform(edit, with: nil) ?? false }
        switch key {
        case "w": dismiss()
        case "=", "+": zoom(by: 1)
        case "-": zoom(by: -1)
        case "0": zoom(by: nil)
        default: return false
        }
        return true
    }

    /// Zooms the terminal in or out by `step` points, or back to the Settings size without one.
    private func zoom(by step: Double?) {
        guard let split = workspace.quick else { return }
        let settings = TerminalSettings()
        split.zoom = step.map { settings.zoom(split.zoom, steppedBy: $0) } ?? 0
        workspace.save()
    }

    // MARK: Links

    /// Opens a web link the terminal printed in a web tab of the window used last, and brings Mutation forward, unless
    /// it goes to the default browser.
    fileprivate func open(_ url: URL) -> OpenURLAction.Result {
        let inBrowser = NSApp.currentEvent?.modifierFlags.contains(.shift) == true
        guard !inBrowser, ["http", "https"].contains(url.scheme?.lowercased()) else { return .systemAction }
        let window = workspace.front ?? workspace.windows.last
        NSApp.activate()
        workspace.open(Location(url), in: window)
        if let window { workspace.show(window) }
        return .handled
    }

    // MARK: Settings and the menu bar item

    /// Records the next key typed in `window` with a modifier as the hotkey. Esc stops recording, and Delete clears the
    /// hotkey. Every other key typed in the window goes to the recording until it stops. It watches AppKit's key events
    /// because the system registers a hotkey by its key code, which SwiftUI's key presses don't carry.
    func recordHotkey(in window: NSWindow?) {
        guard let window, recorder == nil else { return }
        isRecordingHotkey = true
        recorder = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self, weak window] event in
            guard event.window === window else { return event }
            MainActor.assumeIsolated { self?.record(event) }
            return nil
        }
    }

    func stopRecordingHotkey() {
        guard let recorder else { return }
        NSEvent.removeMonitor(recorder)
        self.recorder = nil
        isRecordingHotkey = false
    }

    private func record(_ key: NSEvent) {
        let defaults = UserDefaults.standard
        switch Int(key.keyCode) {
        case kVK_Escape: break
        case kVK_Delete, kVK_ForwardDelete: defaults.removeObject(forKey: Self.hotkeyKey)
        default:
            guard let hotkey = Hotkey(key) else { return NSSound.beep() }
            defaults.set(hotkey.rawValue, forKey: Self.hotkeyKey)
        }
        stopRecordingHotkey()
    }

    private func applySettings() {
        let defaults = UserDefaults.standard
        let hotkey = isRecordingHotkey ? nil : defaults.string(forKey: Self.hotkeyKey).flatMap(Hotkey.init(rawValue:))
        if hotkey != self.hotkey {
            self.hotkey = hotkey
            Hotkey.listen(for: hotkey) { [weak self] in self?.toggle() }
        }
        let showsItem = defaults.object(forKey: Self.menuBarItemKey) as? Bool ?? true
        if showsItem, item == nil {
            item = makeItem()
        } else if !showsItem, let item {
            NSStatusBar.system.removeStatusItem(item)
            self.item = nil
        }
    }

    /// Mutation's mark in the menu bar. A click summons the sheet, and a Control-click or right-click offers Settings
    /// and Quit. It's AppKit's status item because SwiftUI's `MenuBarExtra` opens its menu or window on every click,
    /// so a click couldn't summon the sheet.
    private func makeItem() -> NSStatusItem {
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        if let button = item.button {
            let image = NSImage(named: "MenuBarItem") ?? NSImage(systemSymbolName: "apple.terminal",
                                                                 accessibilityDescription: nil)
            image?.isTemplate = true
            button.image = image
            button.setAccessibilityLabel("Quick Terminal")
            button.toolTip = "Quick Terminal"
            button.target = self
            button.action = #selector(click)
            button.sendAction(on: [.leftMouseUp, .rightMouseUp])
        }
        return item
    }

    @objc private func click(_ button: NSStatusBarButton) {
        guard let event = NSApp.currentEvent, event.type == .rightMouseUp || event.modifierFlags.contains(.control)
        else { return toggle() }
        let menu = NSMenu()
        menu.addItem(withTitle: "Settings…", action: #selector(openSettings), keyEquivalent: ",").target = self
        menu.addItem(.separator())
        menu.addItem(withTitle: "Quit Mutation", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        // The item shows a menu it holds in place of its action.
        item?.menu = menu
        button.performClick(nil)
        item?.menu = nil
    }

    /// Brings Mutation forward with Settings open, as the app menu's Settings does.
    @objc private func openSettings() {
        NSApp.activate()
        guard let menu = NSApp.mainMenu?.items.first?.submenu,
              let index = menu.items.firstIndex(where: { $0.keyEquivalent == "," }) else { return }
        menu.performActionForItem(at: index)
    }
}

/// The sheet's window: a window with no title bar or buttons that takes the keyboard without bringing Mutation forward,
/// on every Space and over full-screen apps, below the menu bar. It reaches from where the sheet rests up to the top of
/// the screen and holds still while the sheet slides and fades inside it on Core Animation, which moves it on every
/// frame of the display whatever the main thread is doing. A window under it draws the sheet's shadow and lets clicks
/// through to what's under it, as a window's shadow does. It's an AppKit panel because only a nonactivating panel
/// takes the keyboard without bringing the app forward, and SwiftUI's windows have no such style.
private final class Sheet: NSPanel {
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
            if appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua {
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

/// The sheet's terminal on the window's material, drawn as every terminal in the app is, over a bottom edge that
/// resizes the sheet.
private struct SheetContent: View {
    let workspace: Workspace
    private var settings = TerminalSettings()

    init(workspace: Workspace) {
        self.workspace = workspace
    }

    var body: some View {
        ZStack(alignment: .bottom) {
            WindowMaterial()
            if let split = workspace.quick, case .terminal(let client) = split.content {
                TerminalView(client, isActive: !QuickTerminal.shared.isAway, settings: settings, zoom: split.zoom) {
                    QuickTerminal.shared.sheet
                }
                    .id(split.id)
                    .environment(\.openURL, OpenURLAction { QuickTerminal.shared.open($0) })
                    .onChange(of: split.hasEnded, initial: true) { _, ended in
                        if ended { QuickTerminal.shared.ended(split) }
                    }
            }
            Color.clear
                .frame(maxWidth: .infinity, maxHeight: 6)
                .contentShape(Rectangle())
                .pointerStyle(.frameResize(position: .bottom))
                // The sheet grows under the pointer as it drags, so the drag reads where each of its events
                // happened on the screens. A busy app can handle the press after the pointer has moved on, and the
                // edge would trail the pointer for the rest of the drag.
                .gesture(DragGesture(minimumDistance: 0)
                    .onChanged { _ in QuickTerminal.shared.resize(to: pointer, ended: false) }
                    .onEnded { _ in QuickTerminal.shared.resize(to: pointer, ended: true) })
        }
        .ignoresSafeArea()
    }

    /// How far down the screens the event the drag is handling happened.
    private var pointer: CGFloat {
        NSApp.currentEvent?.cgEvent?.location.y ?? (NSScreen.screens.first?.frame.maxY ?? 0) - NSEvent.mouseLocation.y
    }
}
