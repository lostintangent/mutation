import AppKit
import SwiftUI
import Thrush

/// A terminal or web page. A terminal closes once its program ends.
struct SplitView: View {
    let window: Window
    let tab: Tab
    let split: Split
    let isActive: Bool
    let controller: WindowController
    /// Whether the window is key, which it can't be while another app is active.
    @Environment(\.controlActiveState) private var windowState

    var body: some View {
        content
            .background(WindowController.Marker(controller: controller, split: split.id))
            .onChange(of: isInFront, initial: true) { _, isInFront in split.isInFront = isInFront }
            .onChange(of: split.hasEnded, initial: true) { _, ended in
                guard ended else { return }
                // It closes as ⌘W would, with the splits around it settling into its room.
                Workspace.shared.close(ended: split, in: window)
            }
    }

    /// Whether a person sees the split: its tab shows, no maximized split covers it, and its window is key.
    private var isInFront: Bool {
        isActive && (!tab.isMaximized || tab.focus == split.id) && windowState == .key
    }

    @ViewBuilder private var content: some View {
        switch split.content {
        case .terminal(let client):
            Terminal(client: client, window: window, controller: controller, isActive: isActive,
                     isFocused: tab.focus == split.id, zoom: split.zoom, menuItems: menuItems)
        case .page(let page):
            PageView(page: page)
                .onAppear { page.menuItems = menuItems }
        }
    }
}

extension Split {
    /// What a person can do to a split from its handle, its menu or VoiceOver, each acting on that
    /// split rather than the one with focus: split it right or down, maximize it or restore its tab, and close it.
    enum Action: CaseIterable {
        case splitRight, splitDown, maximize, close

        /// The actions a split in `tab` offers. A tab of one split has nothing to maximize, and closing its split
        /// closes the tab.
        @MainActor static func offered(in tab: Tab) -> [Action] {
            tab.splits.count > 1 ? allCases : [.splitRight, .splitDown, .close]
        }

        @MainActor func title(in tab: Tab) -> String {
            switch self {
            case .splitRight: "Split Right"
            case .splitDown: "Split Down"
            case .maximize: tab.isMaximized ? "Restore Split" : "Maximize Split"
            case .close: "Close Split"
            }
        }

        @MainActor func symbol(in tab: Tab) -> String {
            switch self {
            case .splitRight: Symbol.splitRight
            case .splitDown: Symbol.splitDown
            case .maximize: tab.isMaximized ? Symbol.restore : Symbol.maximize
            case .close: Symbol.close
            }
        }

        /// The axis a split action splits on, or nil for one that doesn't split.
        var axis: SplitTree.Axis? {
            switch self {
            case .splitRight: .horizontal
            case .splitDown: .vertical
            case .maximize, .close: nil
            }
        }

        /// The menu bar's key for the action on the focused split.
        var key: (equivalent: String, modifiers: NSEvent.ModifierFlags) {
            switch self {
            case .splitRight: ("d", .command)
            case .splitDown: ("d", [.command, .shift])
            case .maximize: ("\r", [.command, .shift])
            case .close: ("w", .command)
            }
        }

        /// Does the action to `split`, the selected tab's in its window. A split opens more of its kind, or the other
        /// kind's for `otherKind`, and splitting a maximized split restores the tab and splits it in one motion.
        @MainActor func perform(on split: Split, in tab: Tab, controller: WindowController, otherKind: Bool = false) {
            switch self {
            case .splitRight, .splitDown:
                tab.focus = split.id
                Workspace.shared.split(controller.model, on: self == .splitRight ? .horizontal : .vertical,
                                       otherKind: otherKind)
            case .maximize:
                if !tab.isMaximized { tab.focus = split.id }
                tab.isMaximized.toggle()
            case .close:
                controller.close(split)
            }
        }
    }
}

extension Split {
    /// The menus' items after Split Down that split a split with the other kind: Split Right (Web) and Split Down (Web)
    /// beside a terminal, and Split Right (Terminal) and Split Down (Terminal) beside a page.
    static func otherKinds(besidePage: Bool) -> [(title: String, symbol: String, axis: SplitTree.Axis)] {
        let (kind, symbol) = besidePage ? ("Terminal", Symbol.terminal) : ("Web", Symbol.page)
        return [("Split Right (\(kind))", symbol, .horizontal), ("Split Down (\(kind))", symbol, .vertical)]
    }
}

extension SplitView {
    /// What a right-click in the split and VoiceOver offer after its own items, in three groups: the split commands,
    /// with the other kind's after Split Down, then Maximize Split or Restore Split with Mute Split or Unmute Split,
    /// which the handle leaves out, then Close Split. A tab of one split has nothing to maximize, so its Maximize Split
    /// shows disabled, as the menu bar's does, and VoiceOver leaves it out.
    private func menuItems() -> [NSMenuItem] {
        let (tab, split, controller) = (tab, split, controller)
        let mute = StripControl.Item(split.isMuted ? "Unmute Split" : "Mute Split",
                                     split.isMuted ? Symbol.unmute : Symbol.mute) { Workspace.shared.toggleMute(split) }
        let others = Split.otherKinds(besidePage: split.page != nil).map { other in
            StripControl.Item(other.title, other.symbol) {
                tab.focus = split.id
                Workspace.shared.split(controller.model, on: other.axis, otherKind: true)
            }
        }
        let offered = Split.Action.offered(in: tab)
        return Split.Action.allCases.flatMap { action -> [NSMenuItem] in
            let item = StripControl.Item(action.title(in: tab), action.symbol(in: tab)) {
                action.perform(on: split, in: tab, controller: controller)
            }
            (item.keyEquivalent, item.keyEquivalentModifierMask) = action.key
            item.isEnabled = offered.contains(action)
            switch action {
            case .splitRight, .close: return [item]
            case .splitDown: return [item] + others + [.separator()]
            case .maximize: return [item, mute, .separator()]
            }
        }
    }

    /// A split's terminal, drawn and typed as Settings say. It reads the settings itself, since a view holding them
    /// differs from its last one each time its parent runs, and every split would then run its body on each frame of a
    /// motion. For the same reason it compares by what it shows: the settings update it themselves, and the menu's items
    /// always come from the same split.
    private struct Terminal: View, Equatable {
        let client: TerminalClient
        let window: Window
        let controller: WindowController
        let isActive: Bool
        let isFocused: Bool
        let zoom: Double
        let menuItems: @MainActor () -> [NSMenuItem]
        private var settings = TerminalSettings()
        /// Whether the terminal draws as the focused split, which follows focus a transaction later.
        @State private var looksFocused: Bool?

        nonisolated static func == (a: Self, b: Self) -> Bool {
            a.client === b.client && a.window === b.window && a.controller === b.controller && a.isActive == b.isActive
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
                .environment(\.openURL, OpenURLAction { [window] url in
                    // A Thrush view opens a link on ⌘-click, and ⇧⌘-click sends it to the default browser.
                    let inBrowser = NSApp.currentEvent?.modifierFlags.contains(.shift) == true
                    return Workspace.shared.open(url, from: window, inBrowser: inBrowser) ? .handled : .systemAction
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
