import AppKit

/// Runs the menu items two kinds of key ask for that the menu bar can't run well itself: a key pressed again while AppKit
/// still flashes its menu's title, which would wait for the flash, and ⌘=, which shares ⌘+'s key.
@MainActor final class MenuKeys: NSObject {
    /// Runs the item such a key asks for, and returns whether it did, so the menus never see the key.
    static func run(_ key: NSEvent) -> Bool { repeats(key) || zoomsIn(key) }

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

    /// How long AppKit flashes a menu's title for a key that runs one of its items. A menu key within it of the last
    /// one makes `NSMenu.performKeyEquivalent` sleep the main thread 25 to 37 ms until the flash has shown. It's AppKit's
    /// own timing, measured on macOS 27.2, which no document gives.
    private static let flash: TimeInterval = 0.125
    /// The last key that ran a menu item, and the item it ran.
    private static var last: (key: NSEvent, item: NSMenuItem)?

    /// Notes each key that runs a menu item, as AppKit matched it, so the same key pressed again can run it at once.
    static func watch() {
        NotificationCenter.default.addObserver(self, selector: #selector(keyRan(_:)),
                                               name: NSMenu.didSendActionNotification, object: nil)
    }

    @objc private static func keyRan(_ note: Notification) {
        guard let key = NSApp.currentEvent, key.type == .keyDown,
              let item = note.userInfo?["MenuItem"] as? NSMenuItem else { return }
        last = (key, item)
    }

    /// Runs the item the same key last ran when the key comes again within AppKit's flash, as a quick ⌘T⌘T or a held
    /// ⌘⇧] does, so the main thread doesn't sleep through the frames that show it. A key on its own goes to the menus,
    /// which flash its menu's title. Returns whether it ran the item.
    private static func repeats(_ key: NSEvent) -> Bool {
        let modifiers: NSEvent.ModifierFlags = [.command, .shift, .option, .control]
        guard let (before, item) = last, key.keyCode == before.keyCode,
              key.modifierFlags.intersection(modifiers) == before.modifierFlags.intersection(modifiers),
              key.timestamp - before.timestamp < flash, let menu = item.menu, let action = item.action
        else { return false }
        last = (key, item)
        // The window's views take a key before the menus do.
        if key.window?.performKeyEquivalent(with: key) == true { return true }
        menu.update()
        return item.isEnabled && NSApp.sendAction(action, to: item.target, from: item)
    }
}
