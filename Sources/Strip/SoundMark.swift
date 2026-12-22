import AppKit
import SwiftUI

/// A tab's sound in a 16 pt square: four bars in its tint while a page in it plays, which ease down to dots as the
/// sound stops, or `speaker.slash.fill` while it's muted. The bars cross-fade with the symbol, and the square fades in
/// as it arrives.
struct SoundMark: View {
    let tab: Tab
    /// Whether the muted symbol takes the label color, on the selected tab and under the pointer.
    let isEmphasized: Bool
    @State private var isShown = false
    @Environment(\.colorScheme) private var scheme
    @Environment(\.accessibilityReduceMotion) private var reducesMotion

    var body: some View {
        let isPlaying = tab.isPlayingSound
        let isMuted = tab.isMuted
        ZStack {
            SoundBars(isPlaying: isPlaying, isMuted: isMuted, color: tab.shownColor?.color(scheme) ?? .accentColor,
                      reducesMotion: reducesMotion)
                .frame(width: 16, height: 16)
                .opacity(isMuted ? 0 : 1)
            Image(systemName: "speaker.slash.fill")
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(isEmphasized ? AnyShapeStyle(.primary.opacity(0.85)) : AnyShapeStyle(.secondary))
                .opacity(isMuted ? 1 : 0)
        }
        .frame(width: 16, height: 16)
        .opacity(isShown ? 1 : 0)
        .onAppear { withAnimation(.easeOut(duration: reducesMotion ? 0.15 : 0.2)) { isShown = true } }
    }
}

/// Four bars that Core Animation keeps moving while a tab's sound plays, so the app draws no frames of its own for as
/// long as the music lasts. Each grows from its middle and swings between a low and a high of its own, no two in the
/// same time, since WebKit says only whether a page plays, never how loud.
private struct SoundBars: NSViewRepresentable {
    let isPlaying: Bool
    /// Whether the sound stopped because the tab was muted, which drops the bars faster.
    let isMuted: Bool
    let color: Color
    let reducesMotion: Bool

    func makeNSView(context: Context) -> Bars { Bars() }

    func updateNSView(_ bars: Bars, context: Context) {
        bars.color = NSColor(color)
        bars.play(isPlaying, muted: isMuted, reducesMotion: reducesMotion)
    }

    final class Bars: NSView {
        /// Each bar's low and high in points, and how long it takes to swing from one to the other.
        private static let swings: [(low: Double, high: Double, duration: Double)] = [
            (5, 11, 0.36), (7, 14, 0.48), (5, 12, 0.42), (4, 9, 0.54),
        ]
        /// Where the bars stand with Reduce Motion.
        private static let still: [Double] = [7, 13, 9, 5]
        /// A bar's width, which is its height as a dot.
        private static let width = 2.5
        private static let gap = 1.5
        private let bars = (0..<4).map { _ in CALayer() }
        private var isPlaying: Bool?
        private var reducesMotion = false
        var color = NSColor.controlAccentColor {
            didSet { if color != oldValue { needsDisplay = true } }
        }

        init() {
            super.init(frame: CGRect(x: 0, y: 0, width: 16, height: 16))
            wantsLayer = true
            for bar in bars {
                bar.bounds = CGRect(x: 0, y: 0, width: Self.width, height: Self.width)
                bar.cornerRadius = Self.width / 2
                layer?.addSublayer(bar)
            }
        }

        required init?(coder: NSCoder) { nil }

        override var wantsUpdateLayer: Bool { true }
        override func hitTest(_ point: NSPoint) -> NSView? { nil }

        override func updateLayer() {
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            for bar in bars { bar.backgroundColor = color.cgColor }
            CATransaction.commit()
        }

        override func layout() {
            super.layout()
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            let span = 4 * Self.width + 3 * Self.gap
            for (index, bar) in bars.enumerated() {
                bar.position = CGPoint(x: bounds.midX - span / 2 + Self.width / 2 + Double(index) * (Self.width + Self.gap),
                                       y: bounds.midY)
            }
            CATransaction.commit()
        }

        /// A layer that leaves its window can lose its animations, so the bars start swinging again from where they are.
        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            guard window != nil, isPlaying == true, !reducesMotion, bars[0].animation(forKey: "swing") == nil else { return }
            isPlaying = nil
            play(true, muted: false, reducesMotion: false)
        }

        /// Raises the bars from where they are, each to its low in turn and from there swinging for as long as the sound
        /// plays, or eases them down to dots, faster as the tab mutes. With Reduce Motion they stand still.
        func play(_ playing: Bool, muted: Bool, reducesMotion: Bool) {
            guard playing != isPlaying || reducesMotion != self.reducesMotion else { return }
            let isFirst = isPlaying == nil
            isPlaying = playing
            self.reducesMotion = reducesMotion
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            for (index, bar) in bars.enumerated() {
                let height = bar.presentation()?.bounds.height ?? bar.bounds.height
                bar.removeAllAnimations()
                if reducesMotion {
                    bar.bounds.size.height = Self.still[index]
                } else if playing {
                    let swing = Self.swings[index]
                    bar.bounds.size.height = swing.low
                    let start = bar.convertTime(CACurrentMediaTime(), from: nil) + 0.06 * Double(index)
                    let rise = Self.animation(from: height, to: swing.low, duration: 0.25, .easeOut)
                    rise.beginTime = start
                    rise.fillMode = .backwards
                    bar.add(rise, forKey: "rise")
                    let swinging = Self.animation(from: swing.low, to: swing.high, duration: swing.duration, .easeInEaseOut)
                    swinging.beginTime = start + 0.25
                    swinging.autoreverses = true
                    swinging.repeatCount = .infinity
                    bar.add(swinging, forKey: "swing")
                } else {
                    bar.bounds.size.height = Self.width
                    if !isFirst {
                        bar.add(Self.animation(from: height, to: Self.width, duration: muted ? 0.12 : 0.4, .easeInEaseOut),
                                forKey: "fall")
                    }
                }
            }
            CATransaction.commit()
        }

        private static func animation(from: Double, to: Double, duration: Double,
                                      _ timing: CAMediaTimingFunctionName) -> CABasicAnimation {
            let animation = CABasicAnimation(keyPath: "bounds.size.height")
            animation.fromValue = from
            animation.toValue = to
            animation.duration = duration
            animation.timingFunction = CAMediaTimingFunction(name: timing)
            return animation
        }
    }
}
