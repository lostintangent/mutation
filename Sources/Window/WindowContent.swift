import SwiftUI
import Thrush

/// A window's strip over its tabs' splits, on the system's material. Every tab stays in the hierarchy, so a hidden
/// tab's terminals stay current, and only the selected one shows and takes clicks. A window opens with only its
/// selected tab, so it shows and takes keys without waiting for every tab it restores, and the hidden tabs join after
/// it, each in a turn of its own.
struct WindowContent: View {
    let window: Window
    let controller: WindowController
    /// The hidden tabs that have joined the hierarchy since the window opened, or nil once every tab has.
    @State private var joined: Set<UUID>? = []

    var body: some View {
        ZStack(alignment: .top) {
            WindowMaterial()
            // Each canvas runs up under the strip, and the terminal keeps its grid below it.
            TabLayout {
                // Once every tab has joined, the body reads no tab's selection, so a switch reruns only the two
                // canvases it changes.
                ForEach(window.tabs.filter { (joined?.contains($0.id) ?? true) || $0.isSelected }) { tab in
                    TabCanvas(window: window, tab: tab, controller: controller)
                        .transition(.identity)
                }
                // A window whose only tab is in hand shows nothing.
                if let torn = controller.strip.torn, torn == window.selection { EmptyCanvas(covers: false) }
            }
            Strip(window: window, motion: controller.strip, controller: controller)
        }
        .ignoresSafeArea()
        .background { SelectedTab(window: window, controller: controller) }
        .task {
            joined?.insert(window.selection)
            for tab in window.tabs where joined?.contains(tab.id) == false {
                // A key or a frame waits for one tab at most. A window that closes stops adding them.
                guard (try? await Task.sleep(for: .milliseconds(1))) != nil else { return }
                joined?.insert(tab.id)
            }
            joined = nil
        }
        // A tab shown before its turn stays once it hides again.
        .onChange(of: joined == nil ? nil : window.selection) { _, selection in
            if let selection { joined?.insert(selection) }
        }
        .asksBeforeClosing(in: window)
    }

    /// A tab's splits, which show and take clicks only while the tab is selected. A hidden tab keeps the size it was
    /// last laid out at, or the shown tab's as it joins, so resizing the window lays out only the tab that shows, and
    /// it catches up as it shows.
    private struct TabCanvas: View {
        let window: Window
        let tab: Tab
        let controller: WindowController

        var body: some View {
            let isSelected = tab.isSelected && tab.id != controller.strip.torn
            let held = isSelected ? nil
                : controller.motion(of: tab).size ?? controller.motion(of: window.selectedTab).size
            SplitsView(window: window, tab: tab, isActive: isSelected, controller: controller)
                .frame(width: held?.width, height: held?.height)
                // A tab draws as one group, so its views keep a container of their own as it hides and shows. Without
                // one, each change of opacity moves them into or out of a container, and every move lays out the
                // window again.
                .compositingGroup()
                // The canvas changes in the frame the selection does, even inside a motion's animation. No opacity
                // also hides a tab from VoiceOver, and an `.accessibilityHidden(false)` on the shown tab would bring
                // back what its views hide.
                .animation(nil) { $0.opacity(isSelected ? 1 : 0) }
                .allowsHitTesting(isSelected)
                .zIndex(isSelected ? 1 : 0)
        }
    }

    /// What the selected tab gives its window: its title, which the Window menu and Mission Control show, and the
    /// keyboard, which its focused split takes.
    private struct SelectedTab: View {
        let window: Window
        let controller: WindowController

        var body: some View {
            let tab = window.selectedTab
            Color.clear
                .navigationTitle(tab.shownTitle)
                .onChange(of: FocusTarget(tab: tab.id, split: tab.focus), initial: true) { old, target in
                    // A tab being renamed keeps the keyboard in its title's field.
                    if window.renaming != target.tab { controller.focus(target.split, after: old.split) }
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
