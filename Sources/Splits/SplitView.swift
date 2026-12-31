import AppKit
import SwiftUI
import Thrush

/// A terminal or web page. A terminal closes once its program ends.
struct SplitView: View {
    let tab: Tab
    let split: Split
    let isActive: Bool
    let controller: WindowController
    /// Whether the window is key, which it can't be while another app is active.
    @Environment(\.controlActiveState) private var windowState

    var body: some View {
        content
            .modifier(Keyboard.Taker(split: split, controller: controller))
            .onAppear { controller.overlay.watchSize(of: split.id) }
            .onChange(of: isInFront, initial: true) { _, isInFront in split.isInFront = isInFront }
            .onChange(of: split.hasEnded, initial: true) { _, ended in
                guard ended else { return }
                // It closes as ⌘W would, with the splits around it settling into its room.
                Workspace.shared.close(ended: split)
            }
    }

    /// Whether a person sees the split: its tab shows, no maximized split covers it, and its window is key.
    private var isInFront: Bool {
        isActive && (!tab.isMaximized || tab.focus == split.id) && windowState == .key
    }

    /// Whether the split takes keys: the float while it has the keyboard, or else the focused split of the selected tab.
    /// A hidden tab's focused split draws as focused, ready for when it shows.
    private var isFocused: Bool {
        if tab.isSelected { return tab.focus == split.id && controller.model.float?.hasKeyboard != true }
        if let float = controller.model.float, float.tab === tab { return float.hasKeyboard }
        return tab.focus == split.id
    }

    @ViewBuilder private var content: some View {
        switch split.content {
        case .terminal(let client):
            Terminal(client: client, controller: controller, isActive: isActive, isFocused: isFocused,
                     zoom: split.zoom, menuItems: menuItems)
        case .page(let page):
            PageView(page: page)
                .onAppear { page.view.menuItems = menuItems }
        }
    }
}

extension Split {
    /// What a person can do to a split, from its handle, its menu or VoiceOver, which act on that split rather than the
    /// one with focus, or from the menu bar.
    enum Action: Hashable {
        /// Opens a split on its right or under it, of its own kind or the given one.
        case split(SplitTree.Axis, Kind? = nil)
        /// Fills its tab with it, or brings the tab's others back.
        case maximize, restore
        /// Floats it over the window's tabs, or puts it back where it floated from.
        case float, putBack
        case close

        /// The actions a split in `tab` offers. A tab of one split has nothing to maximize, and closing its split
        /// closes the tab. A window's only split has nothing to float over.
        @MainActor static func offered(in tab: Tab, of window: Window) -> [Action] {
            var actions: [Action] = [.split(.horizontal), .split(.vertical)]
            if tab.splits.count > 1 { actions.append(tab.isMaximized ? .restore : .maximize) }
            if window.canFloat(from: tab) { actions.append(.float) }
            return actions + [.close]
        }

        /// What the float offers.
        static let floated: [Action] = [.putBack, .close]

        /// Whether it splits the split.
        var isSplit: Bool { if case .split = self { true } else { false } }

        /// This action opening a kind, if it splits, or as it is.
        func opening(_ kind: Kind) -> Action { if case .split(let axis, _) = self { .split(axis, kind) } else { self } }

        var title: String {
            switch self {
            case .split(let axis, let kind):
                (axis == .horizontal ? "Split Right" : "Split Down") + (kind.map { " (\($0.title))" } ?? "")
            case .maximize: "Maximize Split"
            case .restore: "Restore Split"
            case .float: "Float Split"
            case .putBack: "Put Back"
            case .close: "Close Split"
            }
        }

        /// Its symbol, or that of the kind it's given to open.
        var symbol: String {
            switch self {
            case .split(let axis, let kind): kind?.symbol ?? (axis == .horizontal ? Symbol.splitRight : Symbol.splitDown)
            case .maximize: Symbol.maximize
            case .restore: Symbol.restore
            case .float: Symbol.float
            case .putBack: Symbol.putBack
            case .close: Symbol.close
            }
        }

        /// Does the action to `split`, a split of the selected tab or the float. Splitting a maximized split restores
        /// the tab and splits it in one motion.
        @MainActor func perform(on split: Split, controller: WindowController) {
            let tab = controller.model.selectedTab
            switch self {
            case .split(let axis, let kind):
                tab.focus = split.id
                Workspace.shared.split(controller.model, on: axis, opening: kind)
            case .maximize:
                tab.focus = split.id
                tab.isMaximized = true
            case .restore: tab.isMaximized = false
            case .float: controller.float(split)
            case .putBack: controller.putBack()
            case .close: controller.close(split)
            }
        }
    }
}

extension SplitView {
    /// What a right-click in the split and VoiceOver offer after its own items, in three groups: the split's split
    /// items, then Maximize Split or Restore Split, Float Split and Mute Split or Unmute Split, which the handle leaves
    /// out, then Close Split. A tab of one split has nothing to maximize and a window's only split nothing to float
    /// over, so those show disabled, as the menu bar's do, and VoiceOver leaves them out. The float offers Put Back and
    /// Mute Split, then Close Split.
    private func menuItems() -> [NSMenuItem] {
        let (tab, split, controller) = (tab, split, controller)
        func item(_ action: Split.Action) -> NSMenuItem {
            MenuItem(action.title, action.symbol) { action.perform(on: split, controller: controller) }
        }
        let mute = MenuItem(split.isMuted ? "Unmute Split" : "Mute Split", split.isMuted ? Symbol.unmute : Symbol.mute) {
            split.isMuted.toggle()
        }
        if controller.model.float?.split === split { return [item(.putBack), mute, .separator(), item(.close)] }
        let maximize = item(tab.isMaximized ? .restore : .maximize), float = item(.float)
        maximize.isEnabled = tab.splits.count > 1
        float.isEnabled = controller.model.canFloat(from: tab)
        return split.kind.splits.map(item) + [.separator(), maximize, float, mute, .separator(), item(.close)]
    }

    /// A split's terminal, drawn and typed as Settings say. It reads the settings itself, since a view holding them
    /// differs from its last one each time its parent runs, and every split would then run its body on each frame of a
    /// motion. For the same reason it compares by what it shows: the settings update it themselves, and the menu's items
    /// always come from the same split.
    private struct Terminal: View, Equatable {
        let client: TerminalClient
        let controller: WindowController
        let isActive: Bool
        let isFocused: Bool
        let zoom: Double
        let menuItems: @MainActor () -> [NSMenuItem]
        private var settings = TerminalSettings()
        /// Whether the terminal draws as the focused split, which follows focus a transaction later.
        @State private var looksFocused: Bool?

        nonisolated static func == (a: Self, b: Self) -> Bool {
            a.client === b.client && a.controller === b.controller && a.isActive == b.isActive
                && a.isFocused == b.isFocused && a.zoom == b.zoom
        }

        var body: some View {
            TerminalView(client, isActive: isActive, isFocused: looksFocused ?? isFocused, settings: settings,
                         zoom: zoom, menuItems: menuItems) { [weak controller] in controller?.window }
                // The glass cross-fades with the handle as focus moves, in a transaction of its own, since an animation
                // in the one that moves or opens a split would glide its terminal across the tab too.
                .onChange(of: isFocused, initial: true) { _, focused in
                    withAnimation(looksFocused == nil ? nil : .easeInOut(duration: 0.15)) { looksFocused = focused }
                }
                .environment(\.openURL, OpenURLAction { [window = controller.model] url in
                    Workspace.shared.open(url, from: window) ? .handled : .systemAction
                })
                .overlay {
                    // The client keeps trying, so the terminal starts as soon as another one closes.
                    if client.status == .full {
                        Notice(
                            title: "Waiting for a free terminal",
                            reason: "Mutation is running as many terminals as it can. Close one, and this one starts.")
                    }
                }
                .animation(.easeOut(duration: 0.15), value: client.status == .full)
        }
    }
}
