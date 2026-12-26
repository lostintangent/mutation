import AppKit
import SwiftUI

/// Moves a window's keyboard between its splits and its float.
///
/// Each split's view takes the keyboard for its split and says when it has it, through SwiftUI's focus, which finds the
/// split's own view, its terminal or web page, wherever the splits around it are moving. The focus follows the keyboard
/// back to the split it's in, so a click, a drop, a shortcut and a reopen all leave the keyboard in the split the tab
/// focuses.
@MainActor final class Keyboard {
    private unowned let controller: WindowController
    /// The split the keyboard is on its way to, until it takes it, another focus takes its place or it closes. The
    /// window opens with the keyboard on its way to the selected tab's focus, whichever terminal mounts first, unless
    /// the palette or the location field opens before that.
    private(set) lazy var pending: UUID? = model.selectedTab.focus
    /// The split the keyboard is in, whether its own view has it or a field of its own, such as its find bar's.
    private(set) var holder: UUID?
    /// Whether a press is on its way to a view, which might take the keyboard.
    private var isPressed = false
    private var settling: Task<Void, Never>?
    /// Keys typed while the keyboard is on its way to a split, which reach it once it takes the keyboard.
    private var held: [NSEvent] = []
    /// What each split in the window takes the keyboard through. SwiftUI gives it the keyboard at its next update.
    private var takers: [UUID: FocusState<Bool>.Binding] = [:]

    private var model: Window { controller.model }

    init(of controller: WindowController) {
        self.controller = controller
    }

    // MARK: To a split

    /// Gives the keyboard to a split. A split already in the window, as a shown tab's is, takes it as the window lays
    /// out this update, so the frame that shows the split draws it with the keyboard. A new split's views are placed by
    /// SwiftUI after this update, and a busy window can take a while to place them, so the keyboard waits for them
    /// however long they take, until another focus takes its place or the split closes. A split that holds the keyboard
    /// already keeps it where it is, in its find field say. The keys typed on the way reach the split once it takes the
    /// keyboard.
    func focus(_ split: UUID) {
        if pending != split { held = [] }
        pending = split
        isPressed = false
        ask()
    }

    /// Gives the keyboard to the split a tab focuses in place of `previous`. Once `previous` has closed, as its program
    /// ends say, the keyboard moves on only from that split or the window itself, so the palette, the location field or
    /// another split's find bar keeps it.
    func focus(_ split: UUID, after previous: UUID) {
        if hasClosed(previous), pending == nil, let window = controller.window, window.firstResponder !== window,
           holder != previous { return }
        focus(split)
    }

    /// Gives the keyboard back to the split that takes keys, the float or the split the selected tab focuses, from a
    /// field or a list that's closing. It lets the keyboard go now, while it fades out, rather than when it leaves the
    /// window.
    func returnToSplit() {
        focus(model.focused.id)
        controller.window?.makeFirstResponder(nil)
    }

    /// Gives the keyboard back to the view in a split that the palette took it from, its find field say. SwiftUI says
    /// nothing of a split that lost the keyboard and has it back by the window's next update.
    func giveBack(to view: NSView, in split: UUID?) {
        controller.window?.makeFirstResponder(view)
        holder = split
    }

    /// Asks the split that is getting the keyboard to take it.
    private func ask() {
        guard let pending, !isPressed else { return }
        if holder == pending { return settle() }
        // A split that lost the keyboard since the window's last update still reads as having it, and asking for what it
        // has does nothing. So it gives the keyboard up first, and asks again once it has.
        guard let taker = takers[pending] else { return }
        taker.wrappedValue = !taker.wrappedValue
    }

    /// Whether a split has closed, though its view may still be on its way out of the window.
    private func hasClosed(_ split: UUID) -> Bool {
        !model.tabs.contains { $0.splits[split] != nil } && model.float?.split.id != split
    }

    /// Stops moving the keyboard to a split and drops the keys typed for it, as something else, such as the location
    /// field, takes the keyboard.
    func cancel() {
        holder = nil
        pending = nil
        settling?.cancel()
        held = []
    }

    /// Lets the split have the keys typed for it once the update that gave it the keyboard has landed.
    private func settle() {
        settling?.cancel()
        settling = Task { @MainActor [controller] in
            await Task.yield()
            guard !Task.isCancelled, let pending, pending == holder else { return }
            self.pending = nil
            releaseKeys()
            controller.palette.prepare()
            controller.overlay.prepareWhenQuiet()
        }
    }

    // MARK: Keys typed on the way

    /// Holds a key typed while the keyboard is on its way to a split, so what someone types right after ⌘T, ⌘D or
    /// Return in the location field reaches the new split, which SwiftUI hasn't placed yet, rather than the window or
    /// the split they left. The palette's field takes the keys typed right after ⇧⌘P the same way. Shortcuts go on to
    /// the menus. Each key typed on the way sends the keyboard after the split again.
    func holds(_ key: NSEvent) -> Bool {
        guard !key.modifierFlags.contains(.command) else { return false }
        // The window's update sends the keyboard after a tab or split just focused, so a key typed ahead of it, as one
        // queued behind ⌘T on a busy Mac is, lets it land first.
        controller.window?.layoutIfNeeded()
        if controller.palette.isOpen, !controller.palette.hasKeyboard {
            held.append(key)
            return true
        }
        guard let pending, !hasClosed(pending) else { return false }
        ask()
        if held.isEmpty, holder == pending { return false }
        held.append(key)
        return true
    }

    func releaseKeys() {
        let keys = held
        held = []
        for key in keys { NSApp.sendEvent(key) }
    }

    // MARK: From a split

    /// Notes a press, which can take the keyboard anywhere. SwiftUI moves the keyboard at the window's next update, so
    /// what it was asked before the press lands first, and what's asked during it waits until the press has landed.
    func pressed() {
        controller.window?.layoutIfNeeded()
        isPressed = true
        Task {
            controller.window?.layoutIfNeeded()
            isPressed = false
            ask()
        }
    }

    /// Focuses the split that took the keyboard, the float or a split of the selected tab, unless the keyboard is in
    /// the palette, New Tab's list or Settings, which float over the splits. While the keyboard is on its way to another
    /// split, only a press takes it elsewhere, since AppKit hands it on by itself as views come and go.
    fileprivate func moved(to split: UUID) {
        if isPressed, pending != split { cancel() }
        holder = split
        if pending != nil { return ask() }
        guard !controller.palette.isOpen, controller.strip.list == nil else { return }
        if let float = model.float, float.split.id == split {
            if !float.hasKeyboard { float.hasKeyboard = true }
            return
        }
        let tab = model.selectedTab
        guard tab.splits[split] != nil else { return }
        if model.float?.hasKeyboard == true { model.float?.hasKeyboard = false }
        if tab.focus != split { tab.focus = split }
    }

    fileprivate func left(_ split: UUID) {
        if holder == split { holder = nil }
        if pending == split { ask() }
    }

    /// Takes the keyboard for a split when the window sends it there, and says when the split has it.
    struct Taker: ViewModifier {
        let split: Split
        let controller: WindowController
        @FocusState private var hasKeyboard: Bool

        func body(content: Content) -> some View {
            content
                .focused($hasKeyboard)
                .onChange(of: hasKeyboard) { _, hasKeyboard in
                    if hasKeyboard { controller.keyboard.moved(to: split.id) } else { controller.keyboard.left(split.id) }
                }
                .onDisappear {
                    controller.keyboard.left(split.id)
                    // A split that moved to another tab has its place there already.
                    if controller.keyboard.hasClosed(split.id) { controller.keyboard.takers[split.id] = nil }
                }
                // The split's own view joins the window after this, in the same update, and SwiftUI drops a request for a
                // view that isn't there yet, so a new split asks once the update has landed.
                .onAppear {
                    controller.keyboard.takers[split.id] = $hasKeyboard
                    Task { if controller.keyboard.pending == split.id { controller.keyboard.ask() } }
                }
        }
    }
}
