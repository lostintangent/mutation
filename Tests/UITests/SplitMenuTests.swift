import XCTest

/// Splits a terminal, maximizes it and closes it from its own right-click menu, which acts on the split clicked rather
/// than the one with focus, splits a page from its menu too, and maximizes the page from its controls in the strip.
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

        // A page's menu offers the same after WebKit's own items. Split Right beside it opens a terminal.
        app.typeText("site=$(mktemp -d); echo '<h1>Menu page</h1>' > $site/index.html; " +
                     "python3 -c 'import runpy, socket; socket.getfqdn = lambda name: name; " +
                     "runpy.run_module(\"http.server\", run_name=\"__main__\")' 8765 --bind 127.0.0.1 " +
                     "--directory $site 2> /dev/null &\n")
        Thread.sleep(forTimeInterval: 1)
        open("http://127.0.0.1:8765/")
        XCTAssertTrue(app.webViews.staticTexts["Menu page"].firstMatch.waitForExistence(timeout: 20), app.debugDescription)
        app.webViews.firstMatch.rightClick()
        try XCTUnwrap(shown("Split Right"), app.debugDescription).click()
        XCTAssertTrue(wait { self.visibleTerminals().count == 1 }, "Split Right should open a terminal beside the page.")
        save("split-menu-page")

        // A page draws nothing on itself, and its split's buttons sit with its controls in the strip once it has the
        // keyboard. Maximize Split there fills the tab with the page, and Restore Split brings the terminal back.
        let page = app.webViews.firstMatch, window = app.windows.firstMatch
        page.click()
        // On a row this short the page's controls show once the pointer comes to the strip.
        window.coordinate(withNormalizedOffset: CGVector(dx: 0.7, dy: 0)).withOffset(CGVector(dx: 0, dy: 26)).hover()
        let maximize = window.buttons["Maximize Split"]
        XCTAssertTrue(maximize.waitForExistence(timeout: 10), app.debugDescription)
        XCTAssertTrue(window.buttons["Close Split"].exists, app.debugDescription)
        save("page-split-buttons")
        maximize.click()
        XCTAssertTrue(wait { self.visibleTerminals().isEmpty }, "Maximize Split should fill the tab with the page.")
        let restore = window.buttons["Restore Split"]
        XCTAssertTrue(restore.waitForExistence(timeout: 10), app.debugDescription)
        restore.click()
        XCTAssertTrue(wait { self.visibleTerminals().count == 1 }, "Restore Split should bring the terminal back.")
    }
}
