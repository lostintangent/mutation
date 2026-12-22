import SwiftUI

/// The glass over the half of a canvas a drop would take, washed with the tab's tint as a selected tab is, with the
/// split's icon and title at its center, or its icon alone where the title doesn't fit.
struct Slab: View {
    let motion: SplitsMotion
    let tab: Tab
    @Environment(\.colorScheme) private var scheme

    /// The slab where the motion has it. It reads the motion in a body of its own, so the slab gliding to another edge
    /// or landing updates only the slab, rather than every canvas and divider of the tab.
    var body: some View {
        if let slab = motion.slab {
            glass(slab.split, tint: tab.shownColor)
                .frame(width: slab.frame.width, height: slab.frame.height)
                .opacity(slab.isLanding ? 0 : 1)
                .offset(x: slab.frame.minX, y: slab.frame.minY)
                .animation(.easeOut(duration: SplitsMotion.slabLanding), value: slab.isLanding)
                .id(slab.id)
                .transition(Motion.reducesMotion ? .opacity : .opacity.combined(with: .scale(scale: 0.96)))
        }
    }

    private func glass(_ split: Split, tint: Tint?) -> some View {
        let shape = RoundedRectangle(cornerRadius: 10, style: .continuous)
        return ViewThatFits(in: .horizontal) {
            HStack(spacing: 8) {
                SplitIcon(split: split, tint: tint, size: 20)
                Text(split.title)
                    .font(.system(size: 15, weight: .medium))
                    .lineLimit(1)
            }
            SplitIcon(split: split, tint: tint, size: 20)
        }
        .padding(12)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(shape.fill((tint?.color(scheme) ?? .clear).opacity(scheme == .dark ? 0.16 : 0.10)))
        .surface(shape)
        .shadow(color: .black.opacity(0.2), radius: 16, y: 6)
    }
}
