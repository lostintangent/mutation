import AppKit

extension Palette {
    /// The palette's own list over a window: the other tabs in every window, the menu bar's commands and, once
    /// something's typed, the settings and the favorite and recent folders. With nothing typed the tabs come most
    /// recently shown first, so ⇧⌘P and Return go back to the last one, and the commands run from the palette last come
    /// first.
    static func workspace(for window: Window) -> List {
        let workspace = Workspace.shared
        let several = workspace.windows.count > 1
        let tabs = workspace.windows
            .flatMap { owner in owner.tabs.map { (owner: owner, tab: $0) } }
            .filter { $0.tab !== window.selectedTab }
            .enumerated()
            .sorted { ($0.element.tab.lastShown, -$0.offset) > ($1.element.tab.lastShown, -$1.offset) }
            .map { _, entry in
                let (owner, tab) = entry
                // A tab in another window names it as the Window menu does, by its title.
                return Row(id: "tab \(tab.id)", icon: .tab(tab), title: tab.shownTitle,
                           detail: several && owner !== window ? .text(owner.selectedTab.shownTitle) : nil) { _ in
                    owner.selection = tab.id
                    if owner !== window { workspace.show(owner) }
                }
            }
        let used = usedCommands
        let commands = commands(in: NSApp.mainMenu)
            .enumerated()
            .sorted { first, second in
                let a = used.firstIndex(of: first.element.title) ?? used.count
                let b = used.firstIndex(of: second.element.title) ?? used.count
                return (a, first.offset) < (b, second.offset)
            }
            .map { row(for: $0.element) }
        var seen = Set<URL>()
        let folders = (workspace.favorites + workspace.recents)
            .filter { $0.isFolder && seen.insert($0.url).inserted }
            .map { location in
                Row(id: "folder \(location.url.path(percentEncoded: false))", icon: .symbol(Symbol.folder),
                    title: location.url.lastPathComponent, detail: .text(location.text)) { option in
                    workspace.open(location, in: window, inSplit: option)
                }
            }
        let settings = Setting.allCases.map { setting in
            Row(id: "setting \(setting.title)", icon: .symbol(setting.symbol), title: setting.title,
                detail: .setting(setting)) { _ in
                let controller = workspace.controller(of: window)
                setting.act(in: controller?.window) { controller?.palette.show($0) }
            }
        }
        return List { typed in
            rank([Section(title: "Tabs", rows: tabs), Section(title: "Actions", rows: commands),
                  Section(title: "Settings", rows: typed.isEmpty ? [] : settings),
                  Section(title: "Folders", rows: typed.isEmpty ? [] : folders)], for: typed)
        }
    }

    // MARK: The menu bar's commands

    /// The menu bar's commands as they stand: each enabled command in each menu, with the app's own menu last. It
    /// leaves out the Help menu, submenus, alternates, the system's list of windows, the commands that show a tab by
    /// its number, since tabs are rows by name, the palette's own command, and a command that's a setting, such as
    /// Theme, which the palette lists as the setting.
    static func commands(in bar: NSMenu?) -> [NSMenuItem] {
        guard let menus = bar?.items.compactMap(\.submenu), !menus.isEmpty else { return [] }
        return (menus.dropFirst() + menus.prefix(1))
            .filter { $0 !== NSApp?.helpMenu }
            .flatMap { menu in
                // Each item is enabled as the menu bar would show it now, for the view that has the keyboard.
                menu.update()
                return menu.items.filter { item in
                    item.isEnabled && !item.isHidden && !item.isAlternate && !item.isSeparatorItem
                        && item.submenu == nil && item.action != nil && !(item.target is NSWindow)
                        && item.title != command && !showsTab(item) && Setting(rawValue: item.title) == nil
                }
            }
    }

    /// A command's row, with its menu's symbol, its shortcut and, for a toggle that's on, its checkmark.
    private static func row(for item: NSMenuItem) -> Row {
        let title = item.title
        // A command's symbol draws at the medium weight of the rows' other symbols, which reads beside its title.
        let icon = item.image.map { $0.withSymbolConfiguration(.init(pointSize: 13, weight: .medium)) ?? $0 }
        return Row(id: "command \(title)", icon: icon.map { .image($0) }, title: title,
                   detail: item.state == .on ? .on : shortcut(of: item).map { .text($0) }) { _ in run(title) }
    }

    /// Whether an item shows a tab by its number, as ⌘1 through ⌘9 do.
    private static func showsTab(_ item: NSMenuItem) -> Bool {
        item.keyEquivalentModifierMask.intersection(.deviceIndependentFlagsMask) == .command
            && item.keyEquivalent.count == 1 && ("1"..."9").contains(item.keyEquivalent)
    }

    /// Runs the command the menu bar holds now under a title, since SwiftUI may have built its menus again since the
    /// palette opened, and puts it first among the commands used last.
    private static func run(_ title: String) {
        guard let item = commands(in: NSApp.mainMenu).first(where: { $0.title == title }), let menu = item.menu
        else { return }
        usedCommands = Array(([title] + usedCommands.filter { $0 != title }).prefix(20))
        menu.performActionForItem(at: menu.index(of: item))
    }

    /// The commands run from the palette, the latest first, by title.
    private static var usedCommands: [String] {
        get { UserDefaults.standard.stringArray(forKey: "paletteCommands") ?? [] }
        set { UserDefaults.standard.set(newValue, forKey: "paletteCommands") }
    }

    /// A command's shortcut as a menu shows it, such as ⇧⌘D.
    static func shortcut(of item: NSMenuItem) -> String? {
        let key = item.keyEquivalent
        guard let scalar = key.unicodeScalars.first else { return nil }
        var flags = item.keyEquivalentModifierMask
        // A capital letter stands for the letter with Shift.
        if key != key.lowercased() { flags.insert(.shift) }
        var text = (flags.contains(.function) ? "fn" : "") + flags.symbols
        let names: [Int: String] = [
            0x0D: "↩", 0x03: "⌤", 0x09: "⇥", 0x1B: "⎋", 0x08: "⌫", 0x7F: "⌫", 0x20: "Space",
            NSUpArrowFunctionKey: "↑", NSDownArrowFunctionKey: "↓", NSLeftArrowFunctionKey: "←",
            NSRightArrowFunctionKey: "→", NSDeleteFunctionKey: "⌦", NSHomeFunctionKey: "↖", NSEndFunctionKey: "↘",
            NSPageUpFunctionKey: "⇞", NSPageDownFunctionKey: "⇟",
        ]
        let code = Int(scalar.value)
        if let name = names[code] {
            text += name
        } else if (NSF1FunctionKey...NSF35FunctionKey).contains(code) {
            text += "F\(code - NSF1FunctionKey + 1)"
        } else {
            text += key.uppercased()
        }
        return text
    }
}
