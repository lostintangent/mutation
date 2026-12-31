import SwiftUI
import Thrush

/// A window's strip over its tabs' splits, on the system's material. Every tab stays in the hierarchy, so a hidden
/// tab's terminals stay current, and only the shown one takes clicks. Each tab's canvas joins the hierarchy on a
/// display frame of its own, so no frame builds more than one tab's views: a new tab's on the frame after it opens, and
/// a restored tab's after the window's first frame, the selected tab ahead of the rest. Until the selected tab's
/// canvas joins, the window keeps showing the tab it showed, and a window's only tab joins at once, so no frame shows a
/// blank canvas.
struct WindowContent: View {
    let controller: WindowController
    /// The tabs whose canvases are in the hierarchy. A window opens with its selected tab's alone.
    @State private var joined: Set<UUID>
    /// The tab the window shows while the selected tab waits to join, the one the selection left.
    @State private var leaving: UUID?
    /// Joins the waiting tabs, one on each frame of the window's display.
    @State private var clock: FrameClock?
    private var window: Window { controller.model }

    init(controller: WindowController) {
        self.controller = controller
        _joined = State(initialValue: [controller.model.selection])
    }

    var body: some View {
        ZStack(alignment: .top) {
            WindowMaterial()
            // Each canvas runs up under the strip, and the terminal keeps its grid below it.
            TabLayout {
                // The body reads no tab's selection, so a switch reruns only the two canvases it changes.
                ForEach(window.tabs.filter { joined.contains($0.id) || window.tabs.count == 1 }) { tab in
                    TabCanvas(tab: tab, controller: controller, isLeaving: tab.id == leaving)
                        .transition(.identity)
                }
                // A window whose only tab is in hand shows nothing.
                if let torn = controller.strip.torn, torn == window.selection { EmptyCanvas(covers: false) }
            }
            FloatView(controller: controller)
            Strip(controller: controller)
        }
        .ignoresSafeArea()
        .background { SelectedTab(controller: controller, joined: joined, leaving: $leaving) }
        // The tabs a window restores start joining once its first frame has drawn.
        .task { afterFirstFrame(in: controller.window) { startJoining() } }
        .onDisappear { clock?.attach(to: nil) }
        .onChange(of: window.tabs.map(\.id)) { _, tabs in
            // A closed tab leaves, so it joins again if it reopens.
            if joined.contains(where: { !tabs.contains($0) }) { joined.formIntersection(tabs) }
            if tabs.contains(where: { !joined.contains($0) }) { startJoining() }
        }
        // A selection that moves to a waiting tab joins it on the next frame.
        .onChange(of: leaving) { _, leaving in
            if leaving != nil { startJoining() }
        }
        .asksBeforeClosing(in: window)
    }

    /// Joins the waiting tabs on the display's next frames, one a frame. A window no one can see draws no frames, so
    /// its tabs join a turn apart instead. One behind the lock screen is still ordered in, so its tabs wait a moment
    /// for a frame before they join without one, and a split the CLI opens there while no one's at the Mac starts its
    /// shell.
    private func startJoining() {
        if clock == nil { clock = FrameClock { _ in joinNext() } }
        guard let clock, !clock.isRunning else { return }
        if !clock.isAttached { clock.attach(to: controller.window?.contentView) }
        guard clock.isAttached, controller.window?.isVisible == true else { return joinApart() }
        clock.start()
        let waiting = joined.count
        Task {
            try? await Task.sleep(for: .milliseconds(250))
            guard clock.isRunning, joined.count == waiting else { return }
            clock.attach(to: nil)
            joinApart()
        }
    }

    private func joinApart() {
        Task { while (try? await Task.sleep(for: .milliseconds(1))) != nil, joinNext() {} }
    }

    /// Joins the selected tab if it waits, or else the first tab in the strip that does, and returns whether any still
    /// wait. The tab the selection left hides as the selected one joins.
    private func joinNext() -> Bool {
        let waiting = window.tabs.filter { !joined.contains($0.id) }
        guard let next = waiting.first(where: { $0.id == window.selection }) ?? waiting.first else { return false }
        joined.insert(next.id)
        if next.id == window.selection { leaving = nil }
        return waiting.count > 1
    }

    /// A tab's splits, which show and take clicks only while the tab is selected. A hidden tab keeps the size it was
    /// last laid out at, or the shown tab's as it joins, so resizing the window lays out only the tab that shows, and
    /// it catches up as it shows.
    private struct TabCanvas: View {
        let tab: Tab
        let controller: WindowController
        /// Whether the selection left this tab for one that waits to join, which this one stands in for until then.
        let isLeaving: Bool

        var body: some View {
            let isShown = (tab.isSelected || isLeaving) && tab.id != controller.strip.torn
            let held = isShown ? nil
                : controller.motion(of: tab).size ?? controller.motion(of: controller.model.selectedTab).size
            SplitsView(tab: tab, isActive: isShown, controller: controller)
                .frame(width: held?.width, height: held?.height)
                // A tab draws as one group, so its views keep a container of their own as it hides and shows. Without
                // one, each change of opacity moves them into or out of a container, and every move lays out the
                // window again.
                .compositingGroup()
                // The canvas changes in the frame the selection does, even inside a motion's animation. No opacity
                // also hides a tab from VoiceOver, and an `.accessibilityHidden(false)` on the shown tab would bring
                // back what its views hide.
                .animation(nil) { $0.opacity(isShown ? 1 : 0) }
                .allowsHitTesting(isShown)
                .zIndex(isShown ? 1 : 0)
        }
    }

    /// What the selected tab gives its window: its title, which the Window menu and Mission Control show, and the
    /// keyboard, which its focused split takes as its canvas joins. A selection that moves to a tab still waiting to
    /// join leaves the tab it left showing until then.
    private struct SelectedTab: View {
        let controller: WindowController
        let joined: Set<UUID>
        @Binding var leaving: UUID?

        var body: some View {
            let tab = controller.model.selectedTab
            Color.clear
                .navigationTitle(tab.shownTitle)
                .onChange(of: FocusTarget(tab: tab.id, split: controller.model.focused.id)) { old, target in
                    if old.tab != target.tab {
                        leaving = joined.contains(target.tab) ? nil : joined.contains(old.tab) ? old.tab : leaving
                    }
                    // A tab being renamed keeps the keyboard in its title's field.
                    if controller.model.renaming != target.tab { controller.keyboard.focus(target.split, after: old.split) }
                }
        }

        private struct FocusTarget: Equatable {
            let tab: UUID
            let split: UUID
        }
    }

    /// Lays every tab's canvas at the window's top leading corner, as big as the window, which a hidden tab's own
    /// size overrides. Unlike a ZStack, it asks no tab where its edges are, so a frame that adds, shows or resizes a
    /// tab doesn't walk every hidden tab's views to align them.
    private struct TabLayout: Layout {
        func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
            proposal.replacingUnspecifiedDimensions()
        }

        func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
            for subview in subviews {
                subview.place(at: bounds.origin, anchor: .topLeading, proposal: ProposedViewSize(bounds.size))
            }
        }
    }
}
