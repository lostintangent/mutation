import AppKit
import SwiftUI

/// Settings: a glass list under the gear in the strip's corner, whose rows show each setting's value and change it as
/// they're used. A choice, such as Theme, opens a page of its choices in the rows' place, which shows the selected
/// choice on every terminal until one is kept. The row under the pointer is the selected row, as in a menu, and the
/// list holds the keyboard while it's open, so a terminal's cursor goes hollow.
struct SettingsList: View {
    let motion: StripMotion
    let controller: WindowController
    @State private var selection: Setting?
    @State private var page: Page?
    /// The height of the note under a page's choices.
    @State private var noteHeight: CGFloat = 0
    /// Where the pointer was when the rows or a page came in under it, so it selects nothing until it moves.
    @State private var stillPoint: CGPoint?
    /// The pointer's wait on a choice before it's shown, so crossing the list on the way to a row flashes nothing.
    @State private var rest: Task<Void, Never>?
    /// What's been typed to select a row by its name, and when.
    @State private var typed = (text: "", at: Date.distantPast)

    /// A choice's page: its setting, its list of choices and the one selected.
    private struct Page {
        let setting: Setting
        let list: Palette.List
        let rows: [Palette.Row]
        var selection: Palette.Row.ID?
    }

    static let width: CGFloat = 340

    var body: some View {
        let room = room
        let shown = page.map { height(of: $0, room: room) } ?? min(Self.rowsHeight, room)
        ZStack(alignment: .top) {
            if let page {
                pageView(page, room: room)
                    .transition(.opacity)
            } else {
                rows(room: room)
                    .transition(.opacity)
            }
        }
        // The rows and a page cross-fade, while the list's height travels and its top stays put.
        .animation(.easeOut(duration: 0.12), value: page?.setting)
        .frame(height: shown, alignment: .top)
        .clipped()
        .animation(Motion.animation(Motion.glide), value: shown)
        .glassList(width: Self.width)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Settings")
        .background(ListKeyboard(list: .settings, controller: controller, command: command, type: type))
        .onAppear {
            selection = motion.listSelectsFirst ? Setting.allCases.first : nil
            stillPoint = NSEvent.mouseLocation
        }
        .onDisappear(perform: cancelPage)
        // A font a page shows is saved as it's shown, so quitting with the page open puts back the one in use.
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.willTerminateNotification)) { _ in cancelPage() }
    }

    // MARK: The rows

    private func rows(room: CGFloat) -> some View {
        ScrollView {
            VStack(spacing: 0) {
                ForEach(Setting.allCases, id: \.self) { setting in
                    if setting.startsGroup { Hairline() }
                    SettingRow(setting: setting, isSelected: selection == setting)
                        .padding(.horizontal, 8)
                        .frame(height: Self.rowHeight)
                        .selection(selection == setting, cornerRadius: 10)
                        .contentShape(Rectangle())
                        .onTapGesture { act(setting) }
                        .onContinuousHover { phase in
                            switch phase {
                            case .active: if pointerMoved() { selection = setting }
                            case .ended: if selection == setting { selection = nil }
                            }
                        }
                        .accessibility(of: setting)
                        .accessibilityAddTraits(.isButton)
                        // The row reads as one element, so it takes the click's action itself.
                        .accessibilityAction { act(setting) }
                }
            }
        }
        .scrollBounceBehavior(.basedOnSize)
        .frame(height: min(Self.rowsHeight, room))
    }

    private static let rowHeight: CGFloat = 30

    /// The rows' height, with a hairline before each group but the first.
    private static let rowsHeight = CGFloat(Setting.allCases.count) * rowHeight
        + CGFloat(Setting.allCases.filter(\.startsGroup).count) * Hairline.height

    /// Acts on a row, and shows a choice's page.
    private func act(_ setting: Setting?) {
        guard let setting else { return }
        selection = setting
        setting.act(in: controller.window) { open($0, for: setting) }
    }

    /// Moves the selection up or down, stopping at the ends. With nothing selected, Down starts at the top and Up at
    /// the bottom. On a page the terminals show the choice it lands on at once.
    private func move(_ step: Int) {
        if var page {
            page.selection = page.rows.map(\.id).step(from: page.selection, by: step)
            self.page = page
            preview(page.selection)
        } else {
            selection = Setting.allCases.step(from: selection, by: step)
        }
    }

    private func command(_ selector: Selector) {
        switch selector {
        case #selector(NSResponder.moveUp(_:)): move(-1)
        case #selector(NSResponder.moveDown(_:)): move(1)
        case #selector(NSResponder.moveRight(_:)): if page == nil, selection?.kind == .choice { act(selection) }
        case #selector(NSResponder.moveLeft(_:)): back(keeping: nil)
        case #selector(NSResponder.insertNewline(_:)): activate()
        case #selector(NSResponder.cancelOperation(_:)): if page == nil { controller.closeList() } else { back(keeping: nil) }
        default: break
        }
    }

    /// Return or Space: keeps the selected choice on a page, and acts on the selected row otherwise.
    private func activate() {
        if page != nil { back(keeping: selectedChoice) } else { act(selection) }
    }

    /// Steps Font Size with a key such as `+`, acts with Space, and selects a row by its name otherwise.
    private func type(_ text: String) {
        if page == nil, selection == .fontSize, text.count == 1, let step = text.first.flatMap({ Setting.steps[$0] }) {
            Setting.fontSize.step(by: step)
        } else if text == " ", !isTyping {
            activate()
        } else {
            select(typing: text)
        }
    }

    /// Selects the first row whose name starts with what's been typed in the last second, as a menu does.
    private func select(typing text: String) {
        let now = Date.now
        typed = (now.timeIntervalSince(typed.at) < 1 ? typed.text + text : text, now)
        let prefix = typed.text.lowercased()
        if var page {
            guard let row = page.rows.first(where: { $0.title.lowercased().hasPrefix(prefix) }) else { return }
            page.selection = row.id
            self.page = page
            preview(row.id)
        } else if let setting = Setting.allCases.first(where: { $0.title.lowercased().hasPrefix(prefix) }) {
            selection = setting
        }
    }

    /// Whether Space is part of a name being typed, rather than acting on the selected row.
    private var isTyping: Bool { Date.now.timeIntervalSince(typed.at) < 1 }

    /// Whether the pointer has moved since the rows or a page came in under it.
    private func pointerMoved() -> Bool {
        guard let stillPoint else { return true }
        guard NSEvent.mouseLocation != stillPoint else { return false }
        self.stillPoint = nil
        return true
    }

    // MARK: A choice's page

    private func pageView(_ page: Page, room: CGFloat) -> some View {
        VStack(spacing: 0) {
            HStack(spacing: 8) {
                Image(systemName: "chevron.left")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(.secondary)
                    .frame(width: 16)
                Text(page.setting.title)
                    .font(.system(size: 13, weight: .semibold))
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 8)
            .frame(height: Self.rowHeight)
            .contentShape(Rectangle())
            .onTapGesture { back(keeping: nil) }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(page.setting.title)
            .accessibilityAddTraits([.isHeader, .isButton])
            Hairline()
            ScrollViewReader { scroller in
                ScrollView {
                    VStack(spacing: 0) {
                        ForEach(page.rows) { row in choice(row, in: page) }
                    }
                }
                .scrollBounceBehavior(.basedOnSize)
                .frame(height: choicesHeight(of: page, room: room))
                .onHover { inside in if !inside { putBack() } }
                .onAppear { if let chosen = page.list.chosen { scroller.scrollTo(chosen, anchor: .center) } }
                .onChange(of: page.selection) { if let selected = page.selection { scroller.scrollTo(selected) } }
            }
            if let note = page.setting.note {
                Hairline()
                Text(note)
                    .font(.system(size: 11))
                    .foregroundStyle(.glassSecondary)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 8)
                    .padding(.bottom, 4)
                    .onGeometryChange(for: CGFloat.self, of: \.size.height) { noteHeight = $0 }
            }
        }
        .fixedSize(horizontal: false, vertical: true)
    }

    /// A choice: a theme with its swatch and hues, a font in its own face with a sample, a cursor's shape, and the
    /// checkmark's slot.
    private func choice(_ row: Palette.Row, in page: Page) -> some View {
        let isChosen = row.id == page.list.chosen
        return HStack(spacing: 8) {
            if case .theme(let theme) = row.icon {
                Image(nsImage: theme.swatch)
                    .frame(width: 16, height: 16)
            }
            Text(row.title)
                .font(row.family == nil ? .system(size: 13, weight: .medium) : row.face(size: 13))
                .lineLimit(1)
                .layoutPriority(1)
            Spacer(minLength: 4)
            if case .theme(let theme) = row.icon {
                Hues(theme: theme)
            } else if row.family != nil {
                Text(Palette.Row.sample)
                    .font(row.face(size: 13))
                    .lineLimit(1)
                    .foregroundStyle(.glassSecondary(onFill: page.selection == row.id))
            } else if let shape = row.cursorShape {
                CursorSample(shape: shape)
            }
            Checkmark(isShown: isChosen)
        }
        .padding(.horizontal, 8)
        .frame(height: Self.rowHeight)
        .selection(page.selection == row.id, cornerRadius: 10)
        .contentShape(Rectangle())
        .onTapGesture { back(keeping: row) }
        .onContinuousHover { phase in
            guard case .active = phase, pointerMoved(), self.page?.selection != row.id else { return }
            self.page?.selection = row.id
            rest?.cancel()
            rest = Task {
                try? await Task.sleep(for: .seconds(0.1))
                if !Task.isCancelled { preview(row.id) }
            }
        }
        .id(row.id)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(row.title)
        .accessibilityAddTraits(isChosen ? [.isButton, .isSelected] : .isButton)
    }

    /// Opens a choice's page on the one in use, so opening it changes nothing.
    private func open(_ list: Palette.List, for setting: Setting) {
        rest?.cancel()
        stillPoint = NSEvent.mouseLocation
        page = Page(setting: setting, list: list, rows: list.sections("").flatMap(\.rows), selection: list.chosen)
    }

    /// Goes back to the rows, keeping a choice, or putting back the one in use.
    private func back(keeping row: Palette.Row?) {
        guard let page else { return }
        rest?.cancel()
        if let row { row.perform(false) } else { page.list.cancel?() }
        stillPoint = NSEvent.mouseLocation
        selection = page.setting
        self.page = nil
    }

    /// The selected choice, which Return keeps.
    private var selectedChoice: Palette.Row? {
        page.flatMap { page in page.rows.first { $0.id == page.selection } }
    }

    /// Shows a choice on every terminal, as Theme's and Font's pages do.
    private func preview(_ id: Palette.Row.ID?) {
        guard let page, let row = page.rows.first(where: { $0.id == id }) else { return }
        page.list.preview?(row)
    }

    /// Puts back the choice in use once the pointer leaves the page's choices.
    private func putBack() {
        rest?.cancel()
        guard var page, page.selection != page.list.chosen else { return }
        page.selection = page.list.chosen
        self.page = page
        preview(page.selection)
    }

    /// Puts back what a page shows if the list closes before a choice is kept. Saying it again changes nothing.
    private func cancelPage() {
        rest?.cancel()
        page?.list.cancel?()
    }

    private func height(of page: Page, room: CGFloat) -> CGFloat {
        fixedHeight(of: page) + choicesHeight(of: page, room: room)
    }

    /// The page's header and note.
    private func fixedHeight(of page: Page) -> CGFloat {
        Self.rowHeight + Hairline.height + (page.setting.note == nil ? 0 : Hairline.height + noteHeight)
    }

    /// Up to ten choices, fewer in a window too short for them.
    private func choicesHeight(of page: Page, room: CGFloat) -> CGFloat {
        let all = CGFloat(page.rows.count) * Self.rowHeight
        return max(min(all, 10 * Self.rowHeight, room - fixedHeight(of: page)), Self.rowHeight)
    }

    // MARK: Where it hangs

    /// The height the list's rows have in the window, 8 pt above its bottom.
    private var room: CGFloat {
        let window = controller.window?.contentView?.bounds.height ?? 600
        return max(window - NewTabList.y - 12 - StripMotion.spacing, 3 * Self.rowHeight)
    }

    /// Where the list's leading edge is in the strip: under the corner's capsule with their trailing edges together,
    /// and 8 pt inside the window.
    static func x(in motion: StripMotion) -> CGFloat {
        max(motion.cornerFrame.maxX - width, StripMotion.spacing)
    }
}
