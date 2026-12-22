import AppKit
import SwiftUI

/// The quick terminal: one terminal a keystroke away from any app, on a sheet of the window's glass that hangs under
/// the menu bar of the screen you're typing on. Its hotkey, its menu bar item and the palette bring it and send it
/// away, and so do ⌘W and a click in another window. It takes the keyboard without bringing Mutation forward, so the
/// app in front stays in front and has the keyboard back when the sheet leaves.
@MainActor @Observable package final class QuickTerminal: NSObject, NSWindowDelegate {
    package static let shared = QuickTerminal()

    /// The defaults key Settings keeps the menu bar item under.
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
    @ObservationIgnored private(set) var sheet: Sheet?
    /// The sheet's window, once a summon or a terminal kept from before has made it.
    package var window: NSWindow? { sheet }
    /// Where the sheet shows on the screen and how opaque in the display frame shown at `time`, as Core Animation draws
    /// it, while its window is ordered in.
    package func onScreen(at time: CFTimeInterval) -> (frame: CGRect, opacity: Double)? {
        sheet?.isVisible == true ? sheet?.shown(at: time) : nil
    }
    @ObservationIgnored private var item: NSStatusItem?
    /// Whether the sheet shows, or is on its way in, which the menus watch so their commands act on its terminal.
    private(set) var isShown = false
    /// Whether the sheet has slid away and shows nothing, so its terminal lets go of what it draws into.
    private(set) var isAway = true
    /// Where the sheet rests.
    @ObservationIgnored private var rest = CGRect.zero
    /// Counts the sheet's moves, so a dismissal another move interrupts never orders it out.
    @ObservationIgnored private var moves = 0
    /// Orders the sheet out a frame after it's away.
    @ObservationIgnored private lazy var clock = FrameClock { [weak self] _ in self?.orderOut() ?? false }
    /// The sheet's height, and how far down the screens the pointer was, as a drag on its bottom edge began.
    @ObservationIgnored private var resizing: (height: CGFloat, pointer: CGFloat)?

    /// Puts the item in the menu bar and listens for the hotkey, as Settings say. Once the main thread next goes idle,
    /// the sheet's terminal starts and the sheet is made, so the first summon makes neither in its frames and its text
    /// is there the moment it comes.
    func start() {
        applySettings()
        NotificationCenter.default.addObserver(forName: UserDefaults.didChangeNotification, object: nil,
                                               queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.applySettings() }
        }
        // It runs once, last as the main thread goes to wait, after Core Animation commits the pass's frame.
        let idle = CFRunLoopObserverCreateWithHandler(nil, CFRunLoopActivity.beforeWaiting.rawValue, false,
                                                      .max) { [weak self] _, _ in
            MainActor.assumeIsolated { self?.prepare() }
        }
        CFRunLoopAddObserver(CFRunLoopGetMain(), idle, .defaultMode)
    }

    /// Starts the sheet's terminal and makes the sheet ahead of a summon, unless no hotkey or menu bar item can summon
    /// it and no terminal was kept from before.
    private func prepare() {
        guard sheet == nil, HotkeyListener.shared.hotkey != nil || item != nil || workspace.quick != nil else { return }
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
    func ended(_ split: Split) {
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
        workspace.quick = workspace.makeTerminal()
        workspace.save()
    }

    private func makeSheet() -> Sheet {
        let screen = NSScreen.main ?? NSScreen.screens.first
        if let screen { rest = Self.frame(on: screen.frame, visible: screen.visibleFrame, share: share(on: screen)) }
        // It's made where it first shows, so its terminal measures its grid and attaches while it's away. A window
        // made with no size is on no screen, and its terminal's layer would keep a scale of 0 and show nothing.
        let sheet = Sheet(content: SheetContent(), rest: rest,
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
    func resize(to pointer: CGFloat, ended: Bool) {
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
    func performKeyEquivalent(_ event: NSEvent, in sheet: NSWindow) -> Bool {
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

    private func zoom(by step: Double?) {
        if let split = workspace.quick { workspace.zoom(split, by: step) }
    }

    // MARK: Links

    /// Opens a web link the terminal printed in a web tab of the window used last, and brings Mutation forward, unless
    /// it goes to the default browser.
    func open(_ url: URL) -> OpenURLAction.Result {
        let window = workspace.lastUsed
        guard workspace.open(url, from: window) else { return .systemAction }
        NSApp.activate()
        if let window { workspace.show(window) }
        return .handled
    }

    // MARK: Settings and the menu bar item

    private func applySettings() {
        HotkeyListener.shared.listen()
        let showsItem = UserDefaults.standard.object(forKey: Self.menuBarItemKey) as? Bool ?? true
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
        workspace.toggleSettings()
    }
}
