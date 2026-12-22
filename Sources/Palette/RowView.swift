import AppKit
import SwiftUI
import Thrush

/// A row: its icon, its title with the letters what's typed matched in bold, and a trailing detail in the glass's
/// secondary text, a toggle's checkmark or a theme's hues. A setting shows its value, a font draws in its own face with a
/// sample, and in a list of choices a slot at the end holds the checkmark of the one in use. The selected row sits on
/// a quiet fill of the label color, which keeps its text and icon as they are, so a tab's tint and mark and a theme's
/// hues still show. With Increase Contrast the fill is deeper and outlined.
struct RowView: View {
    let row: Palette.Row
    let isSelected: Bool
    /// Whether the row is the one in use, in a list of choices.
    let chosen: Bool?

    var body: some View {
        Group {
            if let setting = row.setting {
                SettingRow(setting: setting, title: row.shownTitle(), inPalette: true, isSelected: isSelected)
                    .accessibility(of: setting)
            } else {
                content
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel(row.title)
                    .accessibilityValue(row.spokenDetail ?? "")
            }
        }
        .padding(.horizontal, 10)
        .frame(height: Palette.rowHeight)
        .selection(isSelected, cornerRadius: 7)
        .contentShape(Rectangle())
        .accessibilityAddTraits(isSelected ? [.isButton, .isSelected] : .isButton)
    }

    private var content: some View {
        HStack(spacing: 8) {
            // A choice with no icon of its own, such as a font, starts at the row's edge.
            if row.icon != nil || chosen == nil {
                icon
                    .frame(width: 16, height: 16)
                    .foregroundStyle(.secondary)
            }
            Text(row.shownTitle(in: row.face()))
                .lineLimit(1)
                .foregroundStyle(.primary)
                .layoutPriority(1)
            Spacer(minLength: 12)
            RowDetail(row: row, isSelected: isSelected)
            if let chosen {
                Checkmark(isShown: chosen)
            }
        }
        .font(.system(size: 13))
    }

    @ViewBuilder private var icon: some View {
        switch row.icon {
        case .symbol(let name):
            Image(systemName: name).font(.system(size: 13, weight: .medium))
        case .image(let image):
            Image(nsImage: image).renderingMode(image.isTemplate ? .template : .original)
        case .tab(let tab):
            TabIcon(tab: tab)
        case nil:
            Color.clear
        }
    }
}

/// What a row shows at its end, in the palette and on a setting's page.
struct RowDetail: View {
    let row: Palette.Row
    let isSelected: Bool

    var body: some View {
        switch row.detail {
        case .text(let text):
            Text(text)
                .lineLimit(1)
                .truncationMode(.head)
                .foregroundStyle(.glassSecondary(onFill: isSelected))
        case .on:
            Image(systemName: "checkmark")
                .font(.system(size: 13, weight: .medium))
                .foregroundStyle(.secondary)
        case .hues(let theme):
            Hues(theme: theme)
        case .sample:
            // Enough of a font to tell two families apart before either is tried.
            Text("0O 1lI {} ->")
                .font(row.face())
                .lineLimit(1)
                .foregroundStyle(.glassSecondary(onFill: isSelected))
        case .cursor(let shape):
            CursorSample(shape: shape)
        // A setting's row draws its own value.
        case .setting, nil:
            EmptyView()
        }
    }
}

extension Palette.Row {
    /// The face the row's title draws in: its family's, or the system's at `weight` for any other row.
    func face(weight: Font.Weight = .regular) -> Font {
        guard case .sample(let family) = detail else { return .system(size: 13, weight: weight) }
        let font = family.isEmpty ? nil : NSFontManager.shared.font(withFamily: family, traits: [], weight: 5, size: 13)
        return Font(font ?? .monospacedSystemFont(ofSize: 13, weight: .regular))
    }

    /// The title, with the letters what's typed matched in bold, so a row shows why it's there.
    func shownTitle(in face: Font = .system(size: 13)) -> AttributedString {
        var title = AttributedString(self.title)
        guard !matched.isEmpty else { return title }
        let characters = title.characters
        for offset in matched where offset < characters.count {
            let start = characters.index(characters.startIndex, offsetBy: offset)
            title[start..<characters.index(after: start)].font = face.bold()
        }
        return title
    }
}

/// The 16 pt slot at the end of a choice's row, with `checkmark` on the one in use.
struct Checkmark: View {
    let isShown: Bool

    var body: some View {
        Image(systemName: "checkmark")
            .font(.system(size: 10, weight: .semibold))
            .foregroundStyle(.secondary)
            .frame(width: 16)
            .opacity(isShown ? 1 : 0)
    }
}

/// A cursor's shape as a terminal draws it at 13 pt in the theme's cursor color: a filled cell, a line along the cell's
/// bottom, or a bar at its leading edge.
struct CursorSample: View {
    let shape: Terminal.CursorShape
    private let settings = TerminalSettings()
    @Environment(\.displayScale) private var scale

    var body: some View {
        let cell = TerminalSettings.cell(size: 13, scale: scale)
        // A line is 2 pt thick, as the terminal draws it.
        Rectangle()
            .fill(Color(settings.theme(focused: true).cursor))
            .frame(width: shape == .bar ? 2 : cell.width, height: shape == .underline ? 2 : cell.height)
            .frame(width: cell.width, height: cell.height, alignment: shape == .bar ? .leading : .bottom)
    }
}

/// A theme's red, yellow, green, cyan, blue and magenta as 8 pt dots, in its colors for the panel's appearance.
struct Hues: View {
    let theme: Theme
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        HStack(spacing: 4) {
            ForEach([Tint.red, .yellow, .green, .cyan, .blue, .magenta], id: \.self) { tint in
                Circle().fill(tint.color(scheme, in: theme)).frame(width: 8, height: 8)
            }
        }
    }
}
