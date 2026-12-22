import SwiftUI

/// The glass list under the location field: a row for each location, and the selected one on the palette's quiet fill.
/// Up and Down move the selection, so the pointer only shows a row's buttons.
struct LocationList: View {
    let rows: [Location]
    let selection: Int?
    let open: (Location) -> Void
    let toggle: (Location) -> Void
    let forget: (Location) -> Void
    @State private var hovered: URL?

    var body: some View {
        VStack(spacing: 0) {
            ForEach(Array(rows.enumerated()), id: \.element.url) { index, row in
                LocationRow(location: row, showsButtons: index == selection || hovered == row.url,
                            toggle: toggle, forget: forget)
                    .selection(index == selection, cornerRadius: 10)
                    .contentShape(Rectangle())
                    .onTapGesture { open(row) }
                    .onHover { hovered = $0 ? row.url : (hovered == row.url ? nil : hovered) }
            }
        }
        .glassList()
    }
}

/// A location in a glass list: its kind's symbol, its text, a page's title, and a star that keeps it as a favorite. The
/// star shows on favorites, and on a row that shows its buttons, where a recent also shows the xmark that forgets it.
struct LocationRow: View {
    let location: Location
    let showsButtons: Bool
    let toggle: (Location) -> Void
    let forget: (Location) -> Void

    var body: some View {
        let workspace = Workspace.shared
        let isFavorite = workspace.isFavorite(location.url)
        HStack(spacing: 8) {
            Image(systemName: Symbol.of(location))
                .frame(width: 16)
                .foregroundStyle(.secondary)
            Text(location.text)
                .font(.system(size: 13, weight: .medium))
                .lineLimit(1)
                .truncationMode(.middle)
                .layoutPriority(1)
            Text(location.isFolder ? "New terminal here" : location.title ?? "")
                .foregroundStyle(.glassSecondary(onFill: showsButtons))
                .lineLimit(1)
            Spacer(minLength: 4)
            if showsButtons, !isFavorite, workspace.recents.contains(where: { $0.url == location.url }) {
                ForgetButton { forget(location) }
            }
            Button { toggle(location) } label: {
                Image(systemName: isFavorite ? "star.fill" : "star")
                    .frame(width: 20, height: 20)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .foregroundStyle(.secondary)
            .opacity(isFavorite || showsButtons ? 1 : 0)
            .accessibilityLabel(isFavorite ? "Remove from Favorites" : "Add to Favorites")
        }
        .padding(.horizontal, 8)
        .frame(height: 30)
    }
}

/// The xmark that forgets a recent, on a faint circle under the pointer.
private struct ForgetButton: View {
    let action: () -> Void
    @State private var isHovered = false

    var body: some View {
        Button(action: action) {
            Image(systemName: "xmark")
                .font(.system(size: 10, weight: .semibold))
                .frame(width: 20, height: 20)
                .background { if isHovered { Circle().fill(.primary.opacity(0.12)) } }
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .foregroundStyle(.secondary)
        .onHover { isHovered = $0 }
        .accessibilityLabel("Remove from Recents")
    }
}
