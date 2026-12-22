import AppKit
import SwiftUI

/// The AppKit view over the strip that takes the pointer: hover, a press on a tab or its close or sound button, dragging
/// a tab, its menu, scrolling the tabs, New Tab and the corner's capsule and their tooltips, and dragging or zooming the
/// window from the empty row. A tab's tooltip is its title card. What the selected tab offers at the trailing end takes
/// its own clicks.
struct StripControl: NSViewRepresentable {
    let controller: WindowController

    func makeNSView(context: Context) -> Control { Control(controller) }
    func updateNSView(_ view: Control, context: Context) {}

    final class Control: NSView, NSViewToolTipOwner {
        private let controller: WindowController
        var model: Window { controller.model }
        var motion: StripMotion { controller.strip }
        /// What the press under way is on.
        private var press: Press?
        /// The tooltips by where they are: one on each of the strip's buttons, and one where each tab's sound button
        /// would be, which says nothing until the button shows.
        private var tips: [CGRect: NSView.ToolTipTag] = [:]
        /// What VoiceOver finds over the tabs' capsule.
        private lazy var group = TabGroup(in: self)

        private enum Press {
            /// One of the strip's buttons, which acts if the press ends on it.
            case button(StripMotion.Button)
            /// A tab's close button, which closes the tab if the press ends on it.
            case close(UUID)
            /// A tab's sound button, which mutes or unmutes the tab if the press ends on it, and where the press was,
            /// which picks the tab up once it travels.
            case sound(UUID, CGPoint)
            /// A tab, which a drag moves.
            case tab
            /// The empty row, which moves the window, and where the pointer and the window were.
            case row(mouse: CGPoint, origin: CGPoint, isOffered: Bool)
        }

        init(_ controller: WindowController) {
            self.controller = controller
            super.init(frame: .zero)
            motion.onLayout = { [weak self] in self?.updateToolTips() }
            // AppKit keeps a visible-rect area sized with the view, and keeps each tooltip as an area of its own, so
            // this one is added once and the areas are never cleared.
            addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseMoved, .mouseEnteredAndExited, .activeAlways,
                                                                  .inVisibleRect], owner: self))
            addSubview(group)
            // The window lays the strip out before SwiftUI makes this view, so its tooltips start from that layout.
            updateToolTips()
        }

        required init?(coder: NSCoder) { nil }

        override var isFlipped: Bool { true }
        override var acceptsFirstResponder: Bool { false }
        override var mouseDownCanMoveWindow: Bool { false }
        override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            motion.attach(to: self)
        }

        override func hitTest(_ point: NSPoint) -> NSView? {
            let local = convert(point, from: superview)
            guard bounds.contains(local), !motion.trailingFrame.contains(local) else { return nil }
            // The title field of a tab being renamed takes its own clicks.
            if let slot = model.renaming.flatMap(motion.slot), motion.frame(of: slot).contains(local) { return nil }
            return self
        }

        private func location(_ event: NSEvent) -> CGPoint { convert(event.locationInWindow, from: nil) }

        override func mouseEntered(with event: NSEvent) { motion.pointerMoved(to: location(event)) }
        override func mouseMoved(with event: NSEvent) { motion.pointerMoved(to: location(event)) }
        override func mouseExited(with event: NSEvent) { motion.pointerMoved(to: nil) }

        override func mouseDown(with event: NSEvent) {
            press = nil
            let point = location(event)
            motion.pointerMoved(to: point)
            motion.card.dismiss()
            if let button = motion.button(at: point) {
                // The chevron opens New Tab's list as it's pressed, as a menu's button does, and so does a
                // Control-click on New Tab, as a secondary click does.
                if button == .newTabList || button == .newTab && event.modifierFlags.contains(.control) {
                    motion.list = .newTab
                } else {
                    press = .button(button)
                }
                return
            }
            // A click away from a tab being renamed keeps its title, and gives the keyboard back to the split.
            if model.renaming != nil { controller.keyboard.returnToSplit() }
            if let slot = motion.slot(at: point) {
                // A click on a tab's close button or its sound button doesn't select the tab first.
                if motion.hover == slot.id, motion.canClose(slot), motion.closeFrame(of: slot).contains(point) {
                    press = .close(slot.id)
                } else if motion.hasSoundButton(slot), motion.soundFrame(of: slot).contains(point) {
                    press = .sound(slot.id, point)
                } else if event.clickCount == 2, !slot.isPinned, model.selection == slot.id {
                    // A double-click on the selected tab's title renames the tab.
                    model.renaming = slot.id
                } else {
                    press = .tab
                    motion.press(slot, at: point)
                }
                return
            }
            guard !motion.capsuleFrame.contains(point), let window else { return }
            if event.clickCount == 2 {
                switch UserDefaults.standard.string(forKey: "AppleActionOnDoubleClick") {
                case "Minimize": window.performMiniaturize(nil)
                case "None": break
                default: window.performZoom(nil)
                }
            } else {
                press = .row(mouse: NSEvent.mouseLocation, origin: window.frame.origin, isOffered: false)
            }
        }

        override func scrollWheel(with event: NSEvent) {
            guard motion.capsuleFrame.contains(location(event)) else { return super.scrollWheel(with: event) }
            // Down and right both go toward the last tab, and a mouse's wheel turns by lines of 10 points, as a scroll
            // view's do.
            let across = abs(event.scrollingDeltaX) > abs(event.scrollingDeltaY)
            let delta = -(across ? event.scrollingDeltaX : event.scrollingDeltaY)
            motion.scroll(by: event.hasPreciseScrollingDeltas ? delta : delta * 10)
        }

        override func mouseDragged(with event: NSEvent) {
            switch press {
            case .tab:
                dragTab(event)
            case .sound(let id, let start):
                let point = location(event)
                guard hypot(point.x - start.x, point.y - start.y) >= StripMotion.liftDistance,
                      let slot = motion.slot(id) else { return }
                press = .tab
                motion.press(slot, at: start)
                dragTab(event)
            case .row(let mouse, let origin, let isOffered):
                dragWindow(event, from: mouse, origin, isOffered: isOffered)
            case .button, .close, nil:
                break
            }
        }

        /// Moves the pressed tab along the strip, or once it has left, over every window.
        private func dragTab(_ event: NSEvent) {
            if controller.move == nil {
                controller.move = motion.drag(to: location(event)).flatMap { Move($0, from: controller) }
            }
            controller.move?.drag(to: NSEvent.mouseLocation)
        }

        /// Moves the window by its empty row. On some Macs the window server takes a drag it's handed from a drag event,
        /// and on others it declines at once, so the strip offers it the drag, and moves the window itself if it's
        /// declined.
        private func dragWindow(_ event: NSEvent, from start: CGPoint, _ origin: CGPoint, isOffered: Bool) {
            guard let window else { return }
            if !isOffered {
                press = .row(mouse: start, origin: origin, isOffered: true)
                window.performDrag(with: event)
                // Once the window server has moved the window, the drag is over.
                guard window.frame.origin == origin else { return press = nil }
            }
            // The window follows the pointer, and its top stays below the menu bar of the screen the pointer is on.
            let mouse = NSEvent.mouseLocation
            let frame = CGRect(origin: CGPoint(x: origin.x + mouse.x - start.x, y: origin.y + mouse.y - start.y),
                               size: window.frame.size)
            let screen = NSScreen.screens.first { $0.frame.contains(mouse) } ?? window.screen
            window.setFrameOrigin(window.constrainFrameRect(frame, to: screen).origin)
        }

        override func mouseUp(with event: NSEvent) {
            defer { press = nil }
            let point = location(event)
            switch press {
            case .button(let button):
                guard motion.button(at: point) == button else { return }
                switch button {
                case .newTab, .newTabList: Workspace.shared.newTab(in: model)
                case .palette: controller.palette.toggle()
                case .settings: controller.toggleSettings(selectingFirst: false)
                }
            case .close(let id):
                guard let slot = motion.slot(id), motion.closeFrame(of: slot).contains(point) else { return }
                motion.keepWidths()
                close(slot.tab)
            case .sound(let id, _):
                guard let slot = motion.slot(id), motion.hasSoundButton(slot),
                      motion.soundFrame(of: slot).contains(point) else { return }
                Workspace.shared.toggleMute(slot.tab)
            case .tab:
                if let move = controller.move {
                    controller.move = nil
                    move.end()
                } else if motion.endPress() {
                    Workspace.shared.save()
                }
            case .row, nil:
                break
            }
        }

        // MARK: Menu and tooltips

        /// A secondary click on New Tab opens its list, as its chevron does.
        override func rightMouseDown(with event: NSEvent) {
            guard motion.button(at: location(event))?.list == .newTab else { return super.rightMouseDown(with: event) }
            motion.list = .newTab
        }

        override func menu(for event: NSEvent) -> NSMenu? {
            let point = location(event)
            guard let slot = motion.slot(at: point) else { return nil }
            return menu(for: slot.tab)
        }

        func menu(for tab: Tab) -> NSMenu {
            let workspace = Workspace.shared
            let model = model, controller = controller
            let menu = NSMenu()
            menu.addItem(MenuItem("New Tab After", Symbol.newTab) { workspace.newTab(in: model, after: tab) })
            let move = MenuItem("Move Tab to New Window", Symbol.moveToNewWindow) { workspace.moveToNewWindow(tab, from: model) }
            move.isEnabled = model.tabs.count > 1
            menu.addItem(move)
            menu.addItem(.separator())
            menu.addItem(MenuItem("Split Right", Symbol.splitRight) {
                model.selection = tab.id
                workspace.split(model, on: .horizontal)
            })
            menu.addItem(MenuItem("Split Down", Symbol.splitDown) {
                model.selection = tab.id
                workspace.split(model, on: .vertical)
            })
            let other = tab.focused.kind.other
            for item in other.splits {
                menu.addItem(MenuItem(item.title, item.symbol) {
                    model.selection = tab.id
                    workspace.split(model, on: item.axis, opening: other)
                })
            }
            menu.addItem(.separator())
            // A pinned tab shows no title to rename.
            if !tab.isPinned {
                menu.addItem(MenuItem("Rename Tab", Symbol.renameTab) {
                    model.selection = tab.id
                    model.renaming = tab.id
                })
            }
            menu.addItem(MenuItem(tab.isPinned ? "Unpin Tab" : "Pin Tab", tab.isPinned ? Symbol.unpin : Symbol.pin) {
                workspace.pin(tab, in: model)
            })
            menu.addItem(MenuItem(tab.isMuted ? "Unmute Tab" : "Mute Tab", tab.isMuted ? Symbol.unmute : Symbol.mute) {
                workspace.toggleMute(tab)
            })
            let colors = NSMenu()
            let project = MenuItem("Project") { workspace.color(tab, nil) }
            project.state = tab.color == nil ? .on : .off
            colors.addItem(project)
            colors.addItem(.separator())
            let scheme: ColorScheme = effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua ? .dark : .light
            for tint in Tint.allCases {
                let item = MenuItem(tint.name) { workspace.color(tab, tint) }
                item.image = Self.swatch(NSColor(tint.color(scheme)))
                item.state = tab.color == tint ? .on : .off
                colors.addItem(item)
            }
            let color = NSMenuItem(title: "Tab Color", action: nil, keyEquivalent: "")
            color.image = Symbol.image(Symbol.tabColor)
            color.submenu = colors
            menu.addItem(color)
            if let location = tab.focused.location {
                let isFavorite = workspace.isFavorite(location.url)
                menu.addItem(MenuItem(isFavorite ? "Remove from Favorites" : "Add to Favorites",
                                  isFavorite ? Symbol.unfavorite : Symbol.favorite) {
                    workspace.toggleFavorite(location)
                })
            }
            menu.addItem(.separator())
            let close = MenuItem("Close Tab", Symbol.close) { [weak self] in self?.close(tab) }
            close.isEnabled = model.tabs.count > 1
            menu.addItem(close)
            let closing = model.tabs.filter { $0.id != tab.id && !$0.isPinned }
            // Close Tab's symbol stands for both.
            let others = MenuItem("Close Other Tabs") {
                let title = closing.count == 1 ? WindowController.closing(closing[0].shownTitle) : "Close \(closing.count) tabs?"
                controller.close(closing.flatMap(\.orderedSplits), titled: title) {
                    // The tab may have closed on its own while the sheet asked.
                    if model.tabs.contains(where: { $0 === tab }) { workspace.closeOthers(tab, in: model) }
                }
            }
            others.isEnabled = !closing.isEmpty
            menu.addItem(others)
            return menu
        }

        /// Closes a tab, once its window has asked when a program in it is running.
        func close(_ tab: Tab) {
            controller.close(tab.orderedSplits, titled: WindowController.closing(tab.shownTitle)) { [model] in
                Workspace.shared.close(tab, in: model)
            }
        }

        private static func swatch(_ color: NSColor) -> NSImage {
            NSImage(size: CGSize(width: 12, height: 12), flipped: false) { rect in
                color.setFill()
                NSBezierPath(ovalIn: rect.insetBy(dx: 1, dy: 1)).fill()
                return true
            }
        }

        private func updateToolTips() {
            let visible = motion.capsuleFrame
            if group.frame != visible { group.frame = visible }
            let sounds = motion.live.filter { !$0.isPinned }.map { motion.soundFrame(of: $0).intersection(visible) }
            let frames = Set(sounds.filter { !$0.isEmpty } + StripMotion.Button.allCases.map { motion.frame(of: $0) })
            // Only what moved is added again, so a resize that leaves every tab in place moves only the corner's.
            for (frame, tag) in tips where !frames.contains(frame) {
                removeToolTip(tag)
                tips[frame] = nil
            }
            for frame in frames where tips[frame] == nil { tips[frame] = addToolTip(frame, owner: self, userData: nil) }
        }

        func view(_ view: NSView, stringForToolTip tag: NSView.ToolTipTag, point: NSPoint,
                  userData: UnsafeMutableRawPointer?) -> String {
            if let button = motion.button(at: point) { return button.help }
            // An empty tooltip shows nothing.
            guard let slot = motion.slot(at: point), motion.hasSoundButton(slot),
                  motion.soundFrame(of: slot).contains(point) else { return "" }
            return slot.tab.isMuted ? "Unmute Tab" : "Mute Tab"
        }
    }
}
