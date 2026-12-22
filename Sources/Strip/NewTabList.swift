import AppKit
import SwiftUI

/// New Tab's list, the location field's glass list without the field: New Terminal Tab and New Web Tab, the favorites
/// and the pages and folders opened last, and Clear Recents. It's a list rather than a menu so a recent's row can hold
/// the xmark that forgets it. The row under the pointer is the selected row, as in a menu, and the list holds the
/// keyboard while it's open, so a terminal's cursor goes hollow.
struct NewTabList: View {
    let controller: WindowController
    @State private var selection: Row?
    private var window: Window { controller.model }

    enum Row: Hashable {
        case terminal, page, location(URL), clearRecents
    }

    var body: some View {
        let workspace = Workspace.shared
        let locations = workspace.favorites + workspace.lastOpened
        VStack(spacing: 0) {
            action(.terminal, "New Terminal Tab", Symbol.newTab, shortcut: "⌘T")
            action(.page, "New Web Tab", Symbol.page)
            if !locations.isEmpty {
                Hairline()
                ForEach(locations, id: \.url) { location in
                    let row = Row.location(location.url)
                    LocationRow(location: location, showsButtons: selection == row) { location in
                        workspace.toggleFavorite(location)
                    } forget: { location in
                        forget(location, at: rows.firstIndex(of: row))
                    }
                    .modifier(Selectable(row: row, selection: $selection) { open(row) })
                }
            }
            if !workspace.recents.isEmpty {
                Hairline()
                action(.clearRecents, "Clear Recents", Symbol.clearRecents)
            }
        }
        .glassList()
        .background(ListKeyboard(list: .newTab, controller: controller, command: command))
    }

    /// Every row, in order.
    private var rows: [Row] {
        let workspace = Workspace.shared
        let locations = (workspace.favorites + workspace.lastOpened).map { Row.location($0.url) }
        return [.terminal, .page] + locations + (workspace.recents.isEmpty ? [] : [.clearRecents])
    }

    private func action(_ row: Row, _ title: String, _ symbol: String, shortcut: String? = nil) -> some View {
        HStack(spacing: 8) {
            Image(systemName: symbol)
                .frame(width: 16)
                .foregroundStyle(.secondary)
            Text(title)
                .font(.system(size: 13, weight: .medium))
            Spacer(minLength: 4)
            if let shortcut {
                Text(shortcut).foregroundStyle(.glassSecondary(onFill: selection == row))
            }
        }
        .padding(.horizontal, 8)
        .frame(height: 30)
        .modifier(Selectable(row: row, selection: $selection) { open(row) })
    }

    /// Forgets a recent, and selects the row that closes up under the pointer, so its xmark lands there.
    private func forget(_ location: Location, at index: Int?) {
        Workspace.shared.forget(location)
        let rows = rows
        if let index, rows.indices.contains(index), case .location = rows[index] {
            selection = rows[index]
        } else {
            selection = nil
        }
    }

    private func command(_ selector: Selector) {
        switch selector {
        case #selector(NSResponder.moveUp(_:)): selection = rows.step(from: selection, by: -1)
        case #selector(NSResponder.moveDown(_:)): selection = rows.step(from: selection, by: 1)
        case #selector(NSResponder.insertNewline(_:)): open(selection, inSplit: false)
        case #selector(NSResponder.insertNewlineIgnoringFieldEditor(_:)): open(selection, inSplit: true)
        case #selector(NSResponder.cancelOperation(_:)): controller.closeList()
        default: break
        }
    }

    /// Opens a row in a tab, or a location in a split beside the focused one with ⌥.
    private func open(_ row: Row?, inSplit: Bool = NSEvent.modifierFlags.contains(.option)) {
        guard let row else { return }
        let workspace = Workspace.shared
        controller.closeList()
        switch row {
        case .terminal: workspace.newTab(in: window)
        case .page: workspace.newPage(in: window, splitting: inSplit ? .horizontal : nil)
        case .location(let url):
            guard let location = (workspace.favorites + workspace.lastOpened).first(where: { $0.url == url }) else { return }
            workspace.open(location, in: window, inSplit: inSplit)
        case .clearRecents: workspace.clearRecents()
        }
    }

    /// Where the list's leading edge is in the strip: under New Tab's, and 8 pt inside the window.
    static func x(in motion: StripMotion) -> CGFloat {
        min(max(motion.newTabFrame.minX, StripMotion.spacing), motion.width - StripMotion.spacing - StripMotion.fieldWidth)
    }

    /// Where the list's top is in the strip, 6 pt under New Tab.
    static let y = StripMotion.capsuleY + StripMotion.capsuleHeight + 6
}

/// A row that's selected under the pointer, and opens on a click.
private struct Selectable: ViewModifier {
    let row: NewTabList.Row
    @Binding var selection: NewTabList.Row?
    let open: () -> Void

    func body(content: Content) -> some View {
        content
            .selection(selection == row, cornerRadius: 10)
            .contentShape(Rectangle())
            .onTapGesture(perform: open)
            .onHover { selection = $0 ? row : (selection == row ? nil : selection) }
    }
}

/// The ink of a hairline in the glass: the label color at 20% in Dark and 30% in Light, which keeps it about 1.6:1
/// against the glass beside it in both, and on the opaque backing. It's the label color itself rather than `.primary`,
/// which glass draws at about a quarter of its opacity.
struct HairlineInk: ShapeStyle {
    func resolve(in environment: EnvironmentValues) -> some ShapeStyle {
        Color(nsColor: .labelColor).opacity(environment.colorScheme == .dark ? 0.2 : 0.3)
    }
}

/// The line between a glass list's groups.
struct Hairline: View {
    /// The line and the room above and below it.
    static let height: CGFloat = 11
    /// What every hairline in the glass draws in, a list's or one between a capsule's parts.
    static var ink: HairlineInk { HairlineInk() }

    var body: some View {
        Capsule()
            .fill(Self.ink)
            .frame(height: 1)
            .padding(.horizontal, 8)
            .padding(.vertical, (Self.height - 1) / 2)
    }
}
