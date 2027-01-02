import AppKit
import Observation
import Thrush

/// Every window and the one in front, the quick terminal's split, the tabs and splits closed a moment ago, the favorite
/// and recent pages and folders, and the server the terminals run on.
@MainActor @Observable package final class Workspace {
    package static let shared = Workspace(server: Server.url())

    /// How long a closed terminal keeps running, so ⇧⌘T brings it back live.
    static let closedTerminalLifetime = Duration.seconds(30)

    /// Where the windows, tabs and splits are saved for the next launch.
    static let file = MutationApp.folder.appending(path: "Workspace.json")

    /// Where terminals attach, with the server's secret.
    let server: URL
    /// Where this workspace saves, which is the app's file except in tests.
    private let file: URL
    /// Writes each save, in the order they're made, so a slow disk never holds the main thread.
    @ObservationIgnored private let writer = DispatchQueue(label: "Workspace.json", qos: .utility)
    /// What the last write saved, so a change that leaves it as it was writes nothing.
    @ObservationIgnored private var written: Saved?
    package private(set) var windows: [Window] = []
    /// The pages and folders kept as favorites, in the order they were kept.
    private(set) var favorites: [Location] = []
    /// The last pages and folders opened in any window, the latest first.
    private(set) var recents: [Location] = []
    /// The window in front, which the menus act on.
    package var front: Window? {
        didSet { front?.selectedTab.lastShown = .now }
    }
    /// The window used last: the one in front, or the last one opened while none is.
    package var lastUsed: Window? { front ?? windows.last }
    /// The quick terminal's split, from its first summon until its program ends.
    var quick: Split?
    @ObservationIgnored private var controllers: [UUID: WindowController] = [:]
    private var closed: [Closed] = []
    /// Set as the app quits, when windows close without closing their terminals.
    private(set) var isQuitting = false
    /// Whether quitting closes every terminal too, as Quit and Close All Terminals does.
    var closesTerminals = false

    private struct Closed {
        enum Item {
            /// A tab, or a split in a tab of its own, with where it was in the window with this ID.
            case tab(Tab, Window.Origin, in: UUID)
            case window(Window)
        }
        let id = UUID()
        let item: Item

        @MainActor var splits: [Split] {
            switch item {
            case .tab(let tab, _, _): tab.orderedSplits
            case .window(let window): window.orderedSplits
            }
        }
    }

    init(server: URL, file: URL = Workspace.file) {
        self.server = server
        self.file = file
        restore()
    }

    // MARK: Splits

    /// A new terminal, started in `folder` when there is one, that types `command` at its shell's first prompt. Its
    /// shell is the one Settings names as it's made, which the server starts only for a shell it doesn't already run.
    func makeTerminal(id: UUID = UUID(), in folder: URL? = nil, command: String? = nil) -> Split {
        var url = server
        if let folder {
            url.append(queryItems: [URLQueryItem(name: "directory", value: folder.path(percentEncoded: false))])
        }
        if let shell = TerminalSettings.namedShell { url.append(queryItems: [URLQueryItem(name: "shell", value: shell)]) }
        let client = TerminalClient(url: url, id: id.uuidString, command: command)
        let split = Split(id: id, content: .terminal(client), in: folder)
        Notifications.shared.listen(to: split)
        return split
    }

    /// Every split, window by window and then the quick terminal's.
    var orderedSplits: [Split] { windows.flatMap(\.orderedSplits) + [quick].compactMap(\.self) }

    /// The split with an ID, in any window or the quick terminal.
    func split(_ id: UUID) -> Split? { orderedSplits.first { $0.id == id } }

    /// The tab a split is in, in any window.
    func tab(of split: Split) -> Tab? { find { $0 === split }?.tab }

    /// The split that fits, with its tab and window. A float's tab is its own, and the quick terminal's split is in no
    /// tab or window.
    private func find(_ fits: (Split) -> Bool) -> (window: Window, tab: Tab, split: Split)? {
        for window in windows {
            for tab in window.allTabs {
                if let split = tab.splits.values.first(where: fits) { return (window, tab, split) }
            }
        }
        return nil
    }

    /// Whether a page floats or is in the tab its window shows, and no maximized split covers it.
    func shows(_ page: Page) -> Bool { windows.contains { $0.shownTabs.contains { $0.shows(page) } } }

    /// Brings a split in front of a person, as a click on its notification does: its window comes forward with Mutation
    /// active, its tab is selected, a maximized split over it is restored and it takes the keyboard. A float comes out
    /// of hiding and takes the keyboard over whichever tab shows. The quick terminal's sheet comes down instead.
    func show(_ split: Split) {
        if split === quick { return QuickTerminal.shared.summon() }
        guard let (window, tab, _) = find({ $0 === split }) else { return }
        if window.float?.tab === tab { window.float?.isTucked = false } else { window.selection = tab.id }
        if tab.focus != split.id { tab.isMaximized = false }
        window.focus(split.id)
        show(window)
        NSApp.activate()
        controller(of: window)?.keyboard.focus(split.id)
    }

    /// A split at a location: a terminal in a folder, or a page at any other address. With no location it's a
    /// terminal in the home folder.
    func makeSplit(id: UUID = UUID(), at location: Location?) -> Split {
        guard let location, !location.isFolder else { return makeTerminal(id: id, in: location?.url) }
        return Split(id: id, content: .page(Page(location.url)))
    }

    /// Zooms a split by `step`, a point for a terminal or one of Safari's levels for a page, or back to its own size
    /// without one.
    func zoom(_ split: Split, by step: Double?) {
        split.zoom = step.map {
            split.page == nil ? TerminalSettings().zoom(split.zoom, steppedBy: $0) : Page.zoom(split.zoom, steppedBy: $0)
        } ?? 0
    }

    // MARK: Windows and tabs

    /// Opens the windows saved at the last quit, with the one that was in front in front again, or a new window.
    func launch() {
        Menus.shared.follow(self)
        autosave()
        guard let front = lastUsed else { return newWindow() }
        for window in windows where window !== front { show(window) }
        show(front)
    }

    /// Opens a window, or brings it to the front. A new window fills `frame` on the screen when there is one.
    func show(_ window: Window, frame: CGRect? = nil) {
        let controller = controllers[window.id] ?? WindowController(window: window, frame: frame)
        controllers[window.id] = controller
        controller.showWindow(nil)
    }

    /// Opens Settings in the window in front with its first row selected, or closes it. With no window open, it opens
    /// one first.
    func toggleSettings() {
        if windows.isEmpty { newWindow() }
        guard let window = lastUsed, let controller = controller(of: window) else { return }
        if window !== front { show(window) }
        controller.toggleSettings(selectingFirst: true)
    }

    /// Opens a window with one terminal, in `folder` when there is one.
    func newWindow(in folder: URL? = nil) {
        newWindow(with: Tab(makeTerminal(in: folder)))
    }

    /// Opens a window holding `tab`, which fills `frame` on the screen when there is one.
    private func newWindow(with tab: Tab, frame: CGRect? = nil) {
        let window = Window(tabs: [tab])
        windows.append(window)
        show(window, frame: frame)
    }

    /// Opens a terminal at the end of the strip in the selected tab's folder, or right after `tab` in its folder, as
    /// its menu's New Tab After does.
    package func newTab(in window: Window, after tab: Tab? = nil) {
        let index = tab.flatMap { tab in window.tabs.firstIndex { $0.id == tab.id } }
        window.insert(Tab(makeTerminal(in: (tab ?? window.selectedTab).focused.folder)),
                      at: index.map { $0 + 1 } ?? window.tabs.count)
    }

    /// Opens a blank page at the end of the strip, or beside the focused split on `axis`, with the field open on it, as
    /// Safari's New Tab does, so what's typed loads in its place.
    package func newPage(in window: Window, splitting axis: SplitTree.Axis? = nil) {
        let split = makeSplit(at: Location(Page.blank))
        if let axis {
            open(split, in: window, inSplit: true, on: axis)
        } else {
            window.insert(Tab(split), at: window.tabs.count)
        }
        (window.isLocating, window.isEditingAddress) = (true, true)
    }

    /// Opens a terminal in each folder at the end of the window used last, as Finder's New Mutation Tab Here and
    /// folders dropped on the Dock icon do, and brings the window forward with the last one selected and Mutation
    /// active. With no window, one opens. Each folder becomes the latest recent.
    func openTabs(in folders: [URL]) {
        guard !folders.isEmpty else { return }
        var opened: Set<String> = []
        // Several files from one folder open it once.
        for folder in folders where opened.insert(Location(folder).url.path(percentEncoded: false)).inserted {
            recents = Location.remembering(Location(folder), in: recents)
            let tab = Tab(makeTerminal(in: folder))
            if let window = lastUsed {
                window.insert(tab, at: window.tabs.count)
            } else {
                windows.append(Window(tabs: [tab]))
            }
        }
        if let window = lastUsed { show(window) }
        NSApp.activate()
    }

    /// Pins a tab after the pinned ones, or unpins it to the start of the rest.
    package func pin(_ tab: Tab, in window: Window) {
        let pinned = window.pinnedCount
        tab.isPinned.toggle()
        window.move(tab, to: tab.isPinned ? pinned : pinned - 1)
    }

    /// Mutes every split in a tab, or unmutes them once they all are, as its sound button does.
    func toggleMute(_ tab: Tab) {
        tab.mute(!tab.isMuted)
    }

    /// Gives a tab a title, or with nothing but spaces gives it back its focused split's.
    func rename(_ tab: Tab, _ title: String) {
        let title = title.trimmingCharacters(in: .whitespacesAndNewlines)
        tab.title = title.isEmpty ? nil : title
    }

    /// Moves a tab, or one of its splits, into a window's strip at `index` and selects it there, as dropping it in the
    /// strip does.
    func move(_ split: Split? = nil, of tab: Tab, from source: Window, to target: Window, at index: Int) {
        if let moved = takeOut(split, of: tab, from: source) { target.insert(moved, at: index) }
    }

    /// Moves a tab's splits, or one of them, onto the edge of a group of splits in a tab, where they take half its
    /// space arranged as they were, as dropping them there does.
    func move(_ split: Split? = nil, of tab: Tab, from source: Window, beside group: Set<UUID>,
              at edge: SplitTree.Direction, in target: Tab) {
        guard !group.isEmpty, group.allSatisfy(target.tree.contains) else { return }
        if tab !== target {
            if let moved = takeOut(split, of: tab, from: source) { target.take(moved, beside: group, at: edge) }
        } else if let split {
            tab.move(split.id, beside: group, at: edge)
        }
    }

    /// Moves a tab, or one of its splits, to a window of its own, which fills `frame` on the screen or opens a step
    /// down and across from the one in front, and returns that window.
    @discardableResult func moveToNewWindow(_ split: Split? = nil, of tab: Tab, from source: Window,
                                            frame: CGRect? = nil) -> Window? {
        guard let moved = takeOut(split, of: tab, from: source) else { return nil }
        newWindow(with: moved, frame: frame)
        return windows.last
    }

    /// Moves every other window's tabs, its float's last, to the end of this one and closes those windows, as Merge All
    /// Windows does. The window keeps showing the tab it showed.
    func mergeAllWindows(into window: Window) {
        let selection = window.selection
        for other in windows where other !== window {
            for tab in other.allTabs { move(of: tab, from: other, to: window, at: window.tabs.count) }
        }
        window.selection = selection
    }

    /// Takes a tab out of its window, or one of its splits in a tab of its own, to go somewhere else, with nothing for
    /// ⇧⌘T to bring back. A window whose only tab leaves closes.
    private func takeOut(_ split: Split?, of tab: Tab, from window: Window) -> Tab? {
        if let lifted = lift(split, of: tab, from: window) { return lifted.tab }
        guard split == nil, window.selectedTab === tab else { return nil }
        closeWindow(window, isEmpty: true)
        return tab
    }

    /// Takes a tab out of its window, or one of its splits, as ``Window/lift(_:from:)`` does. A float that becomes the
    /// window's tab in its place flies into it.
    private func lift(_ split: Split? = nil, of tab: Tab, from window: Window) -> (tab: Tab, origin: Window.Origin)? {
        let float = window.float
        let lifted = window.lift(split, from: tab)
        if let float, float.tab === window.selectedTab { controllers[window.id]?.land(float) }
        return lifted
    }

    // MARK: Floating

    /// Floats a split over its window's tabs, putting back the one floating there first. A tab's only split takes its
    /// tab along, and the tab beside it is selected. A split that had the keyboard gives it to the neighbor that takes
    /// its room, so a float starts out being watched.
    func float(_ split: Split) {
        guard let (window, tab, _) = find({ $0 === split }), window.float?.tab !== tab, window.canFloat(from: tab)
        else { return }
        putBack(in: window)
        window.float = window.lift(split, from: tab).map(Window.Float.init)
    }

    /// Puts a window's float back where it came from without changing tabs, or once its tab has closed, in a tab of its
    /// own after the selected one. It keeps the keyboard if it had it and its tab shows.
    func putBack(in window: Window) {
        guard let float = window.float else { return }
        window.float = nil
        guard let home = window.putBack(float.tab, to: float.origin) else {
            return window.insert(float.tab, selecting: false)
        }
        if float.hasKeyboard, home.isSelected { home.focus = float.split.id }
    }

    // MARK: Closing

    /// Closes a split, with its tab when it's the tab's only one, and its window when it has the window to itself. ⇧⌘T
    /// brings it back.
    package func close(_ split: Split) {
        guard let (window, tab, _) = find({ $0 === split }) else { return }
        guard let (lifted, origin) = lift(split, of: tab, from: window) else { return closeWindow(window) }
        bury(.tab(lifted, origin, in: window.id))
    }

    /// Closes a tab, unless it has its window to itself.
    func close(_ tab: Tab, in window: Window) {
        if let (_, origin) = lift(of: tab, from: window) { bury(.tab(tab, origin, in: window.id)) }
    }

    /// Closes every tab but this one and the pinned ones.
    func closeOthers(_ tab: Tab, in window: Window) {
        window.selection = tab.id
        for other in window.tabs.reversed() where other !== tab && !other.isPinned { close(other, in: window) }
    }

    /// Closes a split on its own, as when its program ends, with its tab and its window as ``close(_:)`` does. Nothing
    /// is left for ⇧⌘T to bring back. Terminals that end as the app quits stay saved.
    func close(ended split: Split) {
        guard !isQuitting, let (window, tab, _) = find({ $0 === split }) else { return }
        split.isClosed = true
        if lift(split, of: tab, from: window) == nil { closeWindow(window, isEmpty: true) }
    }

    /// Closes the split a page is in, as its own script closing its window does.
    func close(_ page: Page) {
        if let split = find({ $0.page === page })?.split { close(ended: split) }
    }

    /// Forgets a window a person closed, keeping its terminals for a moment so ⇧⌘T can bring it back. Quitting closes
    /// windows too, and leaves them as they are for the next launch. One that `isEmpty`, since its last tab went
    /// somewhere else or ended, has nothing to bring back. Closing a window waits on the window server, sometimes for
    /// a whole frame or more, so an empty one goes on the next turn, once what took its tab has drawn it.
    private func closeWindow(_ window: Window, isEmpty: Bool = false) {
        guard !isQuitting, let index = windows.firstIndex(where: { $0.id == window.id }) else { return }
        windows.remove(at: index)
        if front === window { front = nil }
        if !isEmpty { bury(.window(window)) }
        guard let controller = controllers.removeValue(forKey: window.id) else { return }
        if isEmpty {
            RunLoop.main.perform(inModes: [.common]) { MainActor.assumeIsolated { controller.close() } }
        } else {
            controller.close()
        }
    }

    package func controller(of window: Window) -> WindowController? { controllers[window.id] }

    /// Forgets a window a person closed with its close button, which AppKit is closing already.
    func windowWillClose(_ window: Window) {
        controllers[window.id] = nil
        closeWindow(window)
    }

    /// Brings back the last split, tab or window closed.
    package func reopen(in current: Window?) {
        guard let last = closed.popLast() else { return }
        for split in last.splits { split.isClosed = false }
        switch last.item {
        case .tab(let tab, let origin, in: let id):
            // A split goes back to its tab in whichever window has that now.
            let window = switch origin {
            case .split(let home, _): windows.first { $0.tabs.contains { $0.id == home } }
            case .tab: windows.first { $0.id == id }
            }
            if let window, let home = window.putBack(tab, to: origin) {
                home.focus = tab.focus
                window.selection = home.id
            } else if let current {
                current.insert(tab)
            } else {
                newWindow(with: tab)
            }
        case .window(let window):
            windows.append(window)
            show(window)
        }
    }

    var canReopen: Bool { !closed.isEmpty }

    private func bury(_ item: Closed.Item) {
        let entry = Closed(item: item)
        for split in entry.splits { split.isClosed = true }
        closed.append(entry)
        Task { [weak self] in
            try? await Task.sleep(for: Self.closedTerminalLifetime)
            await self?.expire(entry.id)
        }
    }

    private func expire(_ id: UUID) async {
        guard let index = closed.firstIndex(where: { $0.id == id }) else { return }
        let entry = closed.remove(at: index)
        if case .window(let window) = entry.item { NSWindow.removeFrame(usingName: WindowController.frameName(window.id)) }
        await Self.closeTerminals(of: entry)
    }

    private static func closeTerminals(of entry: Closed) async {
        for split in entry.splits { await split.client?.close() }
    }

    /// Saves where everything is and closes the terminals closed a moment ago, since nothing can bring them back, or
    /// every terminal when the person asked.
    func quit() async {
        isQuitting = true
        if closesTerminals {
            Server.end()
        } else {
            let entries = closed
            closed = []
            await withTaskGroup { group in
                for entry in entries { group.addTask { await Self.closeTerminals(of: entry) } }
            }
        }
        await saved()
    }

    // MARK: Favorites and recents

    /// The five pages and folders opened last that aren't favorites, which New Tab's list and the Dock's menu list.
    var lastOpened: [Location] { Array(Location.list(for: "", favorites: favorites, recents: recents).dropFirst(favorites.count)) }

    func isFavorite(_ url: URL) -> Bool { favorites.contains { $0.url == Location(url).url } }

    /// Keeps a page or folder as a favorite, or lets it go.
    func toggleFavorite(_ location: Location) {
        if isFavorite(location.url) {
            favorites.removeAll { $0.url == location.url }
        } else {
            var location = location
            location.title = location.title ?? recents.first { $0.url == location.url }?.title
            favorites.append(location)
        }
    }

    /// Names a page's row after the title it shows at that address.
    func retitle(_ url: URL, _ title: String) {
        let url = Location(url).url
        let stale = { (location: Location) in location.url == url && location.title != title && !title.isEmpty }
        for index in favorites.indices where stale(favorites[index]) { favorites[index].title = title }
        for index in recents.indices where stale(recents[index]) { recents[index].title = title }
    }

    func clearRecents() {
        recents = []
    }

    /// Forgets a recent page or folder, so the next one takes its place in the lists.
    func forget(_ location: Location) {
        recents.removeAll { $0.url == location.url }
    }

    // MARK: Opening

    /// Opens a location, wherever it comes from: a terminal for a folder and a page for anything else, in a tab beside
    /// the selected one or a split beside the focused one, or a page in the focused page's place. With no window it
    /// opens in a window of its own. It becomes the latest recent.
    func open(_ location: Location, in window: Window?, inSplit: Bool = false, inPlace: Bool = false) {
        recents = Location.remembering(location, in: recents)
        guard let window else { return newWindow(with: Tab(makeSplit(at: location))) }
        if !inSplit, inPlace, !location.isFolder, let page = window.focused.page {
            page.load(location.url)
        } else {
            open(makeSplit(at: location), in: window, inSplit: inSplit)
        }
    }

    /// Opens a new split in a tab beside the selected one, or beside the focused split on `axis`. Either takes the
    /// keyboard, from the float too.
    func open(_ split: Split, in window: Window, inSplit: Bool, on axis: SplitTree.Axis = .horizontal) {
        let tab = window.selectedTab
        if inSplit {
            tab.insert(split, beside: tab.focus, on: axis)
            window.float?.hasKeyboard = false
        } else {
            window.insert(Tab(split, from: tab))
        }
    }

    /// Splits the focused split with more of its kind, or with a given one: a terminal in its folder, at its font size
    /// when it's a terminal, or a blank page with the field open on it.
    package func split(_ window: Window, on axis: SplitTree.Axis, opening kind: Split.Kind? = nil) {
        let focused = window.selectedTab.focused
        if kind ?? focused.kind == .web { return newPage(in: window, splitting: axis) }
        open(makeTerminal(like: focused), in: window, inSplit: true, on: axis)
    }

    /// Opens a terminal beside a split, as ⌘D does from it and `mutation split` from its terminal, and returns it.
    /// Without a split in a tab, as from the quick terminal, it splits the focused split of the window used last, or
    /// opens in a window of its own, in the caller's folder either way.
    func openTerminal(beside split: Split?) -> Split {
        let new = makeTerminal(like: split ?? lastUsed?.selectedTab.focused)
        if let split, tab(of: split) != nil {
            open(new, beside: split)
        } else if let window = lastUsed {
            open(new, in: window, inSplit: true)
        } else {
            newWindow(with: Tab(new))
        }
        return new
    }

    /// A terminal in a split's folder, at its font size when it's a terminal.
    private func makeTerminal(like split: Split?) -> Split {
        let new = makeTerminal(in: split?.folder)
        if let split, split.kind == .terminal { new.zoom = split.zoom }
        return new
    }

    /// Opens a new split beside another, which is in a tab. A float holds one split, so beside it means beside the
    /// selected tab's focused split.
    private func open(_ new: Split, beside split: Split) {
        guard let (window, tab, _) = find({ $0 === split }) else { return }
        if window.float?.tab === tab {
            open(new, in: window, inSplit: true)
        } else {
            tab.insert(new, beside: split.id, on: .horizontal)
        }
    }

    /// Opens a page another page opened as a window, in a tab right after the opener's, as Safari does. A floated
    /// opener's tab is the selected one.
    func open(_ page: Page, besideTabOf opener: Page) {
        guard let (window, opening, _) = find({ $0.page === opener }) else { return }
        let beside = window.float?.tab === opening ? window.selectedTab : opening
        guard let index = window.tabs.firstIndex(where: { $0 === beside }) else { return }
        window.insert(Tab(Split(id: UUID(), content: .page(page)), from: beside), at: index + 1)
    }

    /// Opens a web link a terminal printed in a web tab beside the current one. Thrush opens a link on a ⌘-click, and
    /// ⇧⌘-click sends it to the default browser. Returns false for the system to open it, as it does every other kind of
    /// link.
    func open(_ url: URL, from window: Window?) -> Bool {
        let inBrowser = NSApp.currentEvent?.modifierFlags.contains(.shift) == true
        guard !inBrowser, ["http", "https"].contains(url.scheme?.lowercased()) else { return false }
        open(Location(url), in: window)
        return true
    }

    /// Opens a page in a web split beside a split, as `mutation open` does from the split's terminal. Without a split in
    /// a tab, it opens as a link does.
    func open(_ url: URL, beside split: Split?) {
        guard let split, tab(of: split) != nil else { return open(Location(url), in: lastUsed) }
        recents = Location.remembering(Location(url), in: recents)
        open(makeSplit(at: Location(url)), beside: split)
    }

    /// Opens a local address in a split beside the terminal that printed it, in the window's selected tab, maximized in
    /// the same change, so the page fills the tab with its server running underneath. It takes the keyboard, from the
    /// float too, and becomes the latest recent.
    func open(_ address: URL, over server: Split, in window: Window) {
        recents = Location.remembering(Location(address), in: recents)
        let tab = window.selectedTab
        tab.insert(makeSplit(at: Location(address)), beside: tab.splits[server.id] == nil ? tab.focus : server.id,
                   on: .horizontal)
        tab.isMaximized = true
        window.float?.hasKeyboard = false
    }

    // MARK: Saving

    struct Saved: Codable, Equatable {
        struct Window: Codable, Equatable {
            var id: UUID
            var tabs: [Tab]
            var selection: UUID
            var float: Float?
            var floatCorner: Mutation.Window.Float.Corner?
            var floatSize: CGSize?
        }
        /// A window's float in its tab of one split, with where it came from: the tab it left and that tab's tree
        /// then, or the place in the strip of the tab it took along.
        struct Float: Codable, Equatable {
            var tab: Tab
            var origin: UUID?
            var tree: SplitTree?
            var index: Int?
            var tucked: Bool?
        }
        struct Tab: Codable, Equatable {
            var id: UUID
            var title: String?
            var color: Tint?
            var pinned: Bool?
            var maximized: Bool?
            var focus: UUID
            var tree: SplitTree
            var splits: [Split]
        }
        /// Where a split is, a terminal's folder or a page's address, its zoom if it has one, and whether it's
        /// muted. A terminal's folder only matters when its shell is gone, as after the Mac restarts.
        struct Split: Codable, Equatable {
            var id: UUID
            var location: URL?
            var zoom: Double?
            var muted: Bool?
        }
        var windows: [Window]
        /// The window that was in front.
        var front: UUID?
        var favorites: [Location] = []
        var recents: [Location] = []
        var quick: Split?
    }

    /// Saves the workspace for the next launch now and whenever what it saves changes. A burst of changes makes one
    /// write, once the app has been quiet a second, so it lands on no one's typing, drag or motion. A change waits 5
    /// seconds at most, so one made while a person types is never long unsaved.
    private func autosave() {
        let saved = withObservationTracking { snapshot } onChange: {
            Task { @MainActor in
                let changed = ProcessInfo.processInfo.systemUptime
                whenQuiet(since: changed, by: changed + 5) { self.autosave() }
            }
        }
        write(saved)
    }

    /// What the workspace saves as it is now.
    private var snapshot: Saved {
        func saved(_ split: Split) -> Saved.Split {
            Saved.Split(id: split.id, location: split.location?.url,
                        zoom: split.zoom == 0 ? nil : split.zoom, muted: split.isMuted ? true : nil)
        }
        func saved(_ tab: Tab) -> Saved.Tab {
            Saved.Tab(id: tab.id, title: tab.title, color: tab.tint, pinned: tab.isPinned ? true : nil,
                      maximized: tab.isMaximized ? true : nil, focus: tab.focus, tree: tab.tree,
                      splits: tab.orderedSplits.map(saved))
        }
        func saved(_ float: Window.Float) -> Saved.Float {
            var saved = Saved.Float(tab: saved(float.tab), tucked: float.isTucked ? true : nil)
            switch float.origin {
            case .split(let tab, let tree): (saved.origin, saved.tree) = (tab, tree)
            case .tab(let index): saved.index = index
            }
            return saved
        }
        return Saved(windows: windows.map { window in
            Saved.Window(id: window.id, tabs: window.tabs.map(saved), selection: window.selection,
                         float: window.float.map(saved),
                         floatCorner: window.floatCorner == .bottomTrailing ? nil : window.floatCorner,
                         floatSize: window.floatSize)
        }, front: front?.id, favorites: favorites, recents: recents, quick: quick.map(saved))
    }

    /// Encodes and writes what's saved on the writer's queue, unless the last write saved the same.
    private func write(_ saved: Saved) {
        guard saved != written else { return }
        written = saved
        let file = file
        writer.async {
            // The file reads as it's laid out and in the same order every time, for a person who opens it.
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
            do {
                try encoder.encode(saved).write(to: file, options: .atomic)
            } catch {
                print("Mutation couldn't save its windows: \(error)")
            }
        }
    }

    /// Writes what's saved now, and waits until it and every write before it are written.
    func saved() async {
        write(snapshot)
        await withCheckedContinuation { continuation in writer.async { continuation.resume() } }
    }

    private func restore() {
        guard let data = try? Data(contentsOf: file),
              let saved = try? JSONDecoder().decode(Saved.self, from: data) else { return }
        func restored(_ saved: Saved.Tab) -> Tab {
            let tab = Tab(id: saved.id, tree: saved.tree, splits: saved.tree.splits.map { id in
                let savedSplit = saved.splits.first { $0.id == id }
                let split = makeSplit(id: id, at: savedSplit?.location.map { Location($0) })
                split.zoom = savedSplit?.zoom ?? 0
                if savedSplit?.muted == true { split.isMuted = true }
                return split
            }, focus: saved.focus)
            tab.isPinned = saved.pinned ?? false
            tab.isMaximized = saved.maximized == true && tab.splits.count > 1
            tab.title = saved.title
            tab.tint = saved.color
            return tab
        }
        windows = saved.windows.compactMap { saved in
            guard !saved.tabs.isEmpty else { return nil }
            let window = Window(id: saved.id, tabs: saved.tabs.map(restored), selection: saved.selection)
            window.float = saved.float.map { saved in
                let origin = saved.origin.flatMap { tab in saved.tree.map { Window.Origin.split(tab: tab, tree: $0) } }
                let float = Window.Float(tab: restored(saved.tab), origin: origin ?? .tab(index: saved.index ?? 0))
                float.isTucked = saved.tucked ?? false
                return float
            }
            window.floatCorner = saved.floatCorner ?? .bottomTrailing
            window.floatSize = saved.floatSize
            return window
        }
        front = windows.first { $0.id == saved.front }
        favorites = saved.favorites
        recents = saved.recents
        quick = saved.quick.map { saved in
            let split = makeTerminal(id: saved.id, in: saved.location)
            split.zoom = saved.zoom ?? 0
            return split
        }
    }
}
