import AppKit
import Testing
import Thrush
@testable import Mutation

/// The window gives the keyboard to the split its tab focuses, and the focus follows the keyboard back.
@MainActor struct FocusTests {
    let a = UUID(), b = UUID(), c = UUID(), d = UUID()

    @Test func theFocusFollowsTheKeyboardIntoTheSelectedTabsSplits() async throws {
        // The hidden tab's splits sit right where the selected tab's do.
        let tab = Tab(terminal(a)), hidden = Tab(terminal(c))
        tab.insert(terminal(b), beside: a, on: .horizontal)
        hidden.insert(terminal(d), beside: c, on: .horizontal)
        let window = Window(tabs: [tab, hidden])
        window.selection = tab.id
        let controller = WindowController(window: window)
        let nsWindow = try #require(controller.window)
        let content = try #require(nsWindow.contentView)
        let left = CGPoint(x: content.frame.width / 4, y: content.frame.height / 3)
        #expect(await settles { (nsWindow.firstResponder as? NSView).map { $0.convert($0.bounds, to: nil).minX } ?? 0 > left.x * 2 })
        let visible = try #require(keyboard(at: left, in: content))
        func keyboards(_ view: NSView) -> [NSView] {
            (view.acceptsFirstResponder && view.convert(view.bounds, to: nil).contains(left) ? [view] : [])
                + view.subviews.flatMap(keyboards)
        }
        func hiddenKeyboard() -> NSView? {
            keyboards(content).first { $0 !== visible && !$0.isDescendant(of: visible) && !visible.isDescendant(of: $0) }
        }
        // The hidden tab joins the window a turn after the selected one.
        #expect(await settles { hiddenKeyboard() != nil })
        let behind = try #require(hiddenKeyboard())

        nsWindow.makeFirstResponder(behind)
        #expect(tab.focus == b)
        nsWindow.makeFirstResponder(visible)
        #expect(tab.focus == a)
        #expect(hidden.focus == d)

        // On its way to a split, the keyboard goes elsewhere only with a click.
        tab.focus = b
        controller.keyboard.focus(b)
        nsWindow.makeFirstResponder(visible)
        #expect(tab.focus == b)
        controller.keyboard.follow(onClick: true)
        #expect(tab.focus == a)
        try await Task.sleep(for: .milliseconds(100))
        #expect(nsWindow.firstResponder === visible)
        nsWindow.close()
    }

    @Test func theSplitTakingAClosingSplitsSpaceTakesTheKeyboardAsTheyMove() async throws {
        // The hidden tab's split sits right where the one left behind starts.
        let tab = Tab(terminal(a)), hidden = Tab(terminal(c))
        tab.insert(terminal(b), beside: a, on: .horizontal)
        let window = Window(tabs: [tab, hidden])
        window.selection = tab.id
        let controller = WindowController(window: window)
        let nsWindow = try #require(controller.window)
        let content = try #require(nsWindow.contentView)
        func keyboard(at x: CGFloat) -> NSView? { self.keyboard(at: CGPoint(x: x, y: content.frame.height / 3), in: content) }
        #expect(await settles { (nsWindow.firstResponder as? NSView).map { $0.convert($0.bounds, to: nil).minX } ?? 0 > 0 })
        let left = try #require(keyboard(at: content.frame.width / 4))
        let closing = try #require(keyboard(at: content.frame.width * 3 / 4))
        #expect(nsWindow.firstResponder === closing)

        _ = tab.remove(b)
        #expect(await settles { nsWindow.firstResponder === left })
        // The closing split's canvas stays until its neighbor has crossed it, unless motion is reduced.
        #expect(closing.window === nsWindow || Motion.reducesMotion)
        nsWindow.close()
    }

    @Test func thePaletteKeepsTheKeyboardAsTheSplitItsOverCloses() async throws {
        let tab = Tab(terminal(a))
        tab.insert(terminal(b), beside: a, on: .horizontal)
        let window = Window(tabs: [tab])
        window.selection = tab.id
        let controller = WindowController(window: window)
        let nsWindow = try #require(controller.window)
        let content = try #require(nsWindow.contentView)
        func keyboard(at x: CGFloat) -> NSView? { self.keyboard(at: CGPoint(x: x, y: content.frame.height / 3), in: content) }
        #expect(await settles { (nsWindow.firstResponder as? NSView).map { $0.convert($0.bounds, to: nil).minX } ?? 0 > 0 })
        let left = try #require(keyboard(at: content.frame.width / 4))
        let palette = controller.palette
        palette.toggle()
        #expect(await settles { palette.hasKeyboard })

        // The focused split closes, as it does when its program ends, and the palette keeps the keyboard.
        _ = tab.remove(b)
        try await Task.sleep(for: .milliseconds(50))
        #expect(palette.isOpen && palette.hasKeyboard)

        // Closing the palette gives the keyboard to the split left, not to the closing one on its way out.
        palette.cancel()
        #expect(await settles { nsWindow.firstResponder === left })
        nsWindow.close()
    }

    @Test func theSelectedTabTakesTheKeyboardHoweverLateItsViewsArrive() async throws {
        let other = Tab(terminal(a)), tab = Tab(terminal(b))
        let window = Window(tabs: [other, tab])
        window.selection = tab.id
        let controller = WindowController(window: window)
        let nsWindow = try #require(controller.window)
        let content = try #require(nsWindow.contentView)
        func shown() -> NSView? { keyboard(at: CGPoint(x: content.frame.width / 4, y: content.frame.height / 3), in: content) }
        #expect(await settles { shown() != nil && nsWindow.firstResponder === shown() })

        // A window that isn't on screen keeps its terminals' sizes, as a hidden tab does, so the shown tab's terminal
        // outgrows its split as the window shrinks.
        nsWindow.setContentSize(CGSize(width: 700, height: 500))
        for _ in 0..<10 { try await Task.sleep(for: .milliseconds(10)); nsWindow.layoutIfNeeded() }
        window.selection = other.id
        #expect(await settles { nsWindow.layoutIfNeeded(); return nsWindow.firstResponder === shown() })
        window.selection = tab.id
        #expect(await settles { nsWindow.layoutIfNeeded(); return nsWindow.firstResponder === shown() })

        // The tab's views reach the window well after its split asks for the keyboard, and the other tab's terminal
        // arrives first and takes the keyboard, as a terminal does when nothing holds it.
        let hosting = try #require(content.subviews.first)
        hosting.removeFromSuperview()
        controller.keyboard.focus(b)
        try await Task.sleep(for: .seconds(1.5))
        content.addSubview(hosting, positioned: .below, relativeTo: nil)
        #expect(await settles { nsWindow.firstResponder === shown() })
        nsWindow.close()
    }

    @Test func aKeyTypedAsANewTabOpensReachesItsTerminal() async throws {
        // Each time the key passes the app's monitors on its way to a view, the view with the keyboard then.
        var reached: [NSResponder?] = []
        let monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
            MainActor.assumeIsolated { if event.characters == "q" { reached.append(event.window?.firstResponder) } }
            return event
        }
        defer { monitor.map(NSEvent.removeMonitor) }
        let window = Window(tabs: [Tab(terminal(a))])
        let controller = WindowController(window: window)
        let nsWindow = try #require(controller.window)
        let content = try #require(nsWindow.contentView)
        func shown() -> NSView? { keyboard(at: CGPoint(x: content.frame.width / 2, y: content.frame.height / 3), in: content) }
        let old = try #require(await settles { shown() != nil && nsWindow.firstResponder === shown() } ? shown() : nil)

        // The new tab's canvas joins a frame after the tab opens, so the frame that opens it still shows the old tab,
        // and a key typed then waits for the new terminal.
        window.insert(Tab(terminal(b)), at: window.tabs.count)
        content.layoutSubtreeIfNeeded()
        #expect(shown() === old)
        let key = try #require(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [],
                                                timestamp: ProcessInfo.processInfo.systemUptime,
                                                windowNumber: nsWindow.windowNumber, context: nil, characters: "q",
                                                charactersIgnoringModifiers: "q", isARepeat: false, keyCode: 12))
        NSApp.sendEvent(key)
        let new = try #require(await settles { content.layoutSubtreeIfNeeded(); return shown() !== old } ? shown() : nil)
        #expect(await settles { reached.last.flatMap { $0 } === new })
        #expect(reached.filter { $0 === new }.count == 1)
        nsWindow.close()
    }

    @Test func aKeyTypedInASplitUnderAnotherReachesIt() async throws {
        var reached: [NSResponder?] = []
        let monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
            MainActor.assumeIsolated { if event.characters == "q" { reached.append(event.window?.firstResponder) } }
            return event
        }
        defer { monitor.map(NSEvent.removeMonitor) }
        let tab = Tab(terminal(a))
        tab.insert(terminal(b), beside: a, on: .vertical)
        tab.insert(terminal(c), beside: b, on: .vertical)
        tab.focus = a
        let controller = WindowController(window: Window(tabs: [tab]))
        let nsWindow = try #require(controller.window)
        let content = try #require(nsWindow.contentView)
        func shown(at y: CGFloat) -> NSView? { keyboard(at: CGPoint(x: content.frame.width / 2, y: y), in: content) }
        let top = try #require(await settles { nsWindow.firstResponder === shown(at: content.frame.height * 0.8) }
            ? shown(at: content.frame.height * 0.8) : nil)
        // The first split takes half the tab, and the two below it a quarter each.
        let view = try #require(shown(at: content.frame.height * 3 / 8))
        #expect(view !== top)

        // A click gives the middle split's terminal the keyboard, and the tab's focus follows it there.
        nsWindow.makeFirstResponder(view)
        controller.keyboard.follow(onClick: true)
        #expect(tab.focus == b)
        try await Task.sleep(for: .milliseconds(100))
        let key = try #require(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [],
                                                timestamp: ProcessInfo.processInfo.systemUptime,
                                                windowNumber: nsWindow.windowNumber, context: nil, characters: "q",
                                                charactersIgnoringModifiers: "q", isARepeat: false, keyCode: 12))
        NSApp.sendEvent(key)
        #expect(await settles { reached.last.flatMap { $0 } === view })
        nsWindow.close()
    }

    private func terminal(_ id: UUID) -> Split {
        Split(id: id, content: .terminal(TerminalClient(url: URL(string: "ws://127.0.0.1:1")!, id: id.uuidString)))
    }

    private func settles(_ condition: () -> Bool) async -> Bool {
        for _ in 0..<300 where !condition() { try? await Task.sleep(for: .milliseconds(10)) }
        return condition()
    }

    /// The view on top at a point in the window that takes the keyboard.
    private func keyboard(at point: CGPoint, in content: NSView) -> NSView? {
        var view = content.hitTest(point)
        while let candidate = view, !candidate.acceptsFirstResponder { view = candidate.superview }
        return view
    }
}
