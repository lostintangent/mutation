import AppKit
import SwiftUI

/// A tab pulled out of its strip, or a split by its handle, which the pointer carries as the chip over every window. A
/// drop lands it in the strip under the pointer, beside a split or a stack of splits under it, in a window of its own
/// off every window, or anywhere else back where it was, as Esc does.
@MainActor package final class Move {
    /// Where a drop lands.
    private enum Drop: Equatable {
        /// In the strip of the window with this controller, in the gap it opens.
        case strip(WindowController)
        /// On the edge of a group of splits in the tab the window with this controller shows, a split or a stack,
        /// taking half its space, which is `slab`.
        case edge(WindowController, Set<UUID>, SplitTree.Direction, slab: CGRect)
        /// In a window of its own.
        case window
    }

    let tab: Tab
    /// The split in hand, or nil when it's the whole tab.
    let split: Split?
    /// Whether it has landed or gone back, after which the rest of the drag does nothing.
    private(set) var isDone = false {
        didSet { if isDone, let tracking { NSEvent.removeMonitor(tracking) } }
    }
    /// What carries a tab lifted by its split's handle to the pointer until the button comes up, since the tab's view,
    /// and the press in it, hides as the tab leaves its strip.
    private var tracking: Any?
    private let source: WindowController
    private var drop: Drop?
    /// Where the drag last carried the chip, on the screen.
    private var pointer: CGPoint?
    private let chip = ChipPanel.shared
    /// The app's windows, front to back, as the move began. No drag reorders them, and asking on every move waits on
    /// the window server, which stalls the pointer and every motion while it answers.
    private let windows = NSApp.orderedWindows

    private init(_ tab: Tab, split: Split?, from source: WindowController) {
        self.tab = tab
        self.split = split
        self.source = source
    }

    /// Takes a tab torn off a window's strip in hand, as ``StripMotion/drag(to:)`` says it left the strip.
    convenience init?(_ torn: (tab: Tab, frame: CGRect, scale: Double, grab: CGPoint), from source: WindowController) {
        guard let window = source.window else { return nil }
        self.init(torn.tab, split: nil, from: source)
        chip.pickUp(torn.tab, from: Self.screen(torn.frame, in: window), scale: torn.scale,
                    at: Self.screen(CGRect(origin: torn.grab, size: .zero), in: window).origin)
        NSHapticFeedbackManager.defaultPerformer.perform(.generic, performanceTime: .now)
    }

    /// Takes a window's tab in hand by the handle of its only split. The tab leaves its strip as a tab dragged off it
    /// does, and the chip grows under the pointer as a split's does.
    package convenience init(lifting tab: Tab, from source: WindowController) {
        self.init(tab, split: nil, from: source)
        source.strip.tear(tab)
        chip.pickUp(tab, at: NSEvent.mouseLocation)
        NSHapticFeedbackManager.defaultPerformer.perform(.generic, performanceTime: .now)
        tracking = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDragged, .leftMouseUp]) { [weak self] event in
            MainActor.assumeIsolated {
                guard let self else { return }
                guard event.type == .leftMouseUp else { return self.drag(to: NSEvent.mouseLocation) }
                if source.move === self { source.move = nil }
                self.end()
            }
            return event
        }
    }

    /// Takes a split in hand by its handle.
    package convenience init(_ split: Split, of tab: Tab, from source: WindowController) {
        self.init(tab, split: split, from: source)
        chip.pickUp(tab, split: split, at: NSEvent.mouseLocation)
        let handles = handles
        withAnimation(Motion.animation(Motion.lift)) { handles.held = split.id }
    }

    /// Carries the chip to a point on the screen, and shows what a drop there would do: a gap in the strip under it, a
    /// slab over the edge of a split, or the small window off every window.
    package func drag(to pointer: CGPoint) {
        guard !isDone else { return }
        self.pointer = pointer
        let window = windows.first { $0.isVisible && $0.frame.contains(pointer) }
        chip.move(to: pointer, offWindows: window == nil)
        var next: Drop?
        if let window {
            if let target = window.windowController as? WindowController {
                let point = Self.strip(pointer, in: window)
                if point.y < StripMotion.height {
                    next = .strip(target)
                } else if let (group, edge, slab) = drop(at: point, in: target) {
                    next = .edge(target, group, edge, slab: slab)
                }
            }
        } else {
            next = .window
        }
        leave(for: next)
        switch next {
        case .strip(let target):
            target.strip.openGap(isPinned: split == nil && tab.isPinned,
                                 at: chip.chipFrame.midX - (target.window?.frame.minX ?? 0))
        case .edge(let target, _, _, let slab):
            target.motion(of: target.model.selectedTab).showSlab(split ?? tab.focused, over: slab)
        default:
            break
        }
        drop = next
    }

    /// Lands what's in hand where the pointer let it go.
    package func end() {
        guard !isDone else { return }
        switch drop {
        case .strip(let target) where target === source && split == nil:
            isDone = true
            putBack(at: source.strip.gap?.index)
        case .strip(let target):
            guard let index = target.strip.gap?.index, let gap = target.strip.gapFrame, let window = target.window else {
                return cancel()
            }
            isDone = true
            // The press that carried the drag sent the strip none of it, so it learns where the pointer let go, which
            // keeps the title card off the tab that lands there.
            if let pointer { target.strip.pointerMoved(to: Self.strip(pointer, in: window)) }
            let (tab, split, source, handles, sheet) = (tab, split, source, handles, sheet)
            chip.settle(into: Self.screen(gap, in: window), sliding: true) {
                if let split {
                    handles.held = nil
                    sheet?.carryAway()
                    Workspace.shared.moveToNewTab(split.id, from: tab, in: target.model, at: index)
                } else {
                    Workspace.shared.move(tab, from: source.model, to: target.model, at: index)
                }
                // Either move selects the tab that lands.
                target.strip.sync(width: target.strip.width, landing: target.model.selection)
                window.makeKeyAndOrderFront(nil)
                Self.draw(window)
            }
        case .edge(let target, let group, let edge, _):
            let over = target.model.selectedTab
            guard group.allSatisfy(over.tree.contains) else { return cancel() }
            isDone = true
            chip.fade()
            target.motion(of: over).landSlab()
            if let split {
                // The handle is the chip until now, so letting it go shows nothing new. SwiftUI updates the window
                // once for each animation a change brings, so with none of its own it goes in the move's update.
                handles.held = nil
                sheet?.carryAway()
                Workspace.shared.move(split.id, from: tab, beside: group, at: edge, in: over)
            } else {
                Workspace.shared.move(tab, from: source.model, beside: group, at: edge, in: over)
            }
            if target.window?.isKeyWindow == false { target.window?.makeKeyAndOrderFront(nil) }
        case .window:
            guard let window = source.window else { return cancel() }
            isDone = true
            let (tab, split, source, handles, sheet) = (tab, split, source, handles, sheet)
            chip.open(split == nil ? window.frame.size : splitSize) { frame in
                if let split {
                    handles.held = nil
                    sheet?.carryAway()
                    Workspace.shared.moveToNewWindow(split.id, from: tab, frame: frame)
                    Self.fadeIn(Self.window(holding: split.id))
                } else if source.model.tabs.count > 1 {
                    Workspace.shared.moveToNewWindow(tab, from: source.model, frame: frame)
                    Self.fadeIn(Self.window(holding: tab.focus))
                } else {
                    // A window's only tab takes its window along, which opens where the tab was dropped.
                    if Motion.reducesMotion { window.alphaValue = 0 }
                    window.setFrame(frame, display: false)
                    _ = source.strip.putBack(at: nil)
                    source.strip.settled(tab.id)
                    Self.fadeIn(window)
                }
            }
        case nil:
            cancel()
        }
    }

    /// Puts what's in hand back where it was, as Esc does: a split flies back into its handle, and a
    /// tab into its place in the strip, selected.
    func cancel() {
        guard !isDone else { return }
        isDone = true
        leave(for: nil)
        guard let split else { return putBack(at: nil) }
        let handles = handles
        withAnimation(.spring(Motion.settle.orFade)) { handles.held = nil }
        // The handle the chip flies back into shows a moment, as focus moving to it would.
        handles.flash(split.id)
        guard let handle, let window = source.window else { return chip.hide() }
        chip.settle(into: Self.screen(handle, in: window), sliding: false) {}
    }

    /// Takes away what showed a drop that `next` no longer makes: a gap in another strip, or a slab in another window.
    private func leave(for next: Drop?) {
        switch drop {
        case .strip(let over) where next != drop:
            over.strip.closeGap()
        case .edge(let over, _, _, _):
            if case .edge(over, _, _, _) = next { return }
            over.motion(of: over.model.selectedTab).hideSlab()
        default:
            break
        }
    }

    /// Where a drop at a point in a window's strip would put what's in hand, in the tab the window shows: beside a
    /// group of its splits, on one of its edges, filling the slab. A tab can't drop into itself, nor anything into a
    /// tab whose split is maximized.
    private func drop(at point: CGPoint,
                      in target: WindowController) -> (group: Set<UUID>, edge: SplitTree.Direction, frame: CGRect)? {
        let over = target.model.selectedTab
        guard split != nil || over !== tab, !over.isMaximized, let size = target.motion(of: over).size else { return nil }
        return SplitsView.drop(for: split.map { SplitTree($0.id) } ?? tab.tree, at: point, in: over.tree,
                               bounds: CGRect(origin: .zero, size: size))
    }

    /// Whether the split in hand is its window's float.
    private var floats: Bool { split != nil && source.model.float?.tab === tab }

    /// The handles of the split in hand: its tab's, or the float's.
    private var handles: Handles { floats ? source.floatMotion.handles : source.motion(of: tab).handles }

    /// The float's sheet when the split in hand is its window's float.
    private var sheet: FloatMotion? { floats ? source.floatMotion : nil }

    /// Where the split in hand is in its window: its canvas, or under the float's row.
    private var splitFrame: CGRect? {
        if floats { return source.floatMotion.current.map { FloatMotion.grid(of: $0.frame.target) } }
        return split.flatMap { split in source.motion(of: tab).canvases.first { $0.id == split.id }?.frame.target }
    }

    /// Where the split in hand came from in its window: its handle.
    private var handle: CGRect? {
        if floats { return source.floatMotion.handle }
        guard let frame = splitFrame else { return nil }
        return SplitsView.handle(on: frame)
    }

    /// The size of a window for the split in hand: the split's, with a strip of its own, and never smaller than a
    /// window can be.
    private var splitSize: CGSize {
        let frame = splitFrame.map(SplitsView.belowStrip) ?? .zero
        let least = source.window?.minSize ?? .zero
        return CGSize(width: max(frame.width, least.width),
                      height: max(frame.height + StripMotion.height, least.height))
    }

    private func putBack(at index: Int?) {
        guard let frame = source.strip.putBack(at: index), let window = source.window else { return chip.hide() }
        let (id, strip) = (tab.id, source.strip)
        chip.settle(into: Self.screen(frame, in: window), sliding: true) {
            strip.settled(id)
            Self.draw(window)
        }
    }

    /// The window showing the split `id`.
    private static func window(holding id: UUID) -> NSWindow? {
        let workspace = Workspace.shared
        return workspace.windows.first { $0.tabs.contains { $0.tree.contains(id) } }
            .flatMap { workspace.controller(of: $0)?.window }
    }

    /// With Reduce Motion a window a drop opens fades in where it opens as the small window fades out, rather than
    /// appearing at once. It draws first, so the fade plays over what it shows rather than while it lays out, and the
    /// fade steps the window's alpha itself on the display's frames, since AppKit plays no window animation with
    /// Reduce Motion on.
    private static func fadeIn(_ window: NSWindow?) {
        guard let window, Motion.reducesMotion else { return }
        window.alphaValue = 0
        draw(window)
        CATransaction.flush()
        var alpha = SpringValue(0)
        alpha.move(to: 1, on: Motion.fade(0.15))
        var clock: FrameClock?
        clock = FrameClock { seconds in
            alpha.step(seconds)
            window.alphaValue = alpha.value
            guard !alpha.isMoving else { return true }
            // The clock lets its display go once the fade is done.
            RunLoop.main.perform { MainActor.assumeIsolated { clock?.attach(to: nil); clock = nil } }
            return false
        }
        clock?.attach(to: window.contentView)
        clock?.start()
    }

    /// Lays a window out and draws it now, where the chip lands as a tab, so the tab is there before the chip over its
    /// place goes, however long the window takes to show it.
    private static func draw(_ window: NSWindow) {
        window.contentView?.layoutSubtreeIfNeeded()
        window.displayIfNeeded()
    }

    /// A frame in a window's strip, which runs down from the top of its content, on the screen.
    private static func screen(_ rect: CGRect, in window: NSWindow) -> CGRect {
        let height = window.contentView?.bounds.height ?? window.frame.height
        return window.convertToScreen(CGRect(x: rect.minX, y: height - rect.maxY, width: rect.width,
                                             height: rect.height))
    }

    /// A point on the screen in a window's strip.
    private static func strip(_ point: CGPoint, in window: NSWindow) -> CGPoint {
        let height = window.contentView?.bounds.height ?? window.frame.height
        let local = window.convertPoint(fromScreen: point)
        return CGPoint(x: local.x, y: height - local.y)
    }
}
