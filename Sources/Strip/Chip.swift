import SwiftUI

/// A tab or split in hand, lifted onto its own glass as it leaves its place, so what it passes doesn't show through.
struct Chip<Label: View>: View {
    let tint: Tint?
    var width = StripMotion.tabWidth
    var alignment = Alignment.leading
    /// How far it has lifted, from 0 in its place to 1 in hand.
    var lift = 1.0
    @ViewBuilder let label: Label

    var body: some View {
        label
            .frame(width: width, height: StripMotion.tabHeight, alignment: alignment)
            .background {
                ZStack {
                    Color.clear.surface(Capsule()).opacity(lift)
                    TabFill(to: tint)
                }
            }
            .shadow(color: .black.opacity(0.28 * lift), radius: 10, y: 5)
    }
}

/// The fill of a selected tab: white inside the glass, as a segmented control's selected segment, washed with a tint.
struct TabFill: View {
    var from: Tint?
    var to: Tint?
    var wash = 1.0
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        let dark = scheme == .dark
        let strength = dark ? 0.16 : 0.10
        Capsule()
            .fill(.white.opacity(dark ? 0.17 : 0.92))
            .overlay(Capsule().fill((from?.color(scheme) ?? .clear).opacity(strength * (1 - wash))))
            .overlay(Capsule().fill((to?.color(scheme) ?? .clear).opacity(strength * wash)))
            .overlay(Capsule().strokeBorder(.black.opacity(dark ? 0 : 0.07), lineWidth: 0.5))
            .shadow(color: .black.opacity(dark ? 0.25 : 0.16), radius: dark ? 1.5 : 2, y: dark ? 0.5 : 1)
    }
}
