import AppKit
import Testing
import Thrush
@testable import Mutation

/// A window lays out only the tab that shows, and a hidden tab catches up as it shows.
@MainActor struct WindowContentTests {
    @Test func aHiddenTabKeepsItsSizeUntilItShows() async throws {
        let tab = Tab(.terminal()), hidden = Tab(.terminal())
        let window = Window(tabs: [tab, hidden])
        window.selection = tab.id
        let controller = WindowController(window: window)
        let nsWindow = try #require(controller.window)
        let size = try #require(nsWindow.contentView).frame.size
        let wider = CGSize(width: size.width + 200, height: size.height)
        // The hidden tab joins the window a turn after the selected one, at the selected one's size.
        #expect(await settles { controller.motion(of: hidden).size == size })

        nsWindow.setContentSize(wider)
        #expect(await settles { controller.motion(of: tab).size == wider })
        #expect(controller.motion(of: hidden).size == size)

        window.selection = hidden.id
        #expect(await settles { controller.motion(of: hidden).size == wider })
        nsWindow.close()
    }

    /// A closed terminal's client goes with its tab, and takes its history along.
    @Test func aClosedTerminalLetsItsClientGo() async throws {
        let window = Window(tabs: [Tab(.terminal())])
        let controller = WindowController(window: window)
        weak var client: TerminalClient?
        func open() {
            let split = Split.terminal()
            client = split.client
            window.insert(Tab(split))
        }
        open()
        #expect(await settles { controller.motion(of: window.selectedTab).size != nil })
        _ = window.remove(window.selectedTab)
        // A window that isn't on screen draws no frames, so its strip's motion plays out here.
        #expect(await settles {
            while controller.strip.step(1.0 / 60) {}
            return client == nil
        })
        controller.close()
    }

    /// A terminal's grid starts right under the strip in every frame of a motion that carries its canvas up under the
    /// strip, as maximizing the split below another does, rather than running up under the strip and back.
    @Test func aGridStaysUnderTheStripAsItsCanvasRisesUnderIt() async throws {
        let top = Split.terminal(), bottom = Split.terminal()
        let tab = Tab(top)
        tab.insert(bottom, beside: top.id, on: .vertical)
        let controller = WindowController(window: Window(tabs: [tab]))
        let nsWindow = try #require(controller.window)
        let content = try #require(nsWindow.contentView)
        func grids(_ view: NSView) -> [CGRect] {
            view.layer is CAMetalLayer ? [view.convert(view.bounds, to: content)] : view.subviews.flatMap(grids)
        }
        #expect(await settles { grids(content).count == 2 })
        tab.focus = bottom.id
        tab.isMaximized = true
        let motion = controller.motion(of: tab)
        var highest = CGFloat.infinity
        for _ in 0..<60 {
            content.layoutSubtreeIfNeeded()
            highest = min(highest, grids(content).map(\.minY).min() ?? .infinity)
            guard motion.step(1 / 60) else { break }
        }
        #expect(highest >= StripMotion.height - 0.5, "A grid ran \(StripMotion.height - highest) pt up under the strip.")
        nsWindow.close()
    }
}
