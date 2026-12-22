import AppKit
import SwiftUI

/// The menu commands for windows, tabs, splits and pages, acting on the window in front.
struct WorkspaceCommands: Commands {
    private let workspace = Workspace.shared
    private let quickTerminal = QuickTerminal.shared
    private let updater = Updater.shared
    private var settings = TerminalSettings()
    private var window: Window? { workspace.front }
    /// What the menus show of the window in front, which the commands read rather than the window and its tab.
    private var shown: MenuState { Menus.shared.state }

    var body: some Commands {
        CommandGroup(after: .appInfo) {
            if updater.ready != nil {
                Button("Restart to Update…", symbol: Symbol.restartToUpdate) { ReleaseNotes.shared.showUpdate() }
            } else {
                Button("Check for Updates…", symbol: Symbol.checkForUpdates) { updater.checkNow() }
            }
        }
        CommandGroup(replacing: .appSettings) {
            Button("Settings…", symbol: Symbol.settings, action: toggleSettings)
                .keyboardShortcut(",")
            Toggle("Secure Keyboard Entry", symbol: Symbol.secureKeyboardEntry,
                   isOn: Bindable(SecureKeyboardEntry.shared).isOn)
        }
        CommandGroup(replacing: .help) {
            Button("What's New", symbol: Symbol.whatsNew) { ReleaseNotes.shared.showRunning() }
        }
        CommandGroup(after: .appTermination) {
            Button("Quit and Close All Terminals", symbol: Symbol.quitAndClose) {
                WindowController.closeAll(in: NSApp.mainWindow) {
                    workspace.closesTerminals = true
                    NSApp.terminate(nil)
                }
            }
            .keyboardShortcut("q", modifiers: [.command, .option])
        }
        CommandGroup(replacing: .sidebar) {}
        CommandGroup(replacing: .newItem) {
            Button("New Tab", symbol: Symbol.newTab) {
                guard let window else { return newWindow() }
                workspace.newTab(in: window)
            }
            .keyboardShortcut("t")
            Button("New Window", symbol: Symbol.newWindow) { newWindow() }
                .keyboardShortcut("n")
            Divider()
            Button("Split Right", symbol: Symbol.splitRight) { split(.horizontal) }
                .keyboardShortcut("d")
                .disabled(!shown.hasWindow)
            Button("Split Down", symbol: Symbol.splitDown) { split(.vertical) }
                .keyboardShortcut("d", modifiers: [.command, .shift])
                .disabled(!shown.hasWindow)
            ForEach(shown.kind.other.splits, id: \.title) { item in
                Button(item.title, symbol: item.symbol) { split(item.axis, opening: shown.kind.other) }
                    .disabled(!shown.hasWindow)
            }
        }
        CommandGroup(replacing: .saveItem) {
            // The menu can't watch which window is in front, so Close is always on.
            Button("Close", symbol: Symbol.close) {
                // Another window in front, such as About, closes as any Mac window does.
                guard let window, let controller = NSApp.keyWindow?.windowController as? WindowController else {
                    NSApp.keyWindow?.performClose(nil)
                    return
                }
                controller.close(window.selectedTab.focused)
            }
            .keyboardShortcut("w")
            Button("Close Window", symbol: Symbol.closeWindow) { NSApp.mainWindow?.performClose(nil) }
                .keyboardShortcut("w", modifiers: [.command, .shift])
                .disabled(!shown.hasWindow)
            Button("Reopen Closed Tab", symbol: Symbol.reopen) { workspace.reopen(in: window) }
            .keyboardShortcut("t", modifiers: [.command, .shift])
            .disabled(!shown.canReopen)
            Divider()
            Button("Clear Recents", symbol: Symbol.clearRecents) { workspace.clearRecents() }
                .disabled(!shown.hasRecents)
        }
        CommandGroup(after: .pasteboard) {
            // The terminal with the keyboard selects the output of the command at the top of its view, or of the last
            // one to finish at the latest.
            Button("Select Output", symbol: Symbol.selectOutput) {
                NSApp.sendAction(Selector(("selectOutput:")), to: nil, from: nil)
            }
            .keyboardShortcut("a", modifiers: [.command, .shift])
            .disabled(!shown.hasTerminal)
        }
        CommandGroup(after: .toolbar) {
            // The window's monitor takes ⌘= for ⌘+, since they share a key.
            Button("Zoom In", symbol: Symbol.zoomIn) { zoom(by: 1) }
                .keyboardShortcut("+")
                .disabled(!canZoom(by: 1))
            Button("Zoom Out", symbol: Symbol.zoomOut) { zoom(by: -1) }
                .keyboardShortcut("-")
                .disabled(!canZoom(by: -1))
            Button("Actual Size", symbol: Symbol.actualSize) { zoom(by: nil) }
                .keyboardShortcut("0")
                .disabled(shown.zoom == 0)
            Divider()
            // A page's commands act on the window's page, which the quick terminal's sheet covers while it shows. Over
            // a terminal they stay in the menu, disabled.
            Button("Back", symbol: Symbol.back) { shown.page?.goBack() }
                .disabled(shown.page?.canGoBack != true)
                .keyboardShortcut("[")
            Button("Forward", symbol: Symbol.forward) { shown.page?.goForward() }
                .disabled(shown.page?.canGoForward != true)
                .keyboardShortcut("]")
            Button("Reload Page", symbol: Symbol.reload) { shown.page?.reload() }
                .disabled(shown.page == nil)
                .keyboardShortcut("r")
            // Find acts on a terminal too, since a disabled item would still take ⌘F and ⌘G from its find bar.
            Button("Find…", symbol: Symbol.find) { find(.showFindInterface) }
                .keyboardShortcut("f")
                .disabled(!shown.canFind)
            Button("Find Next", symbol: Symbol.findNext) { find(.nextMatch) }
                .keyboardShortcut("g")
                .disabled(!shown.canFind)
            Button("Find Previous", symbol: Symbol.findPrevious) { find(.previousMatch) }
                .keyboardShortcut("g", modifiers: [.command, .shift])
                .disabled(!shown.canFind)
            Divider()
            Button(Palette.command, symbol: Symbol.palette) {
                window.map { workspace.controller(of: $0)?.palette.toggle() }
            }
            .keyboardShortcut("p", modifiers: [.command, .shift])
            .disabled(!shown.hasWindow)
            Button("Theme", symbol: Symbol.theme) {
                window.map { workspace.controller(of: $0)?.palette.show(Gallery.shared.list) }
            }
            .disabled(!shown.hasWindow)
            Button("Open Location", symbol: Symbol.openLocation) {
                window?.isLocating = true
            }
            .keyboardShortcut("l")
            .disabled(!shown.hasWindow)
        }
        CommandGroup(before: .windowArrangement) {
            Button("Show Previous Tab", symbol: Symbol.previousTab) {
                window?.selectTab(offset: -1)
            }
                .keyboardShortcut("[", modifiers: [.command, .shift])
                .disabled(!shown.hasOtherTabs)
            Button("Show Next Tab", symbol: Symbol.nextTab) {
                window?.selectTab(offset: 1)
            }
                .keyboardShortcut("]", modifiers: [.command, .shift])
                .disabled(!shown.hasOtherTabs)
            Button("Rename Tab", symbol: Symbol.renameTab) {
                if let window { window.renaming = window.selectedTab.id }
            }
                .disabled(!shown.canRename)
            Button(shown.isMuted ? "Unmute Tab" : "Mute Tab",
                   symbol: shown.isMuted ? Symbol.unmute : Symbol.mute) {
                if let tab = window?.selectedTab { workspace.toggleMute(tab) }
            }
                .disabled(!shown.hasWindow)
            Button("Move Tab to New Window", symbol: Symbol.moveToNewWindow) {
                if let window { workspace.moveToNewWindow(window.selectedTab, from: window) }
            }
                .disabled(!shown.hasOtherTabs)
            Button("Merge All Windows", symbol: Symbol.mergeAllWindows) {
                if let window { workspace.mergeAllWindows(into: window) }
            }
                .disabled(!shown.hasOtherWindows)
            // ⌘9 shows the last tab, whatever the count.
            ForEach(1...9, id: \.self) { number in
                Button("Show Tab \(number)") { selectTab(number) }
                    .keyboardShortcut(KeyEquivalent(Character(String(number))))
                    .disabled(shown.tabs < (number == 9 ? 1 : number))
            }
            Divider()
            Button("Focus Split Left", symbol: Symbol.focusLeft) { focus(.left) }
                .keyboardShortcut(.leftArrow, modifiers: [.command, .option])
                .disabled(!shown.neighbors.contains(.left))
            Button("Focus Split Right", symbol: Symbol.focusRight) { focus(.right) }
                .keyboardShortcut(.rightArrow, modifiers: [.command, .option])
                .disabled(!shown.neighbors.contains(.right))
            Button("Focus Split Up", symbol: Symbol.focusUp) { focus(.up) }
                .keyboardShortcut(.upArrow, modifiers: [.command, .option])
                .disabled(!shown.neighbors.contains(.up))
            Button("Focus Split Down", symbol: Symbol.focusDown) { focus(.down) }
                .keyboardShortcut(.downArrow, modifiers: [.command, .option])
                .disabled(!shown.neighbors.contains(.down))
            Button("Move Divider Left", symbol: Symbol.moveDividerLeft) { moveDivider(.left) }
                .keyboardShortcut(.leftArrow, modifiers: [.command, .control])
                .disabled(!shown.dividers.contains(.left))
            Button("Move Divider Right", symbol: Symbol.moveDividerRight) { moveDivider(.right) }
                .keyboardShortcut(.rightArrow, modifiers: [.command, .control])
                .disabled(!shown.dividers.contains(.right))
            Button("Move Divider Up", symbol: Symbol.moveDividerUp) { moveDivider(.up) }
                .keyboardShortcut(.upArrow, modifiers: [.command, .control])
                .disabled(!shown.dividers.contains(.up))
            Button("Move Divider Down", symbol: Symbol.moveDividerDown) { moveDivider(.down) }
                .keyboardShortcut(.downArrow, modifiers: [.command, .control])
                .disabled(!shown.dividers.contains(.down))
            Button(shown.isMaximized ? "Restore Split" : "Maximize Split",
                   symbol: shown.isMaximized ? Symbol.restore : Symbol.maximize) {
                maximize()
            }
                .keyboardShortcut(.return, modifiers: [.command, .shift])
                .disabled(!shown.canMaximize)
            Divider()
            Button("Quick Terminal", symbol: Symbol.quickTerminal) { QuickTerminal.shared.toggle() }
            Divider()
        }
    }

    /// Finds in the focused page, or in the terminal with the keyboard, whose find bar takes the standard Find menu's
    /// actions through the responder chain.
    private func find(_ action: NSTextFinder.Action) {
        if let page = shown.page { return page.find(action) }
        let item = NSMenuItem()
        item.tag = action.rawValue
        NSApp.sendAction(#selector(NSResponder.performTextFinderAction(_:)), to: nil, from: item)
    }

    /// Zooms the split the keyboard is in, the quick terminal's while its sheet shows or else the focused split, by
    /// `step`: a point for a terminal or one of Safari's levels for a page, or back to its own size without one.
    private func zoom(by step: Double?) {
        guard let split = quickTerminal.isShown ? workspace.quick : window?.selectedTab.focused else { return }
        split.zoom = step.map {
            split.page == nil ? settings.zoom(split.zoom, steppedBy: $0) : Page.zoom(split.zoom, steppedBy: $0)
        } ?? 0
        workspace.save()
    }

    private func canZoom(by step: Double) -> Bool {
        let zoom = shown.zoom
        if shown.page != nil { return Page.zoom(zoom, steppedBy: step) != zoom }
        guard shown.hasTerminal else { return false }
        return settings.size(zoom: settings.zoom(zoom, steppedBy: step)) != settings.size(zoom: zoom)
    }

    private func newWindow() {
        workspace.newWindow(in: window?.selectedTab.focused.folder)
    }

    /// Opens Settings in the window in front with its first row selected, or closes it. With no window open, it opens
    /// one first.
    private func toggleSettings() {
        if workspace.windows.isEmpty { workspace.newWindow() }
        guard let window = workspace.lastUsed, let controller = workspace.controller(of: window) else {
            return
        }
        if window !== self.window { workspace.show(window) }
        controller.toggleSettings(selectingFirst: true)
    }

    private func split(_ axis: SplitTree.Axis, opening kind: Split.Kind? = nil) {
        guard let window else { return }
        workspace.split(window, on: axis, opening: kind)
    }

    /// Fills the tab with its focused split, whose dividers travel to the tab's edges over the others, or brings them
    /// back.
    private func maximize() {
        guard let tab = window?.selectedTab, tab.splits.count > 1 else { return }
        tab.isMaximized.toggle()
    }

    /// ⌘1 through ⌘8 show those tabs, and ⌘9 shows the last, as in Safari.
    private func selectTab(_ number: Int) {
        guard let window else { return }
        let index = number == 9 ? window.tabs.count - 1 : number - 1
        if window.tabs.indices.contains(index) { window.selection = window.tabs[index].id }
    }

    /// The split beside the focused one in a direction, which ⌥⌘ and an arrow focus.
    private func neighbor(_ direction: SplitTree.Direction) -> UUID? {
        guard let tab = window?.selectedTab else { return nil }
        return tab.tree.neighbor(of: tab.focus, toward: direction)
    }

    private func focus(_ direction: SplitTree.Direction) {
        if let tab = window?.selectedTab, let next = neighbor(direction) { tab.focus = next }
    }

    /// The divider of the focused split that ⌃⌘ and an arrow move, which a zoomed split covers.
    private func divider(_ direction: SplitTree.Direction) -> SplitTree.Divider? {
        guard let tab = window?.selectedTab, !tab.isMaximized else { return nil }
        return tab.tree.divider(of: tab.focus, toward: direction)
    }

    /// Moves a divider of the focused split one of its columns or rows toward `direction`.
    private func moveDivider(_ direction: SplitTree.Direction) {
        guard let window, let divider = divider(direction) else { return }
        let tab = window.selectedTab
        workspace.controller(of: window)?.step(divider, of: tab, resizing: tab.focus, toward: direction)
    }
}

private extension Button<MenuLabel> {
    @MainActor init(_ title: String, symbol: String, action: @escaping () -> Void) {
        self.init(action: action) { MenuLabel(title: title, symbol: symbol) }
    }
}

private extension Toggle<MenuLabel> {
    @MainActor init(_ title: String, symbol: String, isOn: Binding<Bool>) {
        self.init(isOn: isOn) { MenuLabel(title: title, symbol: symbol) }
    }
}

/// An item's title, with its symbol once the menus show the window in front. SwiftUI builds a label's item for about
/// 0.4 ms more than a title's, which would hold back the launch's first frame by about 20 ms, so the menu bar the launch
/// builds has titles alone and its first update brings the symbols.
private struct MenuLabel: View {
    let title: String
    let symbol: String

    var body: some View {
        if Menus.shared.state.showsSymbols {
            Label { Text(title) } icon: { menuImage(symbol, title) }
        } else {
            Text(title)
        }
    }
}

/// The menu bar's images, each made once so a rebuilt menu finds it unchanged.
@MainActor private var menuImages: [[String]: Image] = [:]

/// A symbol as a menu item's image, made once. Given a `systemImage`, SwiftUI resolves each item's glyph and its
/// metrics, about a millisecond a symbol at launch, when AppKit's menu needs only the image. The item's title describes
/// it, since with no description SwiftUI looks up the symbol's spoken name.
@MainActor private func menuImage(_ name: String, _ title: String) -> Image {
    if let image = menuImages[[name, title]] { return image }
    let image = Image(nsImage: NSImage(systemSymbolName: name, accessibilityDescription: title) ?? NSImage())
    menuImages[[name, title]] = image
    return image
}

/// Keeps what the menus show up to date from launch. SwiftUI rebuilds the menu bar for each change, which costs a
/// motion's frame several milliseconds, so a change waits until nothing moves, unless a menu opens or a key a menu
/// could take comes first.
@MainActor @Observable final class Menus {
    static let shared = Menus()

    private(set) var state = MenuState()
    /// What changed and waits to show.
    @ObservationIgnored private var next: MenuState?

    func follow(_ workspace: Workspace) {
        Task {
            for await state in Observations({ MenuState(workspace) }) where state != (next ?? self.state) {
                if next == nil { whenStill { _ = Menus.shared.update() } }
                next = state
            }
        }
        NotificationCenter.default.addObserver(forName: NSMenu.didBeginTrackingNotification, object: nil, queue: .main) {
            _ in MainActor.assumeIsolated { _ = Menus.shared.update() }
        }
    }

    /// Shows what changed, if anything has, and returns whether it had.
    func update() -> Bool {
        guard let next else { return false }
        self.next = nil
        if next != state { state = next }
        return true
    }
}

/// What the menus show of the window in front and its tab, so the menu bar rebuilds only when what it shows changes.
struct MenuState: Equatable {
    /// Whether anything closed can come back, and whether there are recents to clear, which hold with no window.
    var canReopen = false
    var hasRecents = false
    var hasWindow = false
    var hasOtherWindows = false
    /// How many tabs the window has, and whether it has another to show or move.
    var tabs = 0
    var hasOtherTabs: Bool { tabs > 1 }
    var canRename = false
    var isMuted = false
    /// The directions from the focused split that have a split to focus, and those with a divider to move, which a
    /// maximized split covers.
    var neighbors: Set<SplitTree.Direction> = []
    var dividers: Set<SplitTree.Direction> = []
    var isMaximized = false
    var canMaximize = false
    /// Whether the keyboard is in a terminal, the quick terminal's or the focused split.
    var hasTerminal = false
    /// The zoom of the split the keyboard is in.
    var zoom = 0.0
    /// The focused split's page, which the page commands act on while no quick terminal covers it.
    var page: Page?
    /// The kind of the window's focused split, which the splits follow even under the quick terminal.
    var kind = Split.Kind.terminal
    /// Whether the items show their symbols, which the menu bar the launch builds leaves out.
    var showsSymbols = false
    /// Whether the keyboard is in a page or a terminal, which both find.
    var canFind: Bool { page != nil || hasTerminal }

    init() {}

    @MainActor init(_ workspace: Workspace) {
        showsSymbols = true
        canReopen = workspace.canReopen
        hasRecents = !workspace.recents.isEmpty
        let isQuickShown = QuickTerminal.shared.isShown
        let tab = workspace.front?.selectedTab
        let focused = tab?.focused
        let split = isQuickShown ? workspace.quick : focused
        zoom = split?.zoom ?? 0
        hasTerminal = split?.client != nil
        guard let window = workspace.front, let tab, let focused else { return }
        hasWindow = true
        hasOtherWindows = workspace.windows.count > 1
        tabs = window.tabs.count
        canRename = !tab.isPinned
        isMuted = tab.isMuted
        let directions: [SplitTree.Direction] = [.left, .right, .up, .down]
        neighbors = Set(directions.filter { tab.tree.neighbor(of: tab.focus, toward: $0) != nil })
        if !tab.isMaximized { dividers = Set(directions.filter { tab.tree.divider(of: tab.focus, toward: $0) != nil }) }
        isMaximized = tab.isMaximized
        canMaximize = tab.splits.count > 1
        kind = focused.kind
        if !isQuickShown { page = focused.page }
    }
}
