import AppKit
import SwiftUI

/// The AppKit view over the strip that takes the pointer: hover, a press on a tab or its close or sound button, dragging
/// a tab, its menu, scrolling the tabs, New Tab and the corner's capsule and their tooltips, and dragging or zooming the
/// window from the empty row. A tab's tooltip is its title card. What the selected tab offers at the trailing end takes
/// its own clicks.
struct StripControl: NSViewRepresentable {
    let window: Window
    let motion: StripMotion

    func makeNSView(context: Context) -> Control { Control(window: window, motion: motion) }
    func updateNSView(_ view: Control, context: Context) {}

    final class Control: NSView, NSViewToolTipOwner {
        let model: Window
        let motion: StripMotion
        /// What the press under way is on.
        private var press: Press?
        /// The tooltips by where they are: one on each of the strip's buttons, and one where each tab's sound button
        /// would be, which says nothing until the button shows.
        private var tips: [CGRect: NSView.ToolTipTag] = [:]
        /// What accessibility finds over the tabs' capsule.
        fileprivate lazy var group = TabGroup(self)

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

        init(window: Window, motion: StripMotion) {
            model = window
            self.motion = motion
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
            motion.dismissCard()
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
            if model.renaming != nil { Workspace.shared.controller(of: model)?.keyboard.returnToSplit() }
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
            guard let controller = Workspace.shared.controller(of: model) else { return }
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
            let controller = Workspace.shared.controller(of: model)
            switch press {
            case .button(let button):
                guard motion.button(at: point) == button else { return }
                switch button {
                case .newTab, .newTabList: Workspace.shared.newTab(in: model)
                case .palette: controller?.palette.toggle()
                case .settings: controller?.toggleSettings(selectingFirst: false)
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
                if let move = controller?.move {
                    controller?.move = nil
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

        private func menu(for tab: Tab) -> NSMenu {
            let workspace = Workspace.shared
            let model = model
            let menu = NSMenu()
            menu.addItem(Item("New Tab After", Symbol.newTab) { workspace.newTab(in: model, after: tab) })
            let move = Item("Move Tab to New Window", Symbol.moveToNewWindow) { workspace.moveToNewWindow(tab, from: model) }
            move.isEnabled = model.tabs.count > 1
            menu.addItem(move)
            menu.addItem(.separator())
            menu.addItem(Item("Split Right", Symbol.splitRight) {
                model.selection = tab.id
                workspace.split(model, on: .horizontal)
            })
            menu.addItem(Item("Split Down", Symbol.splitDown) {
                model.selection = tab.id
                workspace.split(model, on: .vertical)
            })
            let other = tab.focused.kind.other
            for item in other.splits {
                menu.addItem(Item(item.title, item.symbol) {
                    model.selection = tab.id
                    workspace.split(model, on: item.axis, opening: other)
                })
            }
            menu.addItem(.separator())
            // A pinned tab shows no title to rename.
            if !tab.isPinned {
                menu.addItem(Item("Rename Tab", Symbol.renameTab) {
                    model.selection = tab.id
                    model.renaming = tab.id
                })
            }
            menu.addItem(Item(tab.isPinned ? "Unpin Tab" : "Pin Tab", tab.isPinned ? Symbol.unpin : Symbol.pin) {
                workspace.pin(tab, in: model)
            })
            menu.addItem(Item(tab.isMuted ? "Unmute Tab" : "Mute Tab", tab.isMuted ? Symbol.unmute : Symbol.mute) {
                workspace.toggleMute(tab)
            })
            let colors = NSMenu()
            let project = Item("Project") { workspace.color(tab, nil) }
            project.state = tab.color == nil ? .on : .off
            colors.addItem(project)
            colors.addItem(.separator())
            let scheme: ColorScheme = effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua ? .dark : .light
            for tint in Tint.allCases {
                let item = Item(tint.name) { workspace.color(tab, tint) }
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
                menu.addItem(Item(isFavorite ? "Remove from Favorites" : "Add to Favorites",
                                  isFavorite ? Symbol.unfavorite : Symbol.favorite) {
                    workspace.toggleFavorite(location)
                })
            }
            menu.addItem(.separator())
            let close = Item("Close Tab", Symbol.close) { [weak self] in self?.close(tab) }
            close.isEnabled = model.tabs.count > 1
            menu.addItem(close)
            let closing = model.tabs.filter { $0.id != tab.id && !$0.isPinned }
            // Close Tab's symbol stands for both.
            let others = Item("Close Other Tabs") {
                let title = closing.count == 1 ? WindowController.closing(closing[0].shownTitle) : "Close \(closing.count) tabs?"
                workspace.controller(of: model)?.close(closing.flatMap(\.orderedSplits), titled: title) {
                    // The tab may have closed on its own while the sheet asked.
                    if model.tabs.contains(where: { $0 === tab }) { workspace.closeOthers(tab, in: model) }
                }
            }
            others.isEnabled = !closing.isEmpty
            menu.addItem(others)
            return menu
        }

        /// Closes a tab, once its window has asked when a program in it is running.
        private func close(_ tab: Tab) {
            let workspace = Workspace.shared
            workspace.controller(of: model)?.close(tab.orderedSplits, titled: WindowController.closing(tab.shownTitle)) {
                workspace.close(tab, in: self.model)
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

        // MARK: Accessibility

        // SwiftUI draws the tabs, but this view takes their clicks, so a view of its own over the tabs' capsule is what
        // VoiceOver and Full Keyboard Access find there: a tab group whose tabs sit where the strip draws them, as
        // AppKit's own tab bars do. SwiftUI's modifiers can give a view a selected button's traits, but not a tab
        // group's tabs. This view isn't an element itself, so past the capsule they find New Tab and the corner's
        // buttons under it.

        /// Each tab's element, kept by tab, so VoiceOver stays on a tab as the strip changes around it.
        private var elements: [UUID: TabElement] = [:]

        /// The tab group, over the tabs' capsule.
        final class TabGroup: NSView {
            fileprivate unowned let control: Control

            init(_ control: Control) {
                self.control = control
                super.init(frame: .zero)
            }

            required init?(coder: NSCoder) { nil }

            /// The control under it takes the clicks.
            override func hitTest(_ point: NSPoint) -> NSView? { nil }
            override func isAccessibilityElement() -> Bool { true }
            override func accessibilityRole() -> NSAccessibility.Role? { .tabGroup }
            override func accessibilityLabel() -> String? { "Tabs" }
            override func accessibilityChildren() -> [Any]? { control.tabElements() }
            override func accessibilityTabs() -> [Any]? { control.tabElements() }

            override func accessibilityHitTest(_ point: NSPoint) -> Any? {
                // AppKit hit-tests on the main thread and keeps the element there.
                nonisolated(unsafe) var element: Any?
                MainActor.assumeIsolated { element = self.control.element(at: point) ?? self }
                return element
            }
        }

        /// The tab, or its close or sound button, at a point on the screen, or nil between tabs.
        private func element(at point: NSPoint) -> Any? {
            guard let window else { return nil }
            let local = convert(window.convertPoint(fromScreen: point), from: nil)
            guard let slot = motion.slot(at: local), let element = tabElements().first(where: { $0.id == slot.id }) else {
                return nil
            }
            if motion.canClose(slot), motion.closeFrame(of: slot).contains(local) { return element.closeButton }
            if motion.hasSoundButton(slot), motion.soundFrame(of: slot).contains(local) { return element.soundButton }
            return element
        }

        private func tabElements() -> [TabElement] {
            let slots = motion.live
            elements = Dictionary(uniqueKeysWithValues: slots.map { slot in
                (slot.id, elements[slot.id] ?? TabElement(self, slot.id, in: group))
            })
            return slots.compactMap { elements[$0.id] }
        }

        private func screenFrame(_ rect: CGRect) -> NSRect {
            window?.convertToScreen(convert(rect, to: nil)) ?? .zero
        }

        /// A tab's title, then what its icon shows and whether a split fills it, as VoiceOver reads them.
        private static func label(of tab: Tab) -> String {
            var words = [tab.shownTitle]
            if let progress = tab.focused.client?.progress {
                switch progress.state {
                case .normal: words.append("\(progress.percent)%")
                case .error: words += ["\(progress.percent)%", "Failed"]
                case .paused: words += ["\(progress.percent)%", "Paused"]
                case .indeterminate: words.append("In progress")
                }
            } else if let mark = tab.mark {
                words.append(mark.name)
            } else if tab.hasUnseenOutput {
                words.append("Activity")
            }
            if tab.isMaximized { words.append("Maximized") }
            return words.joined(separator: ", ")
        }

        /// Reads a tab on the main actor, where AppKit asks its elements, or gives nil once it's closing or gone.
        nonisolated fileprivate func read<T: Sendable>(_ id: UUID, _ body: @MainActor (Control, StripMotion.Slot) -> T?) -> T? {
            MainActor.assumeIsolated {
                motion.slot(id).flatMap { body(self, $0) }
            }
        }

        /// A tab as VoiceOver and Full Keyboard Access find it: a tab button named by its title, selected or not, that a
        /// press selects, with the menu a right-click shows, the place its title card names as its help, and its close
        /// and sound buttons where the strip shows them.
        final class TabElement: NSAccessibilityElement {
            private unowned let control: Control
            fileprivate let id: UUID
            fileprivate let closeButton: ButtonElement
            fileprivate let soundButton: ButtonElement

            init(_ control: Control, _ id: UUID, in group: TabGroup) {
                self.control = control
                self.id = id
                closeButton = ButtonElement(control, id, kind: .close)
                soundButton = ButtonElement(control, id, kind: .sound)
                super.init()
                setAccessibilityParent(group)
                closeButton.setAccessibilityParent(self)
                soundButton.setAccessibilityParent(self)
            }

            override func isAccessibilityElement() -> Bool { true }
            override func isAccessibilityEnabled() -> Bool { true }
            override func accessibilityRole() -> NSAccessibility.Role? { .radioButton }
            override func accessibilitySubrole() -> NSAccessibility.Subrole? { .tabButtonSubrole }
            override func accessibilityLabel() -> String? { control.read(id) { Control.label(of: $1.tab) } }
            override func accessibilityHelp() -> String? {
                control.read(id) { TitleCard.place(of: $1.tab.focused.location) }
            }
            override func accessibilityValue() -> Any? { NSNumber(value: isAccessibilitySelected()) }
            override func isAccessibilitySelected() -> Bool { control.read(id) { $0.model.selection == $1.id } ?? false }
            override func accessibilityFrame() -> NSRect {
                control.read(id) { $0.screenFrame($0.motion.frame(of: $1)) } ?? .zero
            }
            override func accessibilityChildren() -> [Any]? {
                let shows = control.read(id) { ($0.motion.canClose($1), $0.motion.hasSoundButton($1)) } ?? (false, false)
                return (shows.0 ? [closeButton] : []) + (shows.1 ? [soundButton] : [])
            }

            override func accessibilityPerformPress() -> Bool {
                control.read(id) { control, slot in
                    control.model.selection = slot.id
                    return true
                } ?? false
            }

            override func accessibilityPerformShowMenu() -> Bool {
                control.read(id) { control, slot in
                    let frame = control.motion.frame(of: slot)
                    control.menu(for: slot.tab).popUp(positioning: nil, at: CGPoint(x: frame.minX, y: frame.maxY), in: control)
                    return true
                } ?? false
            }
        }

        /// A tab's close button, or its sound button, which mutes or unmutes it.
        final class ButtonElement: NSAccessibilityElement {
            enum Kind { case close, sound }
            private unowned let control: Control
            private let id: UUID
            private let kind: Kind

            init(_ control: Control, _ id: UUID, kind: Kind) {
                self.control = control
                self.id = id
                self.kind = kind
                super.init()
            }

            override func isAccessibilityElement() -> Bool { true }
            override func isAccessibilityEnabled() -> Bool { true }
            override func accessibilityRole() -> NSAccessibility.Role? { .button }
            override func accessibilityLabel() -> String? {
                switch kind {
                case .close: "Close Tab"
                case .sound: control.read(id) { $1.tab.isMuted ? "Unmute Tab" : "Mute Tab" }
                }
            }
            override func accessibilityValue() -> Any? {
                guard kind == .sound else { return nil }
                let state: String? = control.read(id) { $1.tab.soundState }
                return state
            }
            override func accessibilityFrame() -> NSRect {
                let kind = kind
                return control.read(id) { control, slot in
                    control.screenFrame(kind == .close ? control.motion.closeFrame(of: slot) : control.motion.soundFrame(of: slot))
                } ?? .zero
            }

            override func accessibilityPerformPress() -> Bool {
                let kind = kind
                return control.read(id) { control, slot in
                    switch kind {
                    case .close:
                        guard control.motion.canClose(slot) else { return false }
                        control.close(slot.tab)
                    case .sound:
                        guard control.motion.hasSoundButton(slot) else { return false }
                        Workspace.shared.toggleMute(slot.tab)
                    }
                    return true
                } ?? false
            }
        }
    }

    /// A menu item that runs a closure, with its action's symbol. A contextual menu shows no shortcuts.
    final class Item: NSMenuItem, NSMenuItemValidation {
        private let handler: () -> Void

        init(_ title: String, _ symbol: String? = nil, _ handler: @escaping () -> Void) {
            self.handler = handler
            super.init(title: title, action: #selector(run), keyEquivalent: "")
            image = symbol.flatMap(Symbol.image)
            target = self
        }

        required init(coder: NSCoder) { fatalError() }

        @objc private func run() { handler() }

        /// A menu enables its items itself, so each keeps the state it was given.
        func validateMenuItem(_ item: NSMenuItem) -> Bool { item.isEnabled }
    }
}
