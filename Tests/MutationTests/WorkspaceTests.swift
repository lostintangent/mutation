import AppKit
import Foundation
import Testing
@testable import Mutation

@MainActor struct WorkspaceSaveTests {
    @Test func whatTheWorkspaceRestoresItSavesAsItWas() async throws {
        let file = FileManager.default.temporaryDirectory.appending(path: "\(UUID().uuidString).json")
        defer { try? FileManager.default.removeItem(at: file) }
        let folder = URL(filePath: "/tmp/", directoryHint: .isDirectory), address = URL(string: "http://localhost:5173/")!
        let pinned = UUID(), page = UUID(), terminal = UUID()
        let tree = SplitTree(root: .stack(.vertical, [page, terminal].map { .init(node: .split($0), share: 0.5) }))
        let tabs = [
            Workspace.Saved.Tab(id: UUID(), color: .green, pinned: true, focus: pinned, tree: SplitTree(pinned),
                                splits: [.init(id: pinned, location: folder)]),
            Workspace.Saved.Tab(id: UUID(), title: "API", maximized: true, focus: terminal, tree: tree,
                                splits: [.init(id: page, location: address, zoom: 2, muted: true),
                                         .init(id: terminal, zoom: 2, muted: true)]),
        ]
        let window = Workspace.Saved.Window(id: UUID(), tabs: tabs, selection: tabs[1].id)
        try JSONEncoder().encode(Workspace.Saved(windows: [window], front: window.id)).write(to: file)
        let restored = Workspace(file: file)
        let favorites = [Location(address), Location(folder)]
        for favorite in favorites { restored.toggleFavorite(favorite) }
        await restored.saved()

        let workspace = Workspace(file: file)
        let saved = try #require(workspace.windows.first)
        #expect(workspace.windows.count == 1 && workspace.front === saved && saved.id == window.id)
        #expect(saved.tabs.map(\.id) == tabs.map(\.id) && saved.selection == tabs[1].id)
        let (first, second) = (saved.tabs[0], saved.tabs[1])
        #expect(first.isPinned && first.tint == .green && first.title == nil)
        #expect(first.focused.location == Location(folder))
        #expect(!second.isPinned && second.tint == nil && second.shownTitle == "API")
        #expect(second.tree == tree && second.focus == terminal)
        #expect(second.splits[page]?.location?.url == address && second.splits[terminal]?.zoom == 2)
        #expect(second.splits[page]?.zoom == 2 && second.splits[page]?.page?.view.pageZoom == 1.25,
                "A zoomed page opens again at its zoom.")
        #expect(second.isMuted, "A muted tab stays muted from one launch to the next.")
        #expect(second.isMaximized && !first.isMaximized, "A maximized tab stays maximized from one launch to the next.")
        #expect(workspace.favorites == favorites, "Favorites kept since the launch are saved in the order they were kept.")
    }
}

@MainActor struct SplitTitleTests {
    @Test func aTerminalIsNamedForItsProgramOrElseItsFolderFromItsFirstFrame() {
        let workspace = Workspace()
        // Before its shell reports a folder, a new terminal is named for the one it opens in.
        #expect(workspace.makeTerminal(in: URL(filePath: "/tmp/site/", directoryHint: .isDirectory)).title == "site")
        #expect(workspace.makeTerminal().title == "~")

        let thrush = URL(filePath: "/Users/someone/thrush/", directoryHint: .isDirectory)
        #expect(Split.title("", program: "btop", folder: .homeDirectory) == "btop")
        #expect(Split.title("notes.md - VIM", program: "vim", folder: thrush) == "notes.md - VIM")
    }

    /// A title a person gives a tab wins over its focused split's, whatever names that, until it's cleared.
    @Test func aTabsGivenTitleWinsOverItsSplitsUntilItsCleared() {
        let workspace = Workspace()
        let tab = Tab(workspace.makeTerminal(in: URL(filePath: "/tmp/site/", directoryHint: .isDirectory)))
        workspace.rename(tab, " API server ")
        #expect(tab.title == "API server" && tab.shownTitle == "API server")
        workspace.rename(tab, "  ")
        #expect(tab.title == nil && tab.shownTitle == "site")
    }
}

@MainActor struct WindowTests {
    /// Merge All Windows brings every window's tabs to the end of the front one, in order, and closes the rest, and
    /// the front window keeps showing its tab.
    @Test func mergingAllWindowsBringsEveryTabIntoTheFrontOne() throws {
        let ids = (0..<5).map { _ in UUID() }
        func tab(_ id: UUID) -> Workspace.Saved.Tab {
            let split = UUID()
            return Workspace.Saved.Tab(id: id, focus: split, tree: SplitTree(split), splits: [])
        }
        let windows = [
            Workspace.Saved.Window(id: UUID(), tabs: [tab(ids[0]), tab(ids[1])], selection: ids[0]),
            Workspace.Saved.Window(id: UUID(), tabs: [tab(ids[2])], selection: ids[2]),
            Workspace.Saved.Window(id: UUID(), tabs: [tab(ids[3]), tab(ids[4])], selection: ids[4]),
        ]
        let workspace = try Workspace(opening: Workspace.Saved(windows: windows, front: windows[0].id))
        let front = try #require(workspace.windows.first)
        let others = workspace.windows.dropFirst()

        workspace.mergeAllWindows(into: front)
        #expect(workspace.windows.map(\.id) == [front.id])
        #expect(front.tabs.map(\.id) == ids && front.selection == ids[0])
        // A window always has a tab, since its view shows the selected one until it's gone.
        #expect(others.allSatisfy { !$0.tabs.isEmpty })
    }

    /// A tab dropped on a split's edge in another window brings its splits there arranged as they were, and its window
    /// closes as its last tab leaves. A split dropped on another tab's edge leaves its own tab for that one, and one
    /// dropped on its own tab's edge moves there.
    @Test func aTabOrSplitDroppedOnAnotherTabsEdgeJoinsThatTab() throws {
        let (a, b, c, d) = (UUID(), UUID(), UUID(), UUID())
        var row = SplitTree(b)
        row.insert(c, beside: b, on: .horizontal)
        let tabs = [UUID(), UUID(), UUID()]
        let windows = [
            Workspace.Saved.Window(id: UUID(), tabs: [
                Workspace.Saved.Tab(id: tabs[0], focus: a, tree: SplitTree(a), splits: []),
                Workspace.Saved.Tab(id: tabs[1], focus: d, tree: SplitTree(d), splits: []),
            ], selection: tabs[0]),
            Workspace.Saved.Window(id: UUID(), tabs: [Workspace.Saved.Tab(id: tabs[2], focus: c, tree: row, splits: [])],
                                   selection: tabs[2]),
        ]
        let workspace = try Workspace(opening: Workspace.Saved(windows: windows, front: windows[0].id))
        let (front, other) = (workspace.windows[0], workspace.windows[1])
        let (target, beside, moved) = (front.tabs[0], front.tabs[1], other.tabs[0])

        workspace.move(of: moved, from: other, beside: [a], at: .down, in: target)
        #expect(workspace.windows.map(\.id) == [front.id])
        #expect(target.tree.root == .stack(.vertical, [.init(node: .split(a), share: 0.5), .init(node: row.root, share: 0.5)]))
        #expect(target.focus == c && Set(target.splits.keys) == [a, b, c])

        let (first, second) = (try #require(target.splits[b]), try #require(target.splits[c]))
        workspace.move(first, of: target, from: front, beside: [d], at: .left, in: beside)
        #expect(target.tree.splits == [a, c] && target.splits[b] == nil)
        #expect(beside.tree.splits == [b, d] && beside.focus == b && beside.splits[b] != nil)

        workspace.move(second, of: target, from: front, beside: [a], at: .up, in: target)
        #expect(target.tree.splits == [c, a] && target.focus == c)
    }

    @Test func choosingAnotherTabClosesTheLocationField() {
        let window = Window(tabs: [Tab(.terminal()), Tab(.terminal())])
        (window.isLocating, window.isEditingAddress) = (true, true)
        window.selection = window.tabs[0].id
        #expect(window.isLocating && window.isEditingAddress)
        window.selection = window.tabs[1].id
        #expect(!window.isLocating)
        // So the next Open Location opens a tab rather than editing a page's address.
        window.isLocating = true
        #expect(!window.isEditingAddress)
    }

    /// Each tab knows whether it's selected, so its canvas follows its own selection, as a tab moves between windows
    /// too.
    @Test func onlyTheSelectedTabIsMarkedSelected() {
        let (a, b, c) = (Tab(.terminal()), Tab(.terminal()), Tab(.terminal()))
        let window = Window(tabs: [a, b], selection: b.id)
        #expect(!a.isSelected && b.isSelected)
        window.selection = a.id
        #expect(a.isSelected && !b.isSelected)
        window.insert(c)
        #expect(!a.isSelected && c.isSelected)
        _ = window.remove(c)
        let other = Window(tabs: [Tab(.terminal())])
        other.insert(c, at: 0)
        other.selection = other.tabs[1].id
        #expect(!c.isSelected && window.tabs.filter(\.isSelected).map(\.id) == [window.selection])
    }

    /// New Web Tab's field edits the blank page it opens, so what's typed loads there.
    @Test func aNewWebTabOpensTheFieldOnABlankPageAtTheEnd() throws {
        let workspace = Workspace()
        let window = Window(tabs: [Tab(workspace.makeTerminal()), Tab(workspace.makeTerminal())])
        workspace.newPage(in: window)
        #expect(window.tabs.count == 3)
        #expect(window.selection == window.tabs[2].id)
        let page = try #require(window.selectedTab.focused.page)
        #expect(page.address == Page.blank)
        #expect(window.isLocating && window.isEditingAddress)
    }

    /// A split opens more of its kind beside the focused split, or the other kind from Split Right (Web) or Split Right
    /// (Terminal). A page opens blank with the field open on it.
    @Test func aSplitOpensMoreOfItsKindOrTheOther() throws {
        let workspace = Workspace()
        let terminal = workspace.makeTerminal()
        let window = Window(tabs: [Tab(terminal)])
        let tab = window.selectedTab
        workspace.split(window, on: .horizontal, opening: .web)
        #expect(window.tabs.count == 1 && tab.splits.count == 2)
        #expect(tab.orderedSplits.map(\.id).first == terminal.id && tab.focus != terminal.id)
        #expect(tab.focused.page?.address == Page.blank)
        #expect(window.isLocating && window.isEditingAddress)

        (window.isLocating, window.isEditingAddress) = (false, false)
        workspace.split(window, on: .vertical)
        #expect(tab.splits.count == 3 && tab.focused.page?.address == Page.blank)
        #expect(window.isLocating && window.isEditingAddress)
        workspace.split(window, on: .vertical, opening: .terminal)
        #expect(tab.splits.count == 4 && tab.focused.page == nil)
        workspace.split(window, on: .horizontal)
        #expect(tab.splits.count == 5 && tab.focused.page == nil)
    }

    /// A click on a local address opens the page beside the terminal that printed it, not the focused one, maximized
    /// and with the keyboard, the float's too. Restore Split shows it beside its server.
    @Test func aLocalAddressOpensMaximizedOverItsServer() throws {
        let workspace = Workspace()
        let (editor, server) = (workspace.makeTerminal(), workspace.makeTerminal())
        let window = Window(tabs: [Tab(editor)])
        let tab = window.selectedTab
        tab.insert(server, beside: editor.id, on: .vertical)
        tab.focus = editor.id
        window.float = Window.Float(tab: Tab(.terminal()), origin: .tab(index: 1))
        window.float?.hasKeyboard = true
        let address = try #require(URL(string: "http://localhost:5173/"))

        workspace.open(address, over: server, in: window)
        let page = tab.focused
        #expect(page.page?.address == address && tab.isMaximized && window.float?.hasKeyboard == false)
        #expect(workspace.recents.first == Location(address))
        tab.isMaximized = false
        let frames = tab.tree.frames(in: CGRect(x: 0, y: 0, width: 800, height: 600), spacing: SplitsView.spacing).splits
        let (left, right) = (try #require(frames[server.id]), try #require(frames[page.id]))
        #expect(right.minY == left.minY && right.minX > left.maxX, "The page should open to the right of its server.")
    }

    /// `mutation split` opens a terminal beside the split it ran in, in that split's tab even while another tab shows,
    /// in its folder and at its zoom. From the quick terminal it splits the focused split of the window used last.
    @Test func theCLIOpensATerminalBesideTheSplitItRanIn() throws {
        let folder = URL(filePath: "/tmp/", directoryHint: .isDirectory)
        let (caller, shown) = (UUID(), UUID())
        let tabs = [UUID(), UUID()]
        let window = Workspace.Saved.Window(id: UUID(), tabs: [
            Workspace.Saved.Tab(id: tabs[0], focus: caller, tree: SplitTree(caller),
                                splits: [Workspace.Saved.Split(id: caller, location: folder, zoom: 2)]),
            Workspace.Saved.Tab(id: tabs[1], focus: shown, tree: SplitTree(shown), splits: []),
        ], selection: tabs[1])
        let workspace = try Workspace(opening: Workspace.Saved(windows: [window], front: window.id))
        let (hidden, selected) = (workspace.windows[0].tabs[0], workspace.windows[0].tabs[1])

        let new = workspace.openTerminal(beside: hidden.splits[caller])
        #expect(hidden.tree.splits == [caller, new.id] && workspace.windows[0].selection == tabs[1])
        #expect(new.folder == folder && new.zoom == 2)

        workspace.quick = workspace.makeTerminal(in: folder)
        let fromQuick = workspace.openTerminal(beside: workspace.quick)
        #expect(selected.tree.splits == [shown, fromQuick.id] && fromQuick.folder == folder)
    }

    /// A recent's xmark forgets it, and the next recent comes in at the foot of the five opened last.
    @Test func forgettingARecentBringsTheNextOneInAndKeepsTheFavorites() throws {
        let pages = (0..<7).map { Location(URL(string: "https://site\($0).example/")!) }
        let workspace = try Workspace(opening: Workspace.Saved(windows: [], favorites: [pages[0]], recents: pages))
        #expect(workspace.lastOpened.map(\.url) == pages[1...5].map(\.url))
        workspace.forget(pages[2])
        #expect(workspace.lastOpened.map(\.url) == [1, 3, 4, 5, 6].map { pages[$0].url })
        #expect(workspace.favorites.map(\.url) == [pages[0].url])
    }
}

@MainActor struct FloatTests {
    /// A window whose selected tab has `a` beside `b`, and whose other tab has `c` alone.
    private static let ids = (a: UUID(), b: UUID(), c: UUID())
    private static var saved: Workspace.Saved {
        var row = SplitTree(ids.a)
        row.insert(ids.b, beside: ids.a, on: .horizontal)
        let tabs = [UUID(), UUID()]
        let window = Workspace.Saved.Window(id: UUID(), tabs: [
            Workspace.Saved.Tab(id: tabs[0], focus: ids.a, tree: row, splits: []),
            Workspace.Saved.Tab(id: tabs[1], focus: ids.c, tree: SplitTree(ids.c), splits: []),
        ], selection: tabs[0])
        return Workspace.Saved(windows: [window], front: window.id)
    }

    /// A float leaves the keyboard to the neighbor that took its room, takes it on a click and gives it back as another
    /// tab shows. Put Back returns it beside the split it left at the share it had, without changing tabs.
    @Test func putBackReturnsASplitWhereItFloatedFrom() throws {
        let workspace = try Workspace(opening: Self.saved)
        let window = try #require(workspace.windows.first)
        let (tab, other, row) = (window.tabs[0], window.tabs[1], window.tabs[0].tree)

        workspace.float(try #require(tab.splits[Self.ids.a]))
        let float = try #require(window.float)
        #expect(float.split.id == Self.ids.a && tab.tree.splits == [Self.ids.b] && window.focused.id == Self.ids.b)
        float.hasKeyboard = true
        #expect(window.focused.id == Self.ids.a)
        window.selection = other.id
        #expect(!float.hasKeyboard && window.focused.id == Self.ids.c)

        workspace.putBack(in: window)
        #expect(window.float == nil && tab.tree == row && tab.focus == Self.ids.b && window.selection == other.id)
    }

    /// A float carried from its grip lands where any split does, beside a split or as a tab in the strip, and its
    /// window floats nothing after.
    @Test func aFloatCarriedFromItsGripLandsAsASplitDoes() throws {
        let workspace = try Workspace(opening: Self.saved)
        let window = try #require(workspace.windows.first)
        let (tab, other) = (window.tabs[0], window.tabs[1])

        workspace.float(try #require(tab.splits[Self.ids.a]))
        window.selection = other.id
        let float = try #require(window.float)
        workspace.move(float.split, of: float.tab, from: window, beside: [Self.ids.c], at: .left, in: other)
        #expect(window.float == nil && other.tree.splits == [Self.ids.a, Self.ids.c] && tab.tree.splits == [Self.ids.b])

        workspace.float(try #require(other.splits[Self.ids.a]))
        let floated = try #require(window.float)
        workspace.move(floated.split, of: floated.tab, from: window, to: window, at: 0)
        #expect(window.float == nil && window.tabs.count == 3 && window.tabs[0] === floated.tab)
        #expect(window.selection == floated.tab.id && floated.tab.tree.splits == [Self.ids.a])
    }

    /// A tab's only split takes its tab along, and Put Back opens the tab again where it was. Floating another split
    /// puts the first back.
    @Test func aLoneSplitTakesItsTabAndAnotherFloatSendsItBack() throws {
        let workspace = try Workspace(opening: Self.saved)
        let window = try #require(workspace.windows.first)
        let (tab, other, row) = (window.tabs[0], window.tabs[1], window.tabs[0].tree)

        window.selection = other.id
        workspace.float(try #require(other.splits[Self.ids.c]))
        #expect(window.tabs.map(\.id) == [tab.id] && window.float?.tab === other && window.selection == tab.id)
        workspace.putBack(in: window)
        #expect(window.tabs.map(\.id) == [tab.id, other.id] && window.selection == tab.id && window.float == nil)

        workspace.float(try #require(tab.splits[Self.ids.a]))
        workspace.float(try #require(other.splits[Self.ids.c]))
        #expect(window.float?.split.id == Self.ids.c && tab.tree == row && window.tabs.map(\.id) == [tab.id])
    }

    /// A window's only split has nothing to float over. A closed float comes back with ⇧⌘T where it came from.
    @Test func aClosedFloatReopensWhereItCameFrom() throws {
        let workspace = try Workspace(opening: Self.saved)
        let window = try #require(workspace.windows.first)
        let (tab, row) = (window.tabs[0], window.tabs[0].tree)
        let lone = Window(tabs: [Tab(.terminal())])
        #expect(!lone.canFloat(from: lone.selectedTab))

        let split = try #require(tab.splits[Self.ids.a])
        workspace.float(split)
        workspace.close(split)
        #expect(window.float == nil && split.isClosed && workspace.canReopen)
        workspace.reopen(in: window)
        #expect(tab.tree == row && tab.focus == split.id && !split.isClosed)
    }

    /// A window always has a tab, so a float over the last one becomes the window's tab as that one ends, closes or
    /// moves away, rather than going with it.
    @Test func aFloatTakesThePlaceOfTheWindowsLastTab() throws {
        for leaves in ["ends", "closes", "moves"] {
            let workspace = try Workspace(opening: Self.saved)
            let window = try #require(workspace.windows.first)
            let split = try #require(window.tabs[0].splits[Self.ids.a])
            workspace.close(window.tabs[1], in: window)
            workspace.float(split)
            let last = window.selectedTab
            switch leaves {
            case "ends": workspace.close(ended: last.focused)
            case "closes": workspace.close(last.focused)
            default: workspace.move(of: last, from: window, to: Window(tabs: [Tab(.terminal())]), at: 0)
            }
            #expect(workspace.windows.count == 1 && window.float == nil, "\(leaves)")
            #expect(window.tabs.count == 1 && window.focused === split && !split.isClosed, "\(leaves)")
        }
    }

    /// The workspace saves a float with its window, its corner and where it came from.
    @Test func aFloatIsSavedWithItsWindow() async throws {
        let file = FileManager.default.temporaryDirectory.appending(path: "\(UUID().uuidString).json")
        defer { try? FileManager.default.removeItem(at: file) }
        try JSONEncoder().encode(Self.saved).write(to: file)
        let saving = Workspace(file: file)
        let row = saving.windows[0].tabs[0].tree
        saving.float(try #require(saving.windows[0].tabs[0].splits[Self.ids.a]))
        saving.windows[0].floatCorner = .topLeading
        saving.windows[0].floatSize = CGSize(width: 520, height: 300)
        saving.windows[0].float?.isTucked = true
        await saving.saved()

        let workspace = Workspace(file: file)
        let window = try #require(workspace.windows.first)
        #expect(window.float?.split.id == Self.ids.a && window.floatCorner == .topLeading)
        #expect(window.floatSize == CGSize(width: 520, height: 300) && window.float?.isTucked == true)
        workspace.putBack(in: window)
        #expect(window.tabs[0].tree == row)
    }

    /// A float let go rests in the corner its speed carries it nearest, or tucks away past the side that has more than
    /// half of it, whether it was let go there or thrown there.
    @Test func aThrowRestsInACornerOrTucksAway() {
        let window = CGSize(width: 1200, height: 800)
        let resting = FloatMotion.frame(at: .bottomTrailing, in: window)
        let toward = { (dx: CGFloat, dy: CGFloat) in resting.offsetBy(dx: dx, dy: dy) }
        #expect(FloatMotion.rest(released: toward(-200, -100), projected: toward(-900, -500), in: window)
            == (.topLeading, false))
        #expect(FloatMotion.rest(released: toward(-200, -100), projected: toward(-100, -50), in: window)
            == (.bottomTrailing, false))
        #expect(FloatMotion.rest(released: toward(-300, -500), projected: toward(400, -500), in: window)
            == (.topTrailing, true))
        #expect(FloatMotion.rest(released: toward(-1000, 0), projected: toward(-700, 0), in: window)
            == (.bottomLeading, true))
    }

    /// A float dragged past the line where letting go tucks it away becomes its sliver in hand, and dragged back inside
    /// the line it's the sheet again, so what it shows in hand is where letting go puts it.
    @Test func aFloatHeldPastTheLineIsItsSliver() throws {
        let workspace = try Workspace(opening: Self.saved)
        let window = try #require(workspace.windows.first)
        workspace.float(try #require(window.tabs[0].splits[Self.ids.a]))
        let size = CGSize(width: 1200, height: 800)
        let motion = FloatMotion()
        motion.follow(window.float, corner: .bottomTrailing, size: nil, in: size)
        let line = size.width - FloatMotion.frame(at: .bottomTrailing, in: size).midX
        motion.hold()
        let sliver = { motion.current?.sliver.target }
        motion.drag(by: CGSize(width: line - 1, height: 0))
        #expect(sliver() == 0)
        motion.drag(by: CGSize(width: line + 1, height: 0))
        #expect(sliver() == 1)
        motion.drag(by: CGSize(width: line - 1, height: -100))
        #expect(sliver() == 0)
        motion.drag(by: CGSize(width: line + 200, height: 0))
        #expect(sliver() == 1)
        #expect(motion.release(velocity: .zero, projected: CGSize(width: line + 200, height: 0))?.isTucked == true)
    }

    /// A float let go past the line slides straight to its sliver, never back toward the window, whatever speed the
    /// pointer had as it let go, and stays the sliver all the way.
    @Test(.disabled(if: Motion.reducesMotion)) func aFloatLetGoPastTheLineSlidesStraightToItsSliver() throws {
        let workspace = try Workspace(opening: Self.saved)
        let window = try #require(workspace.windows.first)
        workspace.float(try #require(window.tabs[0].splits[Self.ids.a]))
        let float = try #require(window.float)
        let size = CGSize(width: 900, height: 600)
        let host = NSWindow(contentRect: CGRect(origin: .zero, size: size), styleMask: .borderless, backing: .buffered,
                            defer: true)
        let motion = FloatMotion()
        motion.clock.attach(to: host.contentView)
        motion.follow(float, corner: .bottomTrailing, size: nil, in: size)
        let line = size.width - FloatMotion.frame(at: .bottomTrailing, in: size).midX
        motion.hold()
        motion.drag(by: CGSize(width: line + 100, height: 0))
        while motion.step(1.0 / 60) {}
        let rest = try #require(motion.release(velocity: CGSize(width: -400, height: 0),
                                               projected: CGSize(width: line + 100, height: 0)))
        float.isTucked = rest.isTucked
        motion.follow(float, corner: rest.corner, size: nil, in: size)
        var edge = try #require(motion.current).drawn.minX
        while motion.step(1.0 / 60) {
            let sheet = try #require(motion.current)
            // Within half a point, which a spring's last settling can't show.
            #expect(sheet.drawn.minX > edge - 0.5 && sheet.sliver.value == 1)
            edge = sheet.drawn.minX
        }
        #expect(motion.current?.drawn.minX == size.width - FloatMotion.sliver)
    }

    /// A floated page is open in its window, so the strip doesn't offer its local address again.
    @Test func aFloatedPageIsOpenInItsWindow() {
        let address = URL(string: "http://localhost:5173/")!
        let window = Window(tabs: [Tab(.terminal())])
        #expect(!window.isOpen(address))
        window.float = Window.Float(tab: Tab(Split(id: UUID(), content: .page(Page(address)))), origin: .tab(index: 1))
        #expect(window.isOpen(address))
    }

    /// A float is 400 × 260 pt, or half the window below the strip where that's less, and a resized one keeps its size
    /// between 20 columns by 4 rows under its row and the window less its margins.
    @Test func aFloatsSizeStaysWithinItsLimits() {
        let window = CGSize(width: 1200, height: 800), small = CGSize(width: 600, height: 400)
        let least = CGSize(width: SplitsView.minimum(on: .horizontal),
                           height: SplitsView.minimum(on: .vertical) + FloatMotion.row)
        #expect(FloatMotion.size(nil, in: window) == CGSize(width: 400, height: 260))
        #expect(FloatMotion.size(nil, in: small) == CGSize(width: 300, height: (400 - StripMotion.height) / 2))
        #expect(FloatMotion.size(CGSize(width: 10, height: 10), in: window) == least)
        #expect(FloatMotion.size(CGSize(width: 5000, height: 5000), in: window)
            == CGSize(width: 600, height: (800 - StripMotion.height) / 2))
        // A short window shrinks the float no further than its least, and growing again gives back its size.
        let given = CGSize(width: 500, height: 300)
        let short = CGSize(width: 420, height: 200)
        #expect(FloatMotion.size(given, in: short) == CGSize(width: 210, height: least.height))
        #expect(FloatMotion.size(given, in: window) == given)
        let tucked = FloatMotion.frame(at: .bottomLeading, isTucked: true, in: window)
        #expect(tucked.maxX == FloatMotion.sliver)
    }
}
