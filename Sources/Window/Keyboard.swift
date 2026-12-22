import AppKit
import SwiftUI

/// Moves a window's keyboard between its splits.
///
/// Each split marks its place with a ``Marker``. Focusing a split gives the keyboard straight to the split's own view,
/// its terminal or web page, wherever the splits around it are moving. The focus follows the keyboard back to the split
/// whose view is on top where the keyboard is, so a click, a drop, a shortcut and a reopen all leave the keyboard in the
/// split the tab focuses.
@MainActor final class Keyboard {
    private unowned let controller: WindowController
    private var markers: [UUID: Weak] = [:]
    /// The split the keyboard is on its way to, until it takes it, another focus takes its place or it closes.
    private var pending: UUID?
    private var settling: Task<Void, Never>?
    /// Keys typed while the keyboard is on its way to a split, which reach it once it takes the keyboard.
    private var held: [NSEvent] = []
    private var firstResponder: NSKeyValueObservation?

    private struct Weak { weak var view: NSView? }

    private var model: Window { controller.model }
    private var window: NSWindow? { controller.window }

    init(of controller: WindowController) {
        self.controller = controller
    }

    /// Follows the window's keyboard until the window closes. The window opens with the keyboard on its way to the
    /// selected tab's focus, whichever terminal mounts first.
    func attach(to window: NSWindow?) {
        guard let window else {
            firstResponder = nil
            return cancel()
        }
        pending = model.selectedTab.focus
        firstResponder = window.observe(\.firstResponder) { [weak self] _, _ in
            MainActor.assumeIsolated { self?.follow(onClick: NSApp.currentEvent?.type == .leftMouseDown) }
        }
    }

    // MARK: To a split

    /// Gives the keyboard to a split. A split already in the window, as a shown tab's is, takes it in this update, so
    /// the frame that shows the split draws it with the keyboard. A new split's views are placed by SwiftUI after this
    /// update, and a busy window can take a while to place them, so the keyboard waits for them however long they
    /// take, until another focus takes its place or the split closes. A split that holds the keyboard already keeps it
    /// where it is, in its find field say. The keys typed on the way reach the split once it takes the keyboard.
    func focus(_ split: UUID) {
        if pending != split { held = [] }
        pending = split
        take(split)
        settle()
    }

    /// Finishes the keyboard's way to a split once the update that sent it there, or that placed the split's views,
    /// has landed. The split takes the keyboard and the keys typed for it, or it waits for its views to reach the
    /// window or move, or the focus ends as the split closes.
    private func settle() {
        settling?.cancel()
        settling = Task { @MainActor [controller] in
            await Task.yield()
            guard !Task.isCancelled, let split = pending else { return }
            if hasClosed(split) { return cancel() }
            guard take(split) else { return }
            pending = nil
            releaseKeys()
            controller.palette.prepare()
            controller.overlay.prepareWhenQuiet()
        }
    }

    /// Gives the keyboard to the split a tab focuses in place of `previous`. Once `previous` has closed, as its program
    /// ends say, the keyboard moves on only from that split or the window itself, so the palette, the location field or
    /// another split's find bar keeps it.
    func focus(_ split: UUID, after previous: UUID) {
        if hasClosed(previous), pending == nil, let responder = window?.firstResponder, responder !== window,
           !isIn(previous) { return }
        focus(split)
    }

    /// Gives the keyboard back to the split the selected tab focuses, from a field or a list that's closing. It lets the
    /// keyboard go now, while it fades out, rather than when it leaves the window.
    func returnToSplit() {
        focus(model.selectedTab.focus)
        controller.window?.makeFirstResponder(nil)
    }

    /// Whether a view takes the keyboard for a split that has closed, as a closing split's do until they've moved out
    /// of the window.
    func isClosing(_ view: NSView) -> Bool {
        markers.keys.contains { hasClosed($0) && views(of: $0).contains { $0 === view } }
    }

    private func hasClosed(_ split: UUID) -> Bool {
        !model.tabs.contains { $0.splits[split] != nil }
    }

    /// Gives the keyboard to a split's own view now, its terminal or web page, if it's in the window, and returns
    /// whether the split has it. Of the views that take the keyboard there, it's the largest.
    @discardableResult func take(_ split: UUID) -> Bool {
        if isIn(split) { return true }
        let view = views(of: split).max { $0.bounds.width * $0.bounds.height < $1.bounds.width * $1.bounds.height }
        return view.map { window?.makeFirstResponder($0) == true } ?? false
    }

    /// Stops moving the keyboard to a split and drops the keys typed for it, as the location field opens to take the
    /// keyboard itself.
    func cancel() {
        pending = nil
        settling?.cancel()
        held = []
    }

    // MARK: Keys typed on the way

    /// Holds a key typed while the keyboard is on its way to a split, so what someone types right after ⌘T, ⌘D or
    /// Return in the location field reaches the new split, which SwiftUI hasn't placed yet, rather than the window or
    /// the split they left. The palette's field takes the keys typed right after ⇧⌘P the same way. Shortcuts go on to
    /// the menus. Each key typed on the way sends the keyboard after the split again.
    func holds(_ key: NSEvent) -> Bool {
        guard !key.modifierFlags.contains(.command) else { return false }
        if controller.palette.isOpen, !controller.palette.hasKeyboard {
            held.append(key)
            return true
        }
        guard let split = pending else { return false }
        settle()
        if held.isEmpty, isIn(split) { return false }
        held.append(key)
        return true
    }

    func releaseKeys() {
        let keys = held
        held = []
        for key in keys { NSApp.sendEvent(key) }
    }

    // MARK: Back to the focus

    /// Focuses the split that took the keyboard, unless the keyboard is in the palette, New Tab's list or Settings,
    /// which float over the splits. While the keyboard is on its way to another split, only a click takes it elsewhere,
    /// since AppKit hands it on by itself as views come and go.
    func follow(onClick: Bool) {
        guard !controller.palette.isOpen, controller.strip.list == nil, let view = window?.firstResponder as? NSView,
              let split = split(holding: view)
        else { return }
        if let pending, pending != split {
            guard onClick else { return }
            cancel()
        }
        let tab = model.selectedTab
        if tab.focus != split { tab.focus = split }
    }

    /// The selected tab's split a view lies in, once the view is on top at its middle. Hidden tabs keep their views
    /// in the window, right where the selected tab's might be, and the splits around a new one can be moving over it.
    private func split(holding view: NSView) -> UUID? {
        guard view.window === window else { return nil }
        let frame = view.convert(view.bounds, to: nil)
        guard let top = responder(atMiddleOf: frame),
              top === view || top.isDescendant(of: view) || view.isDescendant(of: top) else { return nil }
        let tab = model.selectedTab
        return ([tab.focus] + tab.tree.splits).first { place(of: $0)?.contains(frame) == true }
    }

    /// The view that takes the keyboard in the middle of the part of a frame below the strip, which the window's top
    /// holds.
    private func responder(atMiddleOf frame: CGRect) -> NSView? {
        guard let content = controller.content else { return nil }
        let top = min(frame.maxY, content.frame.maxY - StripMotion.height)
        guard top > frame.minY else { return nil }
        let point = CGPoint(x: frame.midX, y: (frame.minY + top) / 2)
        var view = content.hitTest(content.superview?.convert(point, from: nil) ?? point)
        while let candidate = view, !candidate.acceptsFirstResponder { view = candidate.superview }
        return view === content || view === content.hosting ? nil : view
    }

    // MARK: A split's views

    /// Whether the keyboard is in a split, which a new terminal can take for itself as it lands. It asks the split's
    /// own views, since a hit test through the window's SwiftUI views costs the frame that adds a split half a
    /// millisecond.
    private func isIn(_ split: UUID) -> Bool {
        guard let responder = window?.firstResponder as? NSView else { return false }
        return views(of: split).contains { $0 === responder }
    }

    /// The views that take the keyboard in a split's frame, of those nearest the split's marker, such as its terminal
    /// and its find field. A view counts by the frame SwiftUI gives the view it lies in, since a terminal keeps its own
    /// size while it's hidden and takes its split's as it shows. Each tab keeps its views in a container of its own, so
    /// a hidden tab's split in the same place never answers, and a closing split's view lies outside the frames of the
    /// splits taking its space until they've grown over it.
    private func views(of split: UUID) -> [NSView] {
        guard let place = place(of: split), let content = controller.content else { return [] }
        func keyboards(in view: NSView) -> [NSView] {
            guard !view.isHidden else { return [] }
            return (view.acceptsFirstResponder ? [view] : []) + view.subviews.flatMap(keyboards)
        }
        var container = markers[split]?.view?.superview
        while let view = container, view !== content, view !== content.hosting {
            let views = view.subviews.filter { place.contains($0.convert($0.bounds, to: nil)) }.flatMap(keyboards)
            if !views.isEmpty { return views }
            container = view.superview
        }
        return []
    }

    /// Where a split's marker is in the window, with a point around it for rounding.
    private func place(of split: UUID) -> CGRect? {
        guard let marker = markers[split]?.view, marker.window === window else { return nil }
        return marker.convert(marker.bounds, to: nil).insetBy(dx: -1, dy: -1)
    }

    /// A view behind a split that marks where it is in the window.
    struct Marker: NSViewRepresentable {
        let controller: WindowController
        let split: UUID

        func makeNSView(context: Context) -> NSView { Probe(controller: controller, split: split) }
        func updateNSView(_ view: NSView, context: Context) {}

        private final class Probe: NSView {
            let controller: WindowController
            let split: UUID
            init(controller: WindowController, split: UUID) {
                self.controller = controller
                self.split = split
                super.init(frame: .zero)
            }
            required init?(coder: NSCoder) { nil }
            override func viewDidMoveToWindow() {
                super.viewDidMoveToWindow()
                if window != nil { controller.keyboard.mark(split, with: self) } else { moved() }
            }
            override func setFrameSize(_ size: NSSize) {
                super.setFrameSize(size)
                moved()
            }
            override func hitTest(_ point: NSPoint) -> NSView? { nil }

            /// Settles the keyboard's way to the split once its marker has moved, or left the window as the split
            /// closes.
            private func moved() { controller.keyboard.settle(for: split) }
        }
    }

    private func mark(_ split: UUID, with view: NSView) {
        markers = markers.filter { $0.value.view != nil }
        markers[split] = Weak(view: view)
        if pending == split { focus(split) }
        controller.overlay.watchSize(of: split)
    }

    private func settle(for split: UUID) {
        if pending == split { settle() }
    }
}
