import Foundation
import Observation

/// A window's tab: one split, or several arranged by a tree.
@MainActor @Observable package final class Tab: Identifiable {
    package let id: UUID
    package private(set) var tree: SplitTree
    package private(set) var splits: [UUID: Split]
    /// The split that takes keys.
    var focus: UUID
    /// The title a person gave the tab, or nil for the focused split's.
    var title: String?
    /// The tint a person chose from the tab's menu, or nil for its project's.
    var tint: Tint?
    /// Whether the tab sits with the pinned tabs at the start of the strip, as an icon.
    package var isPinned = false
    /// Whether the focused split fills the tab, covering the others.
    package var isMaximized = false
    /// Whether a person is dragging the tab's dividers, which the splits follow at once rather than settling.
    @ObservationIgnored package var isResizing = false
    /// When the tab last came in front, which orders the palette's tabs.
    @ObservationIgnored var lastShown = Date.distantPast
    /// Whether the tab is its window's selection, which the window keeps in step, so a view of one tab can follow
    /// its own selection without rerunning for every other tab's.
    fileprivate(set) var isSelected = false

    init(id: UUID = UUID(), tree: SplitTree, splits: [Split], focus: UUID) {
        self.id = id
        self.tree = tree
        self.splits = Dictionary(uniqueKeysWithValues: splits.map { ($0.id, $0) })
        self.focus = tree.contains(focus) ? focus : tree.splits[0]
    }

    /// A tab of one split. A page has no project of its own, so one that comes from another tab takes that tab's tint.
    convenience init(_ split: Split, from tab: Tab? = nil) {
        self.init(id: UUID(), tree: SplitTree(split.id), splits: [split], focus: split.id)
        if split.page != nil { tint = tab?.shownTint }
    }

    package var focused: Split { splits[focus]! }
    /// What the strip, the window and the palette call the tab: the title a person gave it, which no program's title
    /// overrides, or else its focused split's.
    var shownTitle: String { title ?? focused.title }

    /// The tint the strip draws: the tab's own, or its project's.
    var shownTint: Tint? {
        if let tint { return tint }
        for split in [focused] + orderedSplits {
            if let tint = Tint.project(of: split.folder) { return tint }
        }
        return nil
    }

    /// Every split in reading order.
    var orderedSplits: [Split] { tree.splits.compactMap { splits[$0] } }

    /// Whether a page is in the tab and no maximized split covers it.
    func shows(_ page: Page) -> Bool {
        isMaximized ? focused.page === page : splits.values.contains { $0.page === page }
    }

    /// What happened in the tab while nobody was looking: the mark of its split that says the most.
    var mark: Split.Mark? { splits.values.compactMap(\.mark).max() }

    /// Whether a page in the tab plays sound a person hears.
    var isPlayingSound: Bool { splits.values.contains { !$0.isMuted && $0.page?.isPlayingSound == true } }
    /// Whether every split in the tab is muted, so it offers Unmute Tab rather than Mute Tab.
    var isMuted: Bool { splits.values.allSatisfy(\.isMuted) }

    /// Mutes or unmutes every split in the tab.
    func mute(_ muted: Bool) {
        for split in splits.values { split.isMuted = muted }
    }

    /// Whether a program in the tab wrote while nobody could see it, in a split that isn't muted.
    var hasUnseenOutput: Bool { splits.values.contains { !$0.isMuted && $0.client?.hasUnseenOutput == true } }

    /// Opens a split beside another and focuses it. A split opened in a muted tab starts muted.
    func insert(_ split: Split, beside target: UUID, on axis: SplitTree.Axis, after: Bool = true) {
        if isMuted { split.isMuted = true }
        splits[split.id] = split
        tree.insert(split.id, beside: target, on: axis, after: after)
        focus = split.id
        isMaximized = false
    }

    /// Takes a split out of the tab and focuses the one that takes its space. The last split stays.
    func remove(_ id: UUID) -> Split? {
        guard let neighbor = tree.neighbor(takingSpaceOf: id), let split = splits[id] else { return nil }
        tree.remove(id)
        splits[id] = nil
        if focus == id { focus = neighbor.split }
        isMaximized = false
        return split
    }

    /// Brings back a split that left from `tree`, without focusing it. When nothing in the tab has changed since,
    /// `tree` comes back whole, and otherwise the split opens beside the one that took its space. Returns false when
    /// that one is gone too.
    func reopen(_ split: Split, from tree: SplitTree) -> Bool {
        var left = tree
        left.remove(split.id)
        if left == self.tree {
            self.tree = tree
        } else if let neighbor = tree.neighbor(takingSpaceOf: split.id), self.tree.contains(neighbor.split) {
            self.tree.insert(split.id, beside: neighbor.split, on: neighbor.axis, after: neighbor.after)
        } else {
            return false
        }
        splits[split.id] = split
        isMaximized = false
        return true
    }

    /// Moves a split onto the edge of a group of splits, a split or a stack, where it takes half the group's space, and
    /// focuses it.
    package func move(_ id: UUID, beside group: Set<UUID>, at edge: SplitTree.Direction) {
        tree.move(id, beside: group, at: edge)
        focus = id
        isMaximized = false
    }

    /// Takes another tab's splits onto the edge of a group of splits, where they take half its space arranged as they
    /// were there, and focuses the one that was focused there.
    func take(_ other: Tab, beside group: Set<UUID>, at edge: SplitTree.Direction) {
        var tree = tree
        tree.move(other.tree, beside: group, at: edge)
        guard tree != self.tree else { return }
        splits.merge(other.splits) { $1 }
        self.tree = tree
        focus = other.focus
        isMaximized = false
    }

    /// Moves dividers from where a drag found them, each by the drag along its own axis and no further than leaves each
    /// split its least size below the strip.
    package func resize(_ dividers: [SplitTree.Divider], from start: SplitTree, by translation: CGSize,
                        in bounds: CGRect, snap: CGFloat = 0) {
        var tree = start
        tree.move(dividers, by: translation, in: bounds, spacing: SplitsView.spacing, minimum: SplitsView.minimum,
                  covered: StripMotion.height, snap: snap)
        if tree != self.tree { self.tree = tree }
    }

    package func even(_ divider: SplitTree.Divider) {
        tree.even(divider)
    }
}

/// A window of tabs.
@MainActor @Observable package final class Window: Identifiable {
    package let id: UUID
    package var tabs: [Tab]
    package var selection: UUID {
        didSet {
            selectedTab.lastShown = .now
            if selection != oldValue {
                isLocating = false
                // Another tab takes the keyboard back from the float.
                if float?.hasKeyboard == true { float?.hasKeyboard = false }
            }
            markSelection()
        }
    }
    /// The split floating over the window's tabs.
    package var float: Float?
    /// The corner the float rests in, which the next float takes too.
    package var floatCorner = Float.Corner.bottomTrailing
    /// The float's size once it's been resized, which the next float takes too.
    package var floatSize: CGSize?
    /// Whether the location field is open at the strip's trailing end. It belongs to the selected tab, so choosing
    /// another closes it.
    var isLocating = false {
        didSet { if !isLocating { isEditingAddress = false } }
    }
    /// Whether the open field edits the selected page's address, as a click on the address opens it, rather than
    /// opening a new tab as Open Location does.
    var isEditingAddress = false
    /// The tab whose title is a field in the strip while a person renames it.
    var renaming: UUID?
    /// The close the window asks about while its sheet shows, since a terminal in it runs a program.
    var closing: Closing?

    init(id: UUID = UUID(), tabs: [Tab], selection: UUID? = nil) {
        self.id = id
        self.tabs = tabs
        self.selection = selection.flatMap { id in tabs.first { $0.id == id }?.id } ?? tabs[0].id
        markSelection()
    }

    package var selectedTab: Tab { tabs.first { $0.id == selection } ?? tabs[0] }

    /// Every tab: the strip's in order, then the float's.
    var allTabs: [Tab] { tabs + [float?.tab].compactMap(\.self) }
    /// The tabs in sight: the selected one and the float's.
    var shownTabs: [Tab] { [selectedTab] + [float?.tab].compactMap(\.self) }
    /// Every split in reading order, tab by tab, then the float's.
    var orderedSplits: [Split] { allTabs.flatMap(\.orderedSplits) }

    /// The split that takes keys: the float's while it has the keyboard, or else the selected tab's focused split.
    package var focused: Split {
        if let float, float.hasKeyboard { return float.split }
        return selectedTab.focused
    }

    /// Gives the keys to a split of the selected tab, or to the float. Any other split changes nothing.
    func focus(_ split: UUID) {
        let isFloat = float?.split.id == split
        guard isFloat || selectedTab.splits[split] != nil else { return }
        if let float, float.hasKeyboard != isFloat { float.hasKeyboard = isFloat }
        if !isFloat, selectedTab.focus != split { selectedTab.focus = split }
    }

    /// The split ⌥⌘ and an arrow toward `direction` gives the keys: the focused split's neighbor there, or past the
    /// layout's edges the float, which lies on its corner's two sides unless it's tucked. From the float every arrow
    /// goes back to the split that had them.
    func neighbor(toward direction: SplitTree.Direction) -> UUID? {
        let tab = selectedTab
        if float?.hasKeyboard == true { return tab.focus }
        return tab.tree.neighbor(of: tab.focus, toward: direction)
            ?? float.flatMap { !$0.isTucked && floatCorner.lies(toward: direction) ? $0.split.id : nil }
    }

    /// Whether a split of `tab` has something to float over: the tab's other splits, the window's other tabs, or a
    /// float that would go back first.
    func canFloat(from tab: Tab) -> Bool { tab.splits.count > 1 || allTabs.count > 1 }

    /// Marks the selected tab and unmarks the rest, writing only the tabs that change.
    private func markSelection() {
        for tab in tabs where tab.isSelected != (tab.id == selection) { tab.isSelected = tab.id == selection }
    }

    /// How many tabs are pinned, which always come first.
    var pinnedCount: Int { tabs.prefix { $0.isPinned }.count }

    /// Whether a page is open in any tab or split, which keeps room for a page's capsule at the strip's trailing end.
    var holdsPage: Bool { allTabs.contains { $0.splits.values.contains { $0.page != nil } } }

    /// Puts a tab after the selected one, or at `index`, and selects it unless it's only `selecting` false. A pinned
    /// tab stays among the pinned ones, and any other after them.
    func insert(_ tab: Tab, at index: Int? = nil, selecting: Bool = true) {
        let index = index ?? (tabs.firstIndex { $0.id == selection }.map { $0 + 1 } ?? tabs.count)
        let pinned = pinnedCount
        tabs.insert(tab, at: tab.isPinned ? min(index, pinned) : min(max(index, pinned), tabs.count))
        if selecting { selection = tab.id }
    }

    /// Moves a tab to `index`, keeping the pinned tabs first.
    func move(_ tab: Tab, to index: Int) {
        guard let from = tabs.firstIndex(where: { $0.id == tab.id }) else { return }
        tabs.remove(at: from)
        let pinned = pinnedCount
        tabs.insert(tab, at: tab.isPinned ? min(index, pinned) : min(max(index, pinned), tabs.count))
    }

    /// Takes a tab out of the window, selects its neighbor, the one after it or, for the last, before it, and returns
    /// where it was. A window always has a tab, so a float becomes one in place of the only one. Without a float the only
    /// one stays, and it's nil.
    func remove(_ tab: Tab) -> Int? {
        guard let index = tabs.firstIndex(where: { $0.id == tab.id }) else { return nil }
        if tabs.count == 1 {
            guard let alone = float?.tab else { return nil }
            float = nil
            tabs.append(alone)
        }
        tabs.remove(at: index)
        tab.isSelected = false
        if selection == tab.id { selection = tabs[min(index, tabs.count - 1)].id }
        return index
    }

    /// Takes a tab out of the window, or a split of it in a tab of its own, with where it was. The float has its tab
    /// already, and a tab's only split takes its tab along. It's nil for one that isn't here, or that has the window to
    /// itself, which leaves with its window.
    func lift(_ split: Split? = nil, from tab: Tab) -> (tab: Tab, origin: Origin)? {
        if let split, tab.splits[split.id] == nil { return nil }
        if let float, float.tab === tab {
            self.float = nil
            return (tab, float.origin)
        }
        let tree = tab.tree
        if let split, tab.remove(split.id) != nil { return (Tab(split, from: tab), .split(tab: tab.id, tree: tree)) }
        return remove(tab).map { (tab, .tab(index: $0)) }
    }

    /// Puts what ``lift(_:from:)`` or ``remove(_:)`` took back where it was, without changing tabs or focus: a split
    /// beside the one it left, or the one that took its place, and a tab at its place in the strip. Returns the tab it's
    /// in now, or nil when its tab has left the window.
    func putBack(_ tab: Tab, to origin: Origin) -> Tab? {
        switch origin {
        case .split(let id, let tree):
            guard let home = tabs.first(where: { $0.id == id }), home.reopen(tab.focused, from: tree) else { return nil }
            return home
        case .tab(let index):
            insert(tab, at: index, selecting: false)
            return tab
        }
    }

    func selectTab(offset: Int) {
        guard let index = tabs.firstIndex(where: { $0.id == selection }) else { return }
        selection = tabs[(index + offset + tabs.count) % tabs.count].id
    }
}

extension Window {
    /// Where a tab, or a split in a tab of its own, was in a window, so a float goes back there, and so does what a
    /// person closed.
    enum Origin: Equatable {
        /// Among the splits of a tab, with its tree as it was then.
        case split(tab: UUID, tree: SplitTree)
        /// In the strip, at this place.
        case tab(index: Int)
    }

    /// The split floating over a window's tabs in a small sheet at one of its corners, which stays in sight whichever
    /// tab shows. It keeps where it came from, so Put Back returns it there.
    @MainActor @Observable package final class Float {
        /// The window's corners, where a float rests.
        package enum Corner: String, Codable, CaseIterable {
            case topLeading, topTrailing, bottomLeading, bottomTrailing

            init(isTop: Bool, isLeading: Bool) {
                self = isTop ? (isLeading ? .topLeading : .topTrailing) : (isLeading ? .bottomLeading : .bottomTrailing)
            }

            var isTop: Bool { self == .topLeading || self == .topTrailing }
            var isLeading: Bool { self == .topLeading || self == .bottomLeading }

            /// Whether a float here lies past the layout's edge toward `direction`, so the keyboard reaches it that way.
            func lies(toward direction: SplitTree.Direction) -> Bool {
                switch direction {
                case .left: isLeading
                case .right: !isLeading
                case .up: isTop
                case .down: !isTop
                }
            }
        }

        /// The float's split in a tab of its own: the tab it took along, or one it shares nothing else with.
        let tab: Tab
        let origin: Origin
        /// Whether the float takes keys rather than the selected tab's focused split.
        var hasKeyboard = false
        /// Whether it's tucked off its corner's side of the window, where a sliver of it stays. A tucked float can't
        /// take the keyboard, so tucking one that has it gives the keyboard back to the layout.
        var isTucked = false {
            didSet { if isTucked, hasKeyboard { hasKeyboard = false } }
        }

        init(tab: Tab, origin: Origin) {
            self.tab = tab
            self.origin = origin
        }

        package var split: Split { tab.focused }
    }
}
