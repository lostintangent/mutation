import AppKit
import SwiftUI
import Thrush

/// The palette's panel over a window: one sheet of regular glass with the field, and the list under a hairline. It
/// grows from 96% as it fades in, and only fades with Reduce Motion. A click outside it closes the palette. Once the
/// palette is ready the panel stays in place while it's away, so opening it only shows it and fills its list.
struct PaletteView: View {
    let palette: Palette
    @State private var panel = CGRect.zero
    @Environment(\.accessibilityReduceMotion) private var reducesMotion

    var body: some View {
        if palette.isReady {
            GeometryReader { proxy in
                Panel(palette: palette, room: proxy.size.height - Palette.top - Palette.fieldHeight - 24)
                    .frame(width: min(Palette.width, proxy.size.width - 48))
                    .scaleEffect(scale)
                    .onGeometryChange(for: CGRect.self) { $0.frame(in: .named(Self.space)) } action: { panel = $0 }
                    .padding(.top, Palette.top)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
            }
            .coordinateSpace(.named(Self.space))
            // A click outside the panel closes the palette, and one on the panel between its rows stays with it.
            .contentShape(Rectangle())
            .onTapGesture(coordinateSpace: .named(Self.space)) { point in
                if !panel.contains(point) { palette.cancel() }
            }
            .opacity(palette.appearance.value)
            .allowsHitTesting(palette.isOpen)
            .accessibilityHidden(!palette.isShown)
            .ignoresSafeArea()
            // A font the list previews is saved as it's shown, so quitting with the palette open puts back the one in
            // use, as Settings' page does.
            .onReceive(NotificationCenter.default.publisher(for: NSApplication.willTerminateNotification)) { _ in
                palette.list?.cancel?()
            }
        }
    }

    private nonisolated static let space = "Palette"

    /// The panel grows as it comes in, and only fades as it leaves.
    private var scale: Double {
        palette.isOpen && !reducesMotion ? 0.96 + 0.04 * palette.appearance.value : 1
    }
}

private struct Panel: View {
    let palette: Palette
    /// The most height the list has below the field.
    let room: CGFloat

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 10) {
                Image(systemName: "magnifyingglass")
                    .font(.system(size: 17))
                    .foregroundStyle(.secondary)
                Field(palette: palette)
            }
            .padding(.horizontal, 16)
            .frame(height: Palette.fieldHeight)
            if palette.isShown, palette.sections.isEmpty, !palette.typed.isEmpty {
                Divider()
                Text("No matches")
                    .font(.system(size: 13))
                    .foregroundStyle(.glassSecondary)
                    .frame(maxWidth: .infinity, minHeight: Palette.rowHeight)
                    .padding(Palette.inset)
            } else {
                // The list stays in place with no rows while the palette is away, whatever was typed last.
                Divider().opacity(palette.sections.isEmpty ? 0 : 1)
                Rows(palette: palette, room: room)
            }
        }
        .surface(RoundedRectangle(cornerRadius: 14, style: .continuous))
        .shadow(color: .black.opacity(0.2), radius: 24, y: 10)
    }
}

/// The list: every row under its header, showing up to nine rows before it scrolls, and scrolling to the selection as
/// it moves. The pointer never moves the selection, and a click runs a row.
private struct Rows: View {
    let palette: Palette
    let room: CGFloat

    /// A header or a row, in the list's order.
    private enum Item {
        case header(String)
        case row(Palette.Row)
    }

    var body: some View {
        let items = palette.sections.flatMap { section in
            (section.title.map { [Item.header($0)] } ?? []) + section.rows.map(Item.row)
        }
        ScrollViewReader { proxy in
            ScrollView {
                // Only the rows that show are made, and each is known by its place in the list, so typing changes what
                // a row says rather than making new ones.
                LazyVStack(alignment: .leading, spacing: 0) {
                    ForEach(items.indices, id: \.self) { index in
                        switch items[index] {
                        case .header(let title):
                            Text(title)
                                .font(.system(size: 11, weight: .semibold))
                                .foregroundStyle(.glassSecondary)
                                .padding(.horizontal, 10)
                                .padding(.bottom, 5)
                                .frame(height: Palette.headerHeight, alignment: .bottomLeading)
                                .accessibilityAddTraits(.isHeader)
                        case .row(let row):
                            RowView(row: row, isSelected: row.id == palette.selection,
                                    chosen: palette.list?.chosen.map { $0 == row.id })
                                .onTapGesture {
                                    palette.act(row, option: NSEvent.modifierFlags.contains(.option))
                                }
                                // VoiceOver and Full Keyboard Access press a row as a click does.
                                .accessibilityAction { palette.act(row) }
                        }
                    }
                }
                .padding(Palette.inset)
                // The rows read as one list, as the field names it.
                .accessibilityElement(children: .contain)
                .accessibilityLabel(palette.list?.placeholder ?? Palette.command)
            }
            .scrollBounceBehavior(.basedOnSize)
            // The selection says where the list is, so it never draws a scroller, as a menu doesn't.
            .scrollIndicators(.never)
            .frame(height: min(height, max(room, Palette.rowHeight + 2 * Palette.inset)))
            .opacity(palette.sections.isEmpty ? 0 : 1)
            .onChange(of: palette.selection) { _, id in
                let place = items.firstIndex { item in
                    if case .row(let row) = item { row.id == id } else { false }
                }
                if let place { proxy.scrollTo(place) }
            }
        }
    }

    /// The height of the first nine rows with the headers above them, and none without rows.
    private var height: CGFloat {
        guard !palette.sections.isEmpty else { return 0 }
        var rows = 0, height = 2 * Palette.inset
        for section in palette.sections where rows < Palette.visibleRows {
            if section.title != nil { height += Palette.headerHeight }
            let shown = min(section.rows.count, Palette.visibleRows - rows)
            rows += shown
            height += CGFloat(shown) * Palette.rowHeight
        }
        return height
    }
}

/// The field, which takes the keyboard as it lands in the window. ↑ and ↓, or ⌃P and ⌃N, move the selection, Return
/// runs it, ⌥Return runs it as a split, and Esc closes the palette, as the keyboard leaving it does.
///
/// It's an AppKit field because it takes those keys as the commands the input method and the person's key bindings
/// leave, so ↑ and ↓ still choose among an input method's candidates while Japanese or Chinese is being composed.
/// SwiftUI's `onKeyPress` sees a key before the input method does, and a `TextField` passes on no move commands. Handing
/// a `TextField` the keyboard through `FocusState` also took 10 to 22 ms of main-thread time on macOS 27.2, against
/// 3.5 ms for `makeFirstResponder`, in the frame the palette opens.
private struct Field: NSViewRepresentable {
    let palette: Palette

    func makeNSView(context: Context) -> Editor {
        let field = Editor()
        field.palette = palette
        field.font = .systemFont(ofSize: 17)
        field.isBordered = false
        field.drawsBackground = false
        field.focusRingType = .none
        field.cell?.isScrollable = true
        field.cell?.wraps = false
        field.delegate = context.coordinator
        field.setAccessibilityLabel(Palette.command)
        palette.field = field
        return field
    }

    func updateNSView(_ field: Editor, context: Context) {
        if field.stringValue != palette.typed { field.stringValue = palette.typed }
        if let placeholder = palette.list?.placeholder, field.placeholderString != placeholder {
            field.placeholderString = placeholder
        }
    }

    func makeCoordinator() -> Coordinator { Coordinator(palette: palette) }

    final class Editor: NSTextField {
        weak var palette: Palette?

        // The field stays in the window while the palette is away, out of sight, where Tab mustn't reach it.
        override var canBecomeKeyView: Bool { palette?.isOpen == true && super.canBecomeKeyView }
        override var acceptsFirstResponder: Bool { palette?.isOpen == true && super.acceptsFirstResponder }

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            guard let window, let palette, palette.isOpen else { return }
            window.makeFirstResponder(self)
            palette.tookKeyboard()
        }
    }

    final class Coordinator: NSObject, NSTextFieldDelegate {
        let palette: Palette

        init(palette: Palette) { self.palette = palette }

        func controlTextDidChange(_ notification: Notification) {
            guard let field = notification.object as? NSTextField else { return }
            // − and + step Font Size while its row is selected, rather than typing into the field.
            let change = field.stringValue.difference(from: palette.typed)
            if palette.selectedRow?.setting == .fontSize, change.removals.isEmpty, change.insertions.count == 1,
               case .insert(_, let key, _) = change.insertions[0], let step = Setting.steps[key] {
                Setting.stepFontSize(by: step)
                field.stringValue = palette.typed
                return
            }
            palette.typed = field.stringValue
        }

        func control(_ control: NSControl, textView: NSTextView, doCommandBy selector: Selector) -> Bool {
            switch selector {
            case #selector(NSResponder.moveUp(_:)): palette.move(by: -1)
            case #selector(NSResponder.moveDown(_:)): palette.move(by: 1)
            case #selector(NSResponder.insertNewline(_:)): palette.act()
            case #selector(NSResponder.insertNewlineIgnoringFieldEditor(_:)): palette.act(option: true)
            case #selector(NSResponder.cancelOperation(_:)): palette.cancel()
            default: return false
            }
            return true
        }

        func controlTextDidEndEditing(_ notification: Notification) { palette.keyboardLeft() }
    }
}
