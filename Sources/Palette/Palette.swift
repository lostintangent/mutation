import AppKit
import Observation
import Thrush

/// The command palette ⇧⌘P opens over a window. It runs any of the menu bar's commands, goes to any open tab and opens
/// a favorite or recent folder, and the theme gallery lists its themes in it.
///
/// It lists rows under headers for what's typed. ↑ and ↓ move the selection, Return runs the selected row, and Esc,
/// ⇧⌘P or a click outside closes it. Before a row runs, the keyboard goes back to where it was, so a command such as
/// Copy acts on the split the palette opened over.
@MainActor @Observable package final class Palette {
    /// The menu command that opens and closes the palette, which it leaves out of its own list.
    static let command = "Command Palette"
    static let width: CGFloat = 600
    /// How far the panel's top sits below the window's.
    static let top: CGFloat = 96
    static let fieldHeight: CGFloat = 48
    static let rowHeight: CGFloat = 32
    static let headerHeight: CGFloat = 28
    /// How far the list sits inside the panel.
    static let inset: CGFloat = 6
    /// The rows the list shows before it scrolls.
    static let visibleRows = 9

    /// One thing the palette offers: a command, a tab, a folder, a setting, or one of a setting's choices, such as a
    /// theme.
    struct Row: Identifiable {
        enum Icon {
            case symbol(String)
            case image(NSImage)
            /// A tab's icon, as the strip shows it.
            case tab(Tab)
        }

        /// What a row shows at its end.
        enum Detail {
            /// Text in the glass's secondary color, such as a command's shortcut or a folder's path.
            case text(String)
            /// The menu's checkmark, for a toggle that's on.
            case on
            /// A setting's value. Its row acts with the palette open.
            case setting(Setting)
            /// A theme's hues.
            case hues(Theme)
            /// A sample of a font family, or of SF Mono when it's empty, in the face the row's title draws in too.
            case sample(family: String)
            /// A cursor's shape.
            case cursor(Terminal.CursorShape)
        }

        let id: String
        var icon: Icon?
        let title: String
        var detail: Detail?
        /// Runs the row, as ⌥Return or an ⌥-click does when `option` is true.
        let perform: @MainActor (_ option: Bool) -> Void
        /// The letters of the title that what's typed matched, by their offsets, which draw bold.
        var matched: [Int] = []

        var setting: Setting? { if case .setting(let setting) = detail { setting } else { nil } }

        /// The row's detail as VoiceOver reads it.
        @MainActor var spokenDetail: String? {
            switch detail {
            case .text(let text): text
            case .on: "On"
            case .setting(let setting): setting.value(in: TerminalSettings())
            case .hues, .sample, .cursor, nil: nil
            }
        }
    }

    /// Rows under a header, or under none in a list of one kind, as the gallery is.
    struct Section: Identifiable {
        let title: String?
        let rows: [Row]
        var id: String { title ?? "" }
    }

    /// What the palette lists: its sections for what's typed, what follows the selection as it moves, and what puts
    /// things back when the palette closes without running a row. A list of choices, such as the themes, has the one
    /// in use, which it starts on and marks with a checkmark.
    struct List {
        var placeholder = "Actions, tabs and folders"
        let sections: @MainActor (_ typed: String) -> [Section]
        var chosen: Row.ID?
        var preview: (@MainActor (Row) -> Void)?
        var cancel: (@MainActor () -> Void)?
    }

    private unowned let controller: WindowController
    /// What the palette lists while it's open.
    private(set) var list: List?
    /// What's typed in the field, which narrows the list as it changes.
    var typed = "" {
        didSet { if typed != oldValue { refresh(selecting: nil) } }
    }
    private(set) var sections: [Section] = []
    private(set) var selection: Row.ID?
    /// How far the panel has come in, from 0 to 1.
    private(set) var appearance = SpringValue(0)
    /// What had the keyboard before the palette took it, which has it back when the palette closes.
    @ObservationIgnored private weak var keyboard: NSResponder?
    /// The split that was in, if it was in one.
    @ObservationIgnored private var split: UUID?
    /// The field, so a palette that opens again before it has faded out takes the keyboard again.
    @ObservationIgnored weak var field: NSTextField?
    /// The view the palette draws in.
    @ObservationIgnored weak var host: NSView?
    @ObservationIgnored private var clock: FrameClock!

    init(controller: WindowController) {
        self.controller = controller
        clock = FrameClock { [weak self] seconds in self?.step(seconds) ?? false }
    }

    /// Follows the display the window is on, until the window closes.
    func attach(to view: NSView?) {
        clock.attach(to: view)
    }

    /// Makes the panel ahead of time, out of sight, then lays out the rows it opens on there once, so the first ⇧⌘P
    /// finds SwiftUI's views, the fonts and the icons ready and only shows it. Each step takes a few frames' work, so
    /// it waits until the app has been quiet for a second, the first counting from when the window's terminal first
    /// takes the keyboard, once the window has settled.
    func prepare() {
        guard !isReady, !isPreparing else { return }
        isPreparing = true
        whenQuiet(since: ProcessInfo.processInfo.systemUptime) { [weak self] in
            guard let self, !isReady else { return }
            isReady = true
            whenQuiet { [weak self] in self?.layOutRows() }
        }
    }

    /// Lays out the rows the palette opens on, out of sight, then lets them go once they've been drawn, so the panel
    /// holds no tab that might close.
    private func layOutRows() {
        guard !isShown else { return }
        sections = Self.workspace(for: controller.model).sections("")
        after(0.3) { [weak self] in
            if self?.isShown == false { self?.sections = [] }
        }
    }

    package var isOpen: Bool { list != nil }
    /// Whether the panel has been made, which happens once the window has settled, or as the palette first opens.
    private(set) var isReady = false
    @ObservationIgnored private var isPreparing = false
    /// Whether the field has the keyboard. Keys typed before it does wait for it.
    package var hasKeyboard: Bool { field?.currentEditor() != nil }
    /// Whether the panel shows, which it does while it fades out too.
    var isShown: Bool { isOpen || appearance.value > 0 }
    var rows: [Row] { sections.flatMap(\.rows) }

    // MARK: Opening and closing

    /// Opens the palette on the workspace's tabs, the menu bar's commands and the folders, or closes it.
    package func toggle() {
        if isOpen { return cancel() }
        // The menus say what they can do for the split, so the keyboard comes back to it from the location field
        // first.
        leaveLocationField()
        show(Self.workspace(for: controller.model))
    }

    /// Opens the palette on a list, in place of what it shows.
    func show(_ list: List) {
        guard let window = controller.window else { return }
        isReady = true
        if !isOpen {
            leaveLocationField()
            // The window's update moves the keyboard to a tab or split just focused, so it lands before the palette
            // takes the keyboard.
            window.layoutIfNeeded()
            keyboard = Self.keeper(of: window.firstResponder)
            split = controller.keyboard.holder
        }
        controller.keyboard.cancel()
        // The last list puts back what it changed and goes first, with what was typed for it, so the new list starts
        // on its own row and previews nothing else on the way.
        let outgoing = self.list
        self.list = nil
        outgoing?.cancel?()
        typed = ""
        selection = nil
        self.list = list
        fit()
        refresh(selecting: list.chosen)
        appearance.move(to: 1, on: Motion.fade(0.12))
        clock.start()
        if let field, field.window === window {
            // A field still fading out holds the last text, which would show selected for a moment.
            field.stringValue = ""
            window.makeFirstResponder(field)
        }
    }

    /// Gives the panel's view the window's size. Out of sight it keeps the size it had, so resizing the window lays out
    /// nothing in a closed palette, and it takes the window's size again as the palette shows.
    func fit() {
        guard let host, let bounds = host.superview?.bounds, host.frame != bounds, isShown || host.frame.isEmpty
        else { return }
        host.frame = bounds
    }

    /// Closes the palette, puts back what the list changed, and gives the keyboard back.
    func cancel() {
        guard let list else { return }
        close()
        list.cancel?()
    }

    /// Runs the selected row.
    func act(option: Bool = false) {
        guard let row = selectedRow else { return }
        act(row, option: option)
    }

    /// Closes the palette, gives the keyboard back, then runs a row. A setting acts with the palette open, since the
    /// next may want changing too, and a choice's list takes the palette's place.
    func act(_ row: Row, option: Bool = false) {
        guard isOpen else { return }
        if let setting = row.setting {
            row.perform(option)
            if setting.kind == .toggle { announce(row) }
            return
        }
        close()
        row.perform(option)
    }

    /// Hands the field the keys typed since the palette opened.
    func tookKeyboard() {
        controller.keyboard.releaseKeys()
    }

    /// Closes the palette once the keyboard has gone elsewhere, such as to the location field. A click on the panel
    /// hands the keyboard to the palette's own view on the way to a row, so the field takes it back instead.
    func keyboardLeft() {
        guard isOpen else { return }
        Task { @MainActor [weak self] in
            guard let self, let list, let window = controller.window, !hasKeyboard else { return }
            let responder = window.firstResponder
            if responder === window || host.map({ (responder as? NSView)?.isDescendant(of: $0) == true }) == true {
                if let field { window.makeFirstResponder(field) }
                return
            }
            keyboard = nil
            self.list = nil
            fadeOut()
            list.cancel?()
        }
    }

    private func close() {
        list = nil
        fadeOut()
        guard let window = controller.window else { return }
        // A split the tab no longer focuses, as when it closed or a new tab opened just before the palette, leaves the
        // keyboard to the one the tab focuses now.
        if let view = keyboard as? NSView, view.window === window,
           split == nil || split == controller.model.selectedTab.focus {
            controller.keyboard.giveBack(to: view, in: split)
        } else {
            controller.keyboard.returnToSplit()
        }
        keyboard = nil
    }

    private func fadeOut() {
        HotkeyListener.shared.stopRecording()
        appearance.move(to: 0, on: Motion.fade(0.1))
        clock.start()
    }

    /// Closes the location field and gives its split the keyboard back, as the palette takes the field's place.
    private func leaveLocationField() {
        guard controller.model.isLocating else { return }
        controller.model.isLocating = false
        controller.keyboard.returnToSplit()
    }

    /// What to give the keyboard back to: a text field rather than the editor it borrows while it's editing.
    private static func keeper(of responder: NSResponder?) -> NSResponder? {
        if let editor = responder as? NSTextView, editor.isFieldEditor, let field = editor.delegate as? NSTextField {
            return field
        }
        return responder
    }

    // MARK: The selection

    /// Moves the selection a number of rows, stopping at either end.
    func move(by offset: Int) {
        select(rows.map(\.id).step(from: selection, by: offset))
    }

    /// Lists the rows for what's typed, and selects a row, or the first.
    private func refresh(selecting id: Row.ID?) {
        guard let list else { return }
        sections = list.sections(typed)
        let rows = rows
        select((id.flatMap { id in rows.first { $0.id == id } } ?? rows.first)?.id)
    }

    private func select(_ id: Row.ID?) {
        guard id != selection else { return }
        selection = id
        guard let row = rows.first(where: { $0.id == id }) else { return }
        list?.preview?(row)
        announce(row)
    }

    /// The keyboard stays in the field, so VoiceOver says the row the selection lands on, and a switch's new value.
    private func announce(_ row: Row) {
        guard NSWorkspace.shared.isVoiceOverEnabled, let field else { return }
        NSAccessibility.post(element: field, notification: .announcementRequested, userInfo: [
            .announcement: [row.title, row.spokenDetail].compactMap { $0 }.joined(separator: ", "),
            .priority: NSAccessibilityPriorityLevel.high.rawValue,
        ])
    }

    /// The selected row.
    var selectedRow: Row? { rows.first { $0.id == selection } }

    // MARK: Frames

    private func step(_ seconds: Double) -> Bool {
        appearance.step(seconds)
        if !isShown { sections = [] }
        return appearance.isMoving
    }
}
