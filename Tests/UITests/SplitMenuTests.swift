import XCTest

/// Splits a terminal, maximizes it and closes it from its own right-click menu, which acts on the split clicked rather
/// than the one with focus and groups its items between separators, splits a page from its menu too, and maximizes and splits the page from its handle once
/// its grip grows.
final class SplitMenuTests: AppTestCase {

    func testSplittingAndMaximizingFromATerminalsMenu() throws {
        try launch()
        defer { app.terminate() }
        let first = run("echo one")
        let terminal = try XCTUnwrap(self.terminal(first), app.debugDescription)

        // The split's items come in three groups. A tab of one split has nothing to maximize, so Maximize Split shows
        // disabled, as the menu bar's does.
        terminal.rightClick()
        let lone = try groups(from: "Split Right")
        XCTAssertEqual(lone.titles, [["Split Right", "Split Down", "Split Right (Web)", "Split Down (Web)"],
                                     ["Maximize Split", "Mute Split"], ["Close Split"]], app.debugDescription)
        XCTAssertFalse(try XCTUnwrap(lone.items["Maximize Split"]).isEnabled,
                       "A tab of one split should show Maximize Split disabled.")
        save("split-menu-one", of: XCUIScreen.main)
        app.typeKey(.escape, modifierFlags: [])
        terminal.rightClick()
        try XCTUnwrap(shown("Split Right"), app.debugDescription).click()
        let second = run("echo two", notIn: [first])
        XCTAssertEqual(visibleTerminals().count, 2, app.debugDescription)
        save("split-menu")

        // The first terminal's menu maximizes the first, though the second has focus.
        try XCTUnwrap(self.terminal(first), app.debugDescription).rightClick()
        let two = try groups(from: "Split Right")
        XCTAssertEqual(two.titles[1], ["Maximize Split", "Mute Split"], app.debugDescription)
        XCTAssertTrue(try XCTUnwrap(two.items["Maximize Split"]).isEnabled, app.debugDescription)
        save("split-menu-two", of: XCUIScreen.main)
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

        // A page's handle waits at its top center as a grip, clear of the site's own navigation, and grows into its
        // buttons once the pointer rests on it. Maximize Split there fills the tab with the page, and Restore Split
        // brings the terminal back.
        let page = app.webViews.firstMatch, window = app.windows.firstMatch
        let maximize = window.buttons["Maximize Split"]
        page.coordinate(withNormalizedOffset: CGVector(dx: 0.3, dy: 0.6)).hover()
        Thread.sleep(forTimeInterval: 0.3)
        XCTAssertFalse(maximize.exists, "A page's handle should wait as its grip.")
        save("page-grip")
        grow(page.frame)
        XCTAssertTrue(wait { maximize.exists && maximize.isHittable }, app.debugDescription)
        XCTAssertEqual(window.buttons["Close Split"].frame.midX, page.frame.midX, accuracy: 70,
                       "The page's handle should sit at its center.")
        XCTAssertLessThan(maximize.frame.maxY, page.frame.midY, "The page's handle should sit at its top.")
        save("page-handle")
        press(maximize)
        XCTAssertTrue(wait { self.visibleTerminals().isEmpty }, "Maximize Split should fill the tab with the page.")
        grow(page.frame)
        let restore = window.buttons["Restore Split"]
        XCTAssertTrue(wait { restore.exists && restore.isHittable }, app.debugDescription)
        press(restore)
        XCTAssertTrue(wait { self.visibleTerminals().count == 1 }, "Restore Split should bring the terminal back.")

        // Split Down in the page's handle opens more of its kind, an empty page with the field open on it.
        grow(page.frame)
        let splitDown = window.buttons["Split Down"]
        XCTAssertTrue(wait { splitDown.exists && splitDown.isHittable }, app.debugDescription)
        press(splitDown)
        let field = window.textFields.firstMatch
        XCTAssertTrue(field.waitForExistence(timeout: 10), "Split Down on a page should open the field on a new page.")
        XCTAssertEqual(visibleTerminals().count, 1, "Split Down on a page shouldn't open a terminal.")
        save("page-split-down")
    }

    /// The open menu's items from `first` on, as groups of titles between separators, and each item by its title. A
    /// separator leaves room between the items around it, which is how the groups are told apart, whether or not
    /// accessibility lists the separator itself.
    private func groups(from first: String) throws -> (titles: [[String]], items: [String: XCUIElement]) {
        let shown = try XCTUnwrap(self.shown(first), app.debugDescription)
        let menu = try XCTUnwrap(app.menus.containing(NSPredicate(format: "title == %@", first)).allElementsBoundByIndex
            .first { $0.isHittable }, app.debugDescription)
        let items = menu.menuItems.allElementsBoundByIndex.filter { !$0.title.isEmpty }
        let start = try XCTUnwrap(items.firstIndex { $0.frame == shown.frame }, app.debugDescription)
        var titles: [[String]] = [[]], byTitle: [String: XCUIElement] = [:], last = shown.frame
        for item in items[start...] {
            if item.frame.minY - last.maxY > 4 { titles.append([]) }
            titles[titles.count - 1].append(item.title)
            byTitle[item.title] = item
            last = item.frame
        }
        return (titles, byTitle)
    }
}
