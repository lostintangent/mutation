import AppKit

/// What VoiceOver and Full Keyboard Access find over the tabs' capsule: a tab group whose tabs sit where the strip draws
/// them, as AppKit's own tab bars do. SwiftUI draws the tabs, but the strip's control takes their clicks, and SwiftUI's
/// modifiers can give a view a selected button's traits, but not a tab group's tabs. The control isn't an element
/// itself, so past the capsule they find New Tab and the corner's buttons under it.
final class TabGroup: NSView {
    /// The strip's control, which this sits in.
    fileprivate unowned let control: StripControl.Control
    /// Each tab's element, kept by tab, so VoiceOver stays on a tab as the strip changes around it.
    private var elements: [UUID: TabElement] = [:]
    private var motion: StripMotion { control.motion }

    init(in control: StripControl.Control) {
        self.control = control
        super.init(frame: .zero)
    }

    required init?(coder: NSCoder) { nil }

    /// The control takes the clicks.
    override func hitTest(_ point: NSPoint) -> NSView? { nil }
    override func isAccessibilityElement() -> Bool { true }
    override func accessibilityRole() -> NSAccessibility.Role? { .tabGroup }
    override func accessibilityLabel() -> String? { "Tabs" }
    override func accessibilityChildren() -> [Any]? { tabs() }
    override func accessibilityTabs() -> [Any]? { tabs() }

    override func accessibilityHitTest(_ point: NSPoint) -> Any? {
        // AppKit hit-tests on the main thread and keeps the element there.
        nonisolated(unsafe) var element: Any?
        MainActor.assumeIsolated { element = self.element(at: point) ?? self }
        return element
    }

    /// The tab, or its close or sound button, at a point on the screen, or nil between tabs.
    private func element(at point: NSPoint) -> Any? {
        guard let window else { return nil }
        let local = control.convert(window.convertPoint(fromScreen: point), from: nil)
        guard let slot = motion.slot(at: local), let tab = tabs().first(where: { $0.id == slot.id }) else { return nil }
        if motion.canClose(slot), motion.closeFrame(of: slot).contains(local) { return tab.closeButton }
        if motion.hasSoundButton(slot), motion.soundFrame(of: slot).contains(local) { return tab.soundButton }
        return tab
    }

    private func tabs() -> [TabElement] {
        let slots = motion.live
        elements = Dictionary(uniqueKeysWithValues: slots.map { slot in
            (slot.id, elements[slot.id] ?? TabElement(slot.id, in: self))
        })
        return slots.compactMap { elements[$0.id] }
    }

    /// Where a frame in the strip is on the screen.
    fileprivate func screenFrame(_ rect: CGRect) -> NSRect {
        window?.convertToScreen(control.convert(rect, to: nil)) ?? .zero
    }

    /// Reads a tab on the main actor, where AppKit asks its elements, or gives nil once it's closing or gone.
    nonisolated fileprivate func read<T: Sendable>(
        _ id: UUID, _ body: @MainActor (StripControl.Control, StripMotion.Slot) -> T?) -> T? {
        MainActor.assumeIsolated { motion.slot(id).flatMap { body(control, $0) } }
    }
}

/// A tab as VoiceOver and Full Keyboard Access find it: a tab button named by its title, selected or not, that a press
/// selects, with the menu a right-click shows, the place its title card names as its help, and its close and sound
/// buttons where the strip shows them.
private final class TabElement: NSAccessibilityElement {
    private unowned let group: TabGroup
    let id: UUID
    let closeButton: ButtonElement
    let soundButton: ButtonElement

    init(_ id: UUID, in group: TabGroup) {
        self.group = group
        self.id = id
        closeButton = ButtonElement(.close, of: id, in: group)
        soundButton = ButtonElement(.sound, of: id, in: group)
        super.init()
        setAccessibilityParent(group)
        closeButton.setAccessibilityParent(self)
        soundButton.setAccessibilityParent(self)
    }

    override func isAccessibilityElement() -> Bool { true }
    override func isAccessibilityEnabled() -> Bool { true }
    override func accessibilityRole() -> NSAccessibility.Role? { .radioButton }
    override func accessibilitySubrole() -> NSAccessibility.Subrole? { .tabButtonSubrole }
    override func accessibilityLabel() -> String? { group.read(id) { Self.label(of: $1.tab) } }
    override func accessibilityHelp() -> String? { group.read(id) { TitleCard.place(of: $1.tab.focused.location) } }
    override func accessibilityValue() -> Any? { NSNumber(value: isAccessibilitySelected()) }
    override func isAccessibilitySelected() -> Bool { group.read(id) { $0.model.selection == $1.id } ?? false }
    override func accessibilityFrame() -> NSRect {
        group.read(id) { [group] in group.screenFrame($0.motion.frame(of: $1)) } ?? .zero
    }
    override func accessibilityChildren() -> [Any]? {
        let shows = group.read(id) { ($0.motion.canClose($1), $0.motion.hasSoundButton($1)) } ?? (false, false)
        return (shows.0 ? [closeButton] : []) + (shows.1 ? [soundButton] : [])
    }

    override func accessibilityPerformPress() -> Bool {
        group.read(id) { control, slot in
            control.model.selection = slot.id
            return true
        } ?? false
    }

    override func accessibilityPerformShowMenu() -> Bool {
        group.read(id) { control, slot in
            let frame = control.motion.frame(of: slot)
            control.menu(for: slot.tab).popUp(positioning: nil, at: CGPoint(x: frame.minX, y: frame.maxY), in: control)
            return true
        } ?? false
    }

    /// A tab's title, then what its icon shows and whether a split fills it, as VoiceOver reads them.
    @MainActor private static func label(of tab: Tab) -> String {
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
}

/// A tab's close button, or its sound button, which mutes or unmutes it.
private final class ButtonElement: NSAccessibilityElement {
    enum Kind { case close, sound }
    private unowned let group: TabGroup
    private let id: UUID
    private let kind: Kind

    init(_ kind: Kind, of id: UUID, in group: TabGroup) {
        self.group = group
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
        case .sound: group.read(id) { $1.tab.isMuted ? "Unmute Tab" : "Mute Tab" }
        }
    }
    override func accessibilityValue() -> Any? {
        guard kind == .sound else { return nil }
        let state: String? = group.read(id) { $1.tab.isMuted ? "Muted" : "Playing sound" }
        return state
    }
    override func accessibilityFrame() -> NSRect {
        group.read(id) { [group, kind] control, slot in
            group.screenFrame(kind == .close ? control.motion.closeFrame(of: slot) : control.motion.soundFrame(of: slot))
        } ?? .zero
    }

    override func accessibilityPerformPress() -> Bool {
        group.read(id) { [kind] control, slot in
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
