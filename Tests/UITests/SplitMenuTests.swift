import XCTest

/// Splits a terminal, maximizes it and closes it from its own right-click menu, which acts on the split clicked rather
/// than the one with focus, splits a page from its menu too, and maximizes and splits the page from its handle once
/// its grip grows.
final class SplitMenuTests: AppTestCase {

    func testSplittingAndMaximizingFromATerminalsMenu() throws {
        try launch()
        defer { app.terminate() }
        let first = run("echo one")
        let terminal = try XCTUnwrap(self.terminal(first), app.debugDescription)

        terminal.rightClick()
        try XCTUnwrap(shown("Split Right"), app.debugDescription).click()
        let second = run("echo two", notIn: [first])
        XCTAssertEqual(visibleTerminals().count, 2, app.debugDescription)
        save("split-menu")

        // The first terminal's menu maximizes the first, though the second has focus.
        try XCTUnwrap(self.terminal(first), app.debugDescription).rightClick()
        try XCTUnwrap(shown("Maximize Split"), app.debugDescription).click()
        XCTAssertTrue(wait { self.visibleTerminals().count == 1 && self.terminal(first) != nil },
                      "Maximize Split should fill the tab with the split clicked. \(app.debugDescription)")
        try XCTUnwrap(self.terminal(first), app.debugDescription).rightClick()
        try XCTUnwrap(shown("Restore Split"), app.debugDescription).click()
        XCTAssertTrue(wait { self.visibleTerminals().count == 2 && self.terminal(second) != nil },
                      "Restore Split should bring the other split back. \(app.debugDescription)")
        // Close Split closes the split clicked, and the other takes the tab.
        try XCTUnwrap(self.terminal(first), app.debugDescription).rightClick()
        try XCTUnwrap(shown("Close Split"), app.debugDescription).click()
        XCTAssertTrue(wait { self.visibleTerminals().count == 1 && self.terminal(first) == nil && self.terminal(second) != nil },
                      "Close Split should close the split clicked. \(app.debugDescription)")

        // A page's menu offers the same after WebKit's own items, with the other kind's, so Split Right (Terminal) opens
        // a terminal beside it.
        app.typeText("site=$(mktemp -d); echo '<h1>Menu page</h1>' > $site/index.html; " +
                     "python3 -c 'import runpy, socket; socket.getfqdn = lambda name: name; " +
                     "runpy.run_module(\"http.server\", run_name=\"__main__\")' 8765 --bind 127.0.0.1 " +
                     "--directory $site 2> /dev/null &\n")
        Thread.sleep(forTimeInterval: 1)
        open("http://127.0.0.1:8765/")
        XCTAssertTrue(app.webViews.staticTexts["Menu page"].firstMatch.waitForExistence(timeout: 20), app.debugDescription)
        app.webViews.firstMatch.rightClick()
        try XCTUnwrap(shown("Split Right (Terminal)"), app.debugDescription).click()
        XCTAssertTrue(wait { self.visibleTerminals().count == 1 },
                      "Split Right (Terminal) should open a terminal beside the page.")
        save("split-menu-page")

        // A page's handle waits at its top center as a grip, clear of a site's own controls in its corner, and grows
        // into its buttons once the pointer rests on it. Maximize Split there fills the tab with the page, and Restore
        // Split brings the terminal back.
        let page = app.webViews.firstMatch, window = app.windows.firstMatch
        let maximize = window.buttons["Maximize Split"]
        page.coordinate(withNormalizedOffset: CGVector(dx: 0.3, dy: 0.6)).hover()
        Thread.sleep(forTimeInterval: 0.3)
        XCTAssertFalse(maximize.exists, "A page's handle should wait as its grip.")
        save("page-grip")
        grow(page)
        XCTAssertTrue(wait { maximize.exists && maximize.isHittable }, "A rest on the grip should grow it. \(app.debugDescription)")
        XCTAssertEqual(window.buttons["Close Split"].frame.midX, page.frame.midX, accuracy: 70,
                       "The page's handle should sit at its center.")
        XCTAssertLessThan(maximize.frame.maxY, page.frame.midY, "The page's handle should sit at its top.")
        save("page-handle")
        press(maximize)
        XCTAssertTrue(wait { self.visibleTerminals().isEmpty }, "Maximize Split should fill the tab with the page.")
        grow(page)
        let restore = window.buttons["Restore Split"]
        XCTAssertTrue(wait { restore.exists && restore.isHittable }, app.debugDescription)
        press(restore)
        XCTAssertTrue(wait { self.visibleTerminals().count == 1 }, "Restore Split should bring the terminal back.")

        // Split Down in the page's handle opens more of its kind, an empty page with the field open on it.
        grow(page)
        let splitDown = window.buttons["Split Down"]
        XCTAssertTrue(wait { splitDown.exists && splitDown.isHittable }, app.debugDescription)
        press(splitDown)
        let field = window.textFields.firstMatch
        XCTAssertTrue(field.waitForExistence(timeout: 10), "Split Down on a page should open the field on a new page.")
        XCTAssertEqual(visibleTerminals().count, 1, "Split Down on a page shouldn't open a terminal.")
        save("page-split-down")
    }

    /// Moves the pointer in a page so its grip shows, 5 pt below the strip at the page's top center, and rests it on
    /// the grip so it grows into the handle.
    private func grow(_ page: XCUIElement) {
        page.coordinate(withNormalizedOffset: CGVector(dx: 0.3, dy: 0.6)).hover()
        Thread.sleep(forTimeInterval: 0.3)
        let window = app.windows.firstMatch
        window.coordinate(withNormalizedOffset: .zero)
            .withOffset(CGVector(dx: page.frame.midX - window.frame.minX, dy: 52 + 5 + 9)).hover()
    }

    /// Rests the pointer on a handle's button until the handle knows it's there, and presses it.
    private func press(_ button: XCUIElement) {
        button.hover()
        Thread.sleep(forTimeInterval: 0.3)
        XCTAssertTrue(wait { button.exists && button.isHittable }, "The handle should stay. \(app.debugDescription)")
        button.click()
    }
}
