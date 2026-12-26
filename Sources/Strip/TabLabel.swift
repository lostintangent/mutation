import AppKit
import SwiftUI
import Thrush

/// What a tab shows: its icon or mark, its title, which fades out at its end when it doesn't fit, its sound, and the
/// number ⌘ selects it with at its trailing end, or the field that renames it. A pinned tab shows its icon alone, and
/// its sound in the icon's place when no mark has it.
struct TabLabel: View {
    let tab: Tab
    let isPinned: Bool
    let isSelected: Bool
    let showsClose: Bool
    var isRenaming = false
    var shortcut: Int?
    var isHovered = false
    /// Whether the pointer is on the sound button, which shows its circle.
    var circlesSound = false
    /// Whether the sound stopped under 2.4 s ago, which leaves the bars as dots, so the quiet between two songs never
    /// blinks them away.
    @State private var lingers = false
    @Environment(\.accessibilityReduceMotion) private var reducesMotion

    var body: some View {
        let showsSound = tab.isPlayingSound || tab.isMuted || lingers
        HStack(spacing: 6) {
            icon(showsSound: isPinned && showsSound).accessibilityHidden(true)
            if isRenaming {
                TitleField(tab: tab)
            } else if !isPinned {
                title.fadesOut()
                    .frame(maxWidth: shortcut == nil && !showsSound ? nil : .infinity, alignment: .leading)
                if tab.isMaximized {
                    Image(systemName: Symbol.maximize)
                        .font(.system(size: 9, weight: .semibold))
                        .foregroundStyle(.secondary)
                }
                if showsSound {
                    SoundMark(tab: tab, isEmphasized: isSelected || isHovered)
                        .background {
                            if circlesSound { Circle().fill(.primary.opacity(0.12)).frame(width: 22, height: 22) }
                        }
                        .transition(.opacity)
                }
                if let shortcut {
                    Text(verbatim: "⌘\(shortcut)")
                        .font(.system(size: 12))
                        .monospacedDigit()
                        .foregroundStyle(.tertiary)
                        .fixedSize()
                        .transition(.opacity)
                }
            }
        }
        .padding(.horizontal, isPinned ? 0 : 9)
        // A shortcut fades as its tab narrows past the width that shows it and widens back.
        .animation(.easeOut(duration: 0.1), value: shortcut == nil)
        // Muting and unmuting cross-fade, and a tab that plays nothing as it unmutes fades its symbol out alone.
        .animation(.easeOut(duration: 0.15), value: tab.isMuted)
        .onChange(of: tab.isPlayingSound) { played, plays in
            if played, !plays, !tab.isMuted { lingers = true }
        }
        .task(id: lingers && !tab.isPlayingSound) {
            guard lingers, !tab.isPlayingSound else { return }
            try? await Task.sleep(for: .seconds(2.4))
            guard !Task.isCancelled else { return }
            withAnimation(.easeOut(duration: reducesMotion ? 0.15 : 0.25)) { lingers = false }
        }
    }

    private var title: some View {
        Text(tab.shownTitle)
            .font(.system(size: 13, weight: isSelected ? .medium : .regular))
            .lineLimit(1)
            .foregroundStyle(isSelected ? Self.selectedTitle : Self.title)
    }

    private static let selectedTitle = AnyShapeStyle(.primary)
    /// The secondary label color reads under 4.5:1 on the strip's glass, so a tab that isn't selected takes more of
    /// the label's.
    private static let title = AnyShapeStyle(Color(nsColor: .labelColor).opacity(0.72))

    @ViewBuilder private func icon(showsSound: Bool) -> some View {
        if showsClose {
            Image(systemName: "xmark")
                .font(.system(size: 9, weight: .bold))
                .foregroundStyle(.primary.opacity(0.8))
                .frame(width: 16, height: 16)
                .background(Circle().fill(.primary.opacity(0.12)))
        } else {
            TabIcon(tab: tab, showsSound: showsSound, isEmphasized: isSelected || isHovered)
        }
    }
}

/// A tab's icon, as the strip and the palette show it: a program's progress, a mark, a dot when output arrived unseen,
/// a pinned tab's sound, or its focused split's kind.
struct TabIcon: View {
    let tab: Tab
    var showsSound = false
    /// Whether the muted symbol takes the label color, on the selected tab and under the pointer.
    var isEmphasized = false
    /// A symbol in the split's icon's place, such as the chevron a tucked float's sliver points back with.
    var symbol: String?
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        if let progress = tab.focused.client?.progress {
            ProgressRing(progress: progress, tint: tab.shownTint?.color(scheme) ?? .accentColor)
        } else {
            let unseen = tab.hasUnseenOutput
            let mark = tab.mark
            ZStack {
                if let mark {
                    MarkIcon(mark: mark).id(mark)
                } else if unseen {
                    ActivityDot(tint: tab.shownTint?.color(scheme) ?? .accentColor)
                } else if showsSound {
                    SoundMark(tab: tab, isEmphasized: isEmphasized)
                } else if let symbol {
                    Image(systemName: symbol)
                        .font(.system(size: 13, weight: .medium))
                        .foregroundStyle(.primary.opacity(0.7))
                } else {
                    SplitIcon(split: tab.focused, tint: tab.shownTint)
                }
            }
            .animation(.easeOut(duration: 0.2), value: unseen)
            .animation(.easeOut(duration: 0.2), value: mark)
            .animation(.easeOut(duration: 0.2), value: showsSound)
        }
    }
}

/// A program's progress as a 12 pt ring that fills clockwise, red for an error and turning while indeterminate.
private struct ProgressRing: View {
    let progress: TerminalProgress
    let tint: Color
    @State private var turns = false
    @Environment(\.colorScheme) private var scheme
    @Environment(\.accessibilityReduceMotion) private var reducesMotion

    var body: some View {
        let red = Tint.red.color(scheme)
        let indeterminate = progress.state == .indeterminate
        let spins = indeterminate && !reducesMotion
        ZStack {
            Circle().stroke(.primary.opacity(0.16), lineWidth: 2)
            Circle()
                .trim(from: 0, to: indeterminate ? 0.3 : Double(progress.percent) / 100)
                .stroke(progress.state == .error ? red : tint, style: StrokeStyle(lineWidth: 2, lineCap: .round))
                .rotationEffect(.degrees(-90 + (spins && turns ? 360 : 0)))
                .animation(spins ? .linear(duration: 1).repeatForever(autoreverses: false) : nil, value: turns)
        }
        .frame(width: 12, height: 12)
        .frame(width: 16, height: 16)
        .opacity(progress.state == .paused ? 0.5 : 1)
        // A ring that turns indeterminate after it appeared starts turning then.
        .onChange(of: spins, initial: true) { _, spins in turns = spins }
    }
}

/// What happened in a tab nobody was looking at, in its icon's place: a failed command, the bell or a long command that
/// finished. It grows in as it arrives, and a bell swings twice. With Reduce Motion it fades in and the bell holds still.
private struct MarkIcon: View {
    let mark: Split.Mark
    @State private var swings = 0
    @Environment(\.colorScheme) private var scheme
    @Environment(\.accessibilityReduceMotion) private var reducesMotion

    var body: some View {
        let (symbol, tint): (String, Tint) = switch mark {
        case .failed: ("exclamationmark.circle.fill", .red)
        case .bell: ("bell.fill", .yellow)
        case .finished: ("checkmark.circle.fill", .green)
        }
        Image(systemName: symbol)
            .font(.system(size: 13, weight: .semibold))
            .foregroundStyle(tint.color(scheme))
            .keyframeAnimator(initialValue: 0.0, trigger: swings) { view, angle in
                view.rotationEffect(.degrees(angle), anchor: .top)
            } keyframes: { _ in
                // 12° each way twice in 0.4 s.
                CubicKeyframe(12, duration: 0.08)
                CubicKeyframe(-12, duration: 0.08)
                CubicKeyframe(12, duration: 0.08)
                CubicKeyframe(-12, duration: 0.08)
                CubicKeyframe(0, duration: 0.08)
            }
            .frame(width: 16, height: 16)
            .transition(reducesMotion ? .opacity : .scale(scale: 0.6).combined(with: .opacity))
            .onAppear { if mark == .bell, !reducesMotion { swings += 1 } }
    }
}

extension Split.Mark {
    /// The mark's name, as VoiceOver reads it.
    var name: String {
        switch self {
        case .failed: "Failed"
        case .bell: "Bell"
        case .finished: "Finished"
        }
    }
}

/// The mark of output that arrived in a tab nobody was looking at, a plain dot in the tint in its icon's place, as an
/// unread message has. It grows in as it arrives, or fades in with Reduce Motion.
private struct ActivityDot: View {
    let tint: Color
    @Environment(\.accessibilityReduceMotion) private var reducesMotion

    var body: some View {
        Circle()
            .fill(tint)
            .frame(width: 7, height: 7)
            .frame(width: 16, height: 16)
            .transition(reducesMotion ? .opacity : .scale(scale: 0.6).combined(with: .opacity))
    }
}

/// A split's kind: a prompt in its tab's tint for a terminal, or a globe for a page.
struct SplitIcon: View {
    let split: Split
    let tint: Tint?
    /// The icon's side, which its symbol scales with.
    var size: CGFloat = 16
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        switch split.content {
        case .terminal:
            Image(systemName: "chevron.right")
                .font(.system(size: 10.5 * size / 16, weight: .heavy))
                .foregroundStyle(tint.map { AnyShapeStyle($0.color(scheme)) } ?? AnyShapeStyle(.secondary))
                .frame(width: size, height: size)
        case .page(let page):
            PageIcon(page: page, size: size)
        }
    }
}

/// A page's icon with rounded corners, or a globe until it has one.
struct PageIcon: View {
    let page: Page
    var size: CGFloat = 16

    var body: some View {
        Group {
            if let icon = page.icon {
                // A square favicon with a background of its own would read as a block on the glass.
                Image(nsImage: icon).resizable().interpolation(.high).aspectRatio(contentMode: .fit)
                    .clipShape(RoundedRectangle(cornerRadius: 3.5 * size / 16, style: .continuous))
            } else {
                Image(systemName: "globe").font(.system(size: 12.5 * size / 16, weight: .medium))
                    .foregroundStyle(.secondary)
            }
        }
        .frame(width: size, height: size)
    }
}

extension View {
    /// Shows a line of text whole, or fades it out at its end where it doesn't fit.
    func fadesOut() -> some View {
        ViewThatFits(in: .horizontal) {
            fixedSize()
            fixedSize()
                .frame(minWidth: 0, maxWidth: .infinity, alignment: .leading)
                .clipped()
                .mask(LinearGradient(stops: [.init(color: .black, location: 0.8), .init(color: .clear, location: 1)],
                                     startPoint: .leading, endPoint: .trailing))
        }
    }
}
