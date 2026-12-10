import AppKit
import SwiftUI

/// What the selected tab offers at the strip's trailing end, beside the corner's capsule: the location field while
/// it's open, a page's controls, or a local address a terminal in the tab printed.
struct TrailingEnd: View {
    let window: Window
    let motion: StripMotion
    let controller: WindowController
    /// The local address the strip offers, the first of the tab's that's up and isn't open in the window.
    @State private var offered: URL?
    @Environment(\.controlActiveState) private var windowState

    var body: some View {
        let split = window.selectedTab.focused
        let room = motion.width - StripMotion.offeredInset - (motion.newTabFrame.maxX + StripMotion.spacing)
        let showsAddress = !window.isLocating && split.page == nil
        let check = Check(window: window, isKey: windowState == .key, showsAddress: showsAddress)
        // A local address shows in full only beside the row's least gap.
        let shown = showsAddress ? room + StripMotion.spacing - StripMotion.leastGap : room
        ZStack(alignment: .trailing) {
            if case .page(let page) = split.content, !window.isLocating {
                PageControls(page: page, split: split, tab: window.selectedTab, controller: controller, room: room) {
                    (window.isLocating, window.isEditingAddress) = (true, true)
                }
                .transition(.opacity)
                .id(split.id)
            } else if let offered, !window.isLocating {
                LocalAddressButton(address: offered) { inSplit in
                    Workspace.shared.open(Location(offered), in: window, inSplit: inSplit)
                }
                .transition(.opacity)
            }
            // The field stays while it closes, and goes once it's back in the trailing end and faded.
            if window.isLocating || motion.field.isMoving {
                LocationField(window: window, motion: motion, controller: controller)
                    .id(motion.fieldOpenings)
                    .transition(.asymmetric(insertion: .opacity, removal: .identity))
            }
        }
        .animation(.easeInOut(duration: 0.15), value: window.isLocating)
        .animation(.easeInOut(duration: 0.15), value: split.id)
        .animation(.easeInOut(duration: 0.15), value: offered)
        .task(id: check) { await offer(check) }
        // Only what's shown takes the strip's clicks, so the empty row beside it still drags the window. The room is
        // offered around the measure, since a frame that offers it takes all of it.
        .onGeometryChange(for: CGRect.self) { $0.frame(in: .named(Strip.space)) } action: { motion.trailingFrame = $0 }
        .frame(maxWidth: max(shown, StripMotion.capsuleHeight), alignment: .trailing)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .trailing)
        .padding(.trailing, StripMotion.offeredInset)
    }
}

extension TrailingEnd {
    /// What the strip's local address depends on: the addresses the selected tab's terminals printed that no page in
    /// the window is on, whether the window is key, and the programs in the tab, since a server starting or ending
    /// changes what answers.
    private struct Check: Equatable {
        let addresses: [URL]
        let programs: [String?]
        let isKey: Bool

        @MainActor init(window: Window, isKey: Bool, showsAddress: Bool) {
            let tab = window.selectedTab
            addresses = showsAddress ? tab.localAddresses.filter { !window.isOpen($0) } : []
            programs = tab.orderedSplits.map(\.program)
            self.isKey = isKey
        }
    }

    /// Offers the first address whose server answers, and checks again every 2 s while the window is key, so the
    /// button leaves once its server stops. While the window isn't key, the last check stands.
    private func offer(_ check: Check) async {
        if let offered, !check.addresses.contains(offered) { self.offered = nil }
        guard check.isKey, !check.addresses.isEmpty else { return }
        while !Task.isCancelled {
            var answering: URL?
            for address in check.addresses where answering == nil {
                if await Workspace.answers(address) { answering = address }
            }
            guard !Task.isCancelled else { return }
            if offered != answering { offered = answering }
            try? await Task.sleep(for: .seconds(2))
        }
    }
}

/// A local address as a glass button with `globe` and its host and port, or the globe alone where the row has no room
/// for them. A click opens it in a tab beside this one, and an Option-click in a split.
private struct LocalAddressButton: View {
    let address: URL
    let open: (_ inSplit: Bool) -> Void

    var body: some View {
        Button { open(NSEvent.modifierFlags.contains(.option)) } label: {
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 6) {
                    Image(systemName: Symbol.page)
                    Text(name).lineLimit(1)
                }
                .padding(.horizontal, 14)
                Image(systemName: Symbol.page)
                    .frame(width: StripMotion.capsuleHeight)
            }
            .font(.system(size: 13, weight: .medium))
            .frame(height: StripMotion.capsuleHeight)
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .hoverFill(inset: .all)
        .foregroundStyle(.primary.opacity(0.85))
        .surface(Capsule(), interactive: true)
        .focusable(false)
        .accessibilityLabel(name)
        .help(address.absoluteString)
    }

    /// The address's host and port, as `localhost:5173`.
    private var name: String {
        let parts = URLComponents(url: address, resolvingAgainstBaseURL: false)
        return (parts?.host ?? "") + (address.port.map { ":\($0)" } ?? "")
    }
}

/// Back, forward, the page's icon and address and reload, in one glass capsule, with the page's loading along its
/// bottom. In a tab of several splits the page's own split's buttons follow, since a page draws nothing on itself, and
/// a drag on its icon moves its split. On a short row the address shortens, the split's buttons leave, and then the
/// address goes, leaving the icon, which still opens the field and moves the split.
struct PageControls: View {
    let page: Page
    let split: Split
    let tab: Tab
    let controller: WindowController
    /// How wide the strip's row leaves the capsule.
    let room: CGFloat
    let showsField: () -> Void
    /// Whether a drag on the icon has the split in hand.
    @GestureState private var isMoving = false

    /// The capsule's width, which the row keeps for it, the narrowest it gets with the address, and how wide it is
    /// without it.
    static let width: CGFloat = 268
    static let narrowest: CGFloat = 200
    static let compactWidth = 4 * controlWidth + 2 * padding
    private static let controlWidth: CGFloat = 30
    private static let padding: CGFloat = 6
    /// How much the split's buttons widen the capsule where the row has room past its least gap, and the least the
    /// address keeps past the compact capsule beside them before they leave.
    private static let splitButtonsWidth = 2 * controlWidth + 5
    private static let leastAddress: CGFloat = 60

    var body: some View {
        let many = tab.splits.count > 1
        let wide = Self.width + Self.splitButtonsWidth
        let width = many && room + StripMotion.spacing - StripMotion.leastGap >= wide ? wide : min(Self.width, room)
        let isCompact = room < Self.narrowest
        let showsSplitButtons = many && width - Self.compactWidth - Self.splitButtonsWidth >= Self.leastAddress
        HStack(spacing: 0) {
            control("Back", "chevron.left", enabled: page.canGoBack, action: page.goBack)
            control("Forward", "chevron.right", enabled: page.canGoForward, action: page.goForward)
            Button(action: showsField) {
                HStack(spacing: 6) {
                    // The icon is the split's grip, which takes its own press ahead of the address's.
                    PageIcon(page: page)
                        .contentShape(Rectangle())
                        .pointerStyle(.grabIdle)
                        .gesture(moving)
                        .onGeometryChange(for: CGRect.self) { $0.frame(in: .named(Strip.space)) } action: {
                            controller.strip.pageIconFrame = $0
                        }
                    if !isCompact {
                        Text(page.site)
                            .font(.system(size: 13, weight: .medium))
                            .fadesOut()
                    }
                }
                .frame(minWidth: isCompact ? Self.controlWidth : nil,
                       maxWidth: isCompact ? Self.controlWidth : .infinity, maxHeight: .infinity)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .hoverFill()
            .help(page.address.absoluteString)
            // Named for what it does, so it doesn't read as the strip's button for a local address.
            .accessibilityLabel("Address")
            .accessibilityValue(page.address.absoluteString)
            if page.isLoading {
                control("Stop", "xmark", enabled: true, action: page.stop)
            } else {
                control("Reload", "arrow.clockwise", enabled: true, action: page.reload)
            }
            if showsSplitButtons {
                Rectangle().fill(Hairline.ink).frame(width: 1, height: 16).frame(width: 5)
                ForEach([Split.Action.maximize, .close], id: \.self) { action in
                    control(action.title(in: tab), action.symbol(in: tab), enabled: true) {
                        action.perform(on: split, in: tab, controller: controller)
                    }
                }
            }
        }
        .padding(.horizontal, Self.padding)
        .frame(width: isCompact ? nil : width, height: StripMotion.capsuleHeight)
        .animation(Motion.animation(Motion.slide), value: width == wide)
        .overlay(alignment: .bottomLeading) { Progress(page: page) }
        .clipShape(Capsule())
        .surface(Capsule())
        .focusable(false)
    }

    /// The page's load along the capsule's bottom edge, in a view of its own so only it redraws as the load goes.
    private struct Progress: View {
        let page: Page

        var body: some View {
            GeometryReader { proxy in
                Rectangle()
                    .fill(Color.accentColor)
                    .frame(width: proxy.size.width * page.progress, height: 2)
                    .frame(maxHeight: .infinity, alignment: .bottom)
                    .opacity(page.isLoading ? 1 : 0)
                    .animation(.easeOut(duration: 0.2), value: page.isLoading)
            }
        }
    }

    /// A press on the page's icon, which once it has moved 4 pt takes the page's split in hand as the chip and lands it
    /// where the pointer lets it go, as a split's handle does. One that doesn't move edits the address.
    private var moving: some Gesture {
        DragGesture(minimumDistance: 0, coordinateSpace: .global)
            .updating($isMoving) { drag, isMoving, _ in
                if hypot(drag.translation.width, drag.translation.height) >= 4 { isMoving = true }
            }
            .onChanged { drag in
                guard hypot(drag.translation.width, drag.translation.height) >= 4, tab.splits.count > 1 else { return }
                if controller.move == nil { controller.move = Move(split, of: tab, from: controller) }
                controller.move?.drag(to: NSEvent.mouseLocation)
            }
            .onEnded { drag in
                guard let move = controller.move, move.split === split else {
                    if hypot(drag.translation.width, drag.translation.height) < 4 { showsField() }
                    return
                }
                controller.move = nil
                move.end()
            }
    }

    private func control(_ name: String, _ symbol: String, enabled: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 13, weight: .medium))
                .frame(width: Self.controlWidth, height: StripMotion.capsuleHeight)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .hoverFill()
        .foregroundStyle(enabled ? AnyShapeStyle(.primary.opacity(0.85)) : AnyShapeStyle(.tertiary))
        .disabled(!enabled)
        .help(name)
        .accessibilityLabel(name)
    }
}

/// The field ⌘L opens, which takes an address, a folder or a command and opens it in a tab beside the selected one,
/// or with ⌥Return in a split. A click on a page's address opens the field to edit it, and loads what's typed in
/// place. A command runs in a new terminal in the focused one's folder. Under the field hangs the list of favorites and
/// recents that match what's typed, which Up and Down move through and the field completes inline.
private struct LocationField: View {
    let window: Window
    let motion: StripMotion
    let controller: WindowController
    /// What's been typed, which the list filters by. A page's address the field starts with isn't typed.
    @State private var typed = ""
    @State private var rows: [Location] = []
    /// The row Up and Down moved to, or the one the field completed to.
    @State private var selection: Int?

    var body: some View {
        HStack(spacing: 6) {
            Image(systemName: "magnifyingglass")
                .font(.system(size: 13))
                .foregroundStyle(.secondary)
            Field(text: address, open: open, close: cancel, change: change, move: move, begin: controller.cancelFocus) {
                window.isLocating = false
            }
        }
        .padding(.horizontal, 12)
        .frame(width: max(0, motion.field.value), height: StripMotion.capsuleHeight, alignment: .leading)
        .clipShape(Capsule())
        .surface(Capsule())
        .overlay(Capsule().stroke(Color.accentColor.opacity(0.75), lineWidth: 3).padding(-1.5))
        .overlay(alignment: .topTrailing) {
            if !rows.isEmpty {
                LocationList(rows: rows, selection: selection) { row in
                    open(row, inSplit: NSEvent.modifierFlags.contains(.option))
                    close()
                } toggle: { row in
                    Workspace.shared.toggleFavorite(row)
                    refresh()
                } forget: { row in
                    Workspace.shared.forget(row)
                    refresh()
                }
                .offset(y: StripMotion.capsuleHeight + 6)
                .transition(.opacity)
            }
        }
        .animation(.easeOut(duration: 0.12), value: rows.isEmpty)
        .opacity(window.isLocating ? 1 : 0)
        .allowsHitTesting(window.isLocating)
        .onAppear(perform: refresh)
    }

    private func refresh() {
        let workspace = Workspace.shared
        rows = Location.list(for: typed, favorites: workspace.favorites, localAddresses: window.localAddresses,
                             recents: workspace.recents)
        if let index = selection, !rows.indices.contains(index) { selection = nil }
    }

    /// Takes what's typed, and returns the field's text completed to the first row when that row starts with it and
    /// the typing didn't delete.
    private func change(_ text: String, deleting: Bool) -> String? {
        typed = text
        selection = nil
        refresh()
        guard !deleting, let completed = rows.first?.completion(of: text) else { return nil }
        selection = 0
        return completed
    }

    /// Moves the selection up or down the list, and returns what the field shows for it: the row's text, or what was
    /// typed once the selection leaves the top.
    private func move(by step: Int) -> String? {
        guard !rows.isEmpty else { return nil }
        switch (selection, step > 0) {
        case (nil, true): selection = 0
        case (nil, false): return nil
        case (let index?, _): selection = index + step < 0 ? nil : min(index + step, rows.count - 1)
        }
        return selection.map { rows[$0].text } ?? typed
    }

    /// The field's text. It takes the keyboard as it lands in the window, with its text selected, ahead of a split the
    /// keyboard was on its way to. It opens what it holds on Return, or in a split on ⌥Return, and closes on Esc, or
    /// once the keyboard goes elsewhere and stays there.
    ///
    /// It's an AppKit field because it takes ↑ and ↓ as the commands the input method and the person's key bindings
    /// leave, so they still choose among an input method's candidates while Japanese or Chinese is being composed, and
    /// ⌃P and ⌃N move through the list too. SwiftUI's `onKeyPress` sees a key before the input method does, and a
    /// `TextField` passes on no move commands. A `TextField` handed the keyboard through `FocusState` also took it a
    /// frame later than `makeFirstResponder` on macOS 27.2.
    private struct Field: NSViewRepresentable {
        let text: String
        let open: (String, Bool) -> Void
        let close: () -> Void
        let change: (String, Bool) -> String?
        let move: (Int) -> String?
        let begin: () -> Void
        let end: () -> Void

        func makeNSView(context: Context) -> Editor {
            let field = Editor(string: text)
            field.placeholderString = "Address, folder or command"
            field.font = .systemFont(ofSize: 13)
            field.isBordered = false
            field.drawsBackground = false
            field.focusRingType = .none
            field.cell?.isScrollable = true
            field.delegate = context.coordinator
            field.begin = begin
            return field
        }

        func updateNSView(_ field: Editor, context: Context) { context.coordinator.field = self }

        func makeCoordinator() -> Coordinator { Coordinator(field: self) }

        final class Editor: NSTextField {
            var begin: () -> Void = {}

            override func viewDidMoveToWindow() {
                super.viewDidMoveToWindow()
                guard window != nil else { return }
                begin()
                window?.makeFirstResponder(self)
            }
        }

        final class Coordinator: NSObject, NSTextFieldDelegate {
            var field: Field
            /// Set while a key deletes, so the field doesn't complete what was just deleted.
            private var deleting = false

            init(field: Field) { self.field = field }

            func control(_ control: NSControl, textView: NSTextView, doCommandBy selector: Selector) -> Bool {
                switch selector {
                case #selector(NSResponder.insertNewline(_:)): field.open(control.stringValue, false)
                case #selector(NSResponder.insertNewlineIgnoringFieldEditor(_:)): field.open(control.stringValue, true)
                case #selector(NSResponder.cancelOperation(_:)): field.close()
                case #selector(NSResponder.moveUp(_:)): show(field.move(-1), in: textView)
                case #selector(NSResponder.moveDown(_:)): show(field.move(1), in: textView)
                default:
                    deleting = NSStringFromSelector(selector).hasPrefix("delete")
                    return false
                }
                return true
            }

            func controlTextDidChange(_ notification: Notification) {
                guard let editor = (notification.object as? NSTextField)?.currentEditor() as? NSTextView else { return }
                let text = editor.string
                let completed = field.change(text, deleting)
                deleting = false
                guard let completed, completed.utf16.count > text.utf16.count else { return }
                editor.string = completed
                editor.selectedRange = NSRange(location: text.utf16.count, length: completed.utf16.count - text.utf16.count)
            }

            func controlTextDidEndEditing(_ notification: Notification) { field.end() }

            @MainActor private func show(_ text: String?, in editor: NSTextView) {
                guard let text else { return }
                editor.string = text
                editor.selectedRange = NSRange(location: text.utf16.count, length: 0)
            }
        }
    }

    /// What the field starts with, the address it edits or nothing.
    private var address: String {
        guard window.isEditingAddress, case .page(let page) = window.selectedTab.focused.content,
              page.address != Page.blank else { return "" }
        return page.address.absoluteString
    }

    /// Opens the selected row while the field still shows it, or else the address, folder or command typed.
    private func open(_ text: String, inSplit: Bool) {
        let workspace = Workspace.shared
        if let index = selection, rows.indices.contains(index), rows[index].isNamed(by: text) {
            open(rows[index], inSplit: inSplit)
        } else {
            switch Workspace.entry(text) {
            case nil: break
            case .folder(let url), .address(let url): open(Location(url), inSplit: inSplit)
            case .command(let command):
                let terminal = workspace.terminal(in: window.selectedTab.focused.folder, command: command)
                workspace.open(terminal, in: window, inSplit: inSplit)
            }
        }
        close()
    }

    /// Opens a location beside this tab or split, or in place over the page whose address the field edits.
    private func open(_ location: Location, inSplit: Bool) {
        Workspace.shared.open(location, in: window, inSplit: inSplit, inPlace: window.isEditingAddress)
    }

    /// Closes the field on Esc, and with it a new web tab or web split that never opened anything.
    private func cancel() {
        let tab = window.selectedTab
        close()
        guard case .page(let page) = tab.focused.content, page.address == Page.blank else { return }
        if tab.orderedSplits.count == 1 {
            Workspace.shared.close(tab, in: window)
        } else {
            Workspace.shared.close(ended: tab.focused, in: window)
        }
    }

    /// Gives the keyboard back to the focused split, or to the one the field just opened. The field fades out after
    /// it closes, so it lets the keyboard go now, and what's typed until the split takes it waits for the split.
    private func close() {
        guard window.isLocating else { return }
        window.isLocating = false
        controller.focus(window.selectedTab.focus)
        controller.window?.makeFirstResponder(nil)
    }
}
