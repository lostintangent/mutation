import AppKit
import XCTest

/// Takes Mutation through its tabs, splits and web tabs with real keys and clicks, then quits and opens it
/// again to see the same terminals come back.
final class WorkspaceTests: AppTestCase {

    func testTabsSplitsAndPages() throws {
        try launch()
        defer { app.terminate() }
        let window = app.windows.firstMatch
        var first = run("echo one")
        save("launch")

        // ⌘D splits right and ⇧⌘D splits down, each giving its new terminal the keyboard.
        app.typeKey("d", modifierFlags: .command)
        let second = run("echo two", notIn: [first])
        app.typeKey("d", modifierFlags: [.command, .shift])
        let third = run("echo three", notIn: [first, second])
        XCTAssertEqual(visibleTerminals().count, 3)
        save("splits")

        // In the split you're in, the handle goes once the pointer rests off it, out of the way of what you type, and
        // shows while the pointer rests on its place. Anywhere in a split you're not in shows that one's.
        let focused = frame(of: third), rest = frame(of: second)
        let closeSplit = window.buttons["Close Split"]
        point(x: focused.midX, y: focused.midY).hover()
        Thread.sleep(forTimeInterval: 1.5)
        XCTAssertFalse(closeSplit.exists, "The focused split's handle should go once the pointer rests.")
        save("handles-rest")
        save("divider-rest")
        point(x: focused.maxX - 62, y: focused.minY + 17).hover()
        XCTAssertTrue(wait { closeSplit.exists && closeSplit.isHittable },
                      "The pointer on the focused split's handle should show it.")
        save("handles-hover")
        point(x: rest.midX, y: rest.midY).hover()
        XCTAssertTrue(wait { closeSplit.exists && closeSplit.isHittable },
                      "Anywhere in another split should show its handle.")
        XCTAssertEqual(closeSplit.frame.maxX, rest.maxX, accuracy: 30, "The handle should be the hovered split's.")
        XCTAssertLessThan(closeSplit.frame.maxY, rest.midY, "The handle should be in the hovered split's top.")
        save("handle-unfocused")

        // Only the strip's empty row moves the window. A drag from a terminal's top row, under the toolbar's band,
        // stays in the split, and a double-click on the strip zooms the window and a second puts it back.
        let before = window.frame, canvas = self.frame(of: second)
        for start in [point(x: canvas.midX, y: canvas.minY + 5), point(x: canvas.minX + 40, y: canvas.minY + 12)] {
            start.click(forDuration: 0.2, thenDragTo: start.withOffset(CGVector(dx: 60, dy: 40)), withVelocity: .slow,
                        thenHoldForDuration: 0.1)
            XCTAssertEqual(window.frame, before, "A drag in a split shouldn't move the window.")
        }
        let strip = point(x: (window.buttons["New Tab"].frame.maxX + before.maxX) / 2, y: before.minY + 26)
        strip.click(forDuration: 0.2, thenDragTo: strip.withOffset(CGVector(dx: 60, dy: 40)), withVelocity: .slow,
                    thenHoldForDuration: 0.1)
        XCTAssertTrue(wait { self.near(window.frame, before.offsetBy(dx: 60, dy: 40)) },
                      "A drag on the strip should move the window. \(window.frame) from \(before)")
        let moved = window.frame
        point(x: (window.buttons["New Tab"].frame.maxX + moved.maxX) / 2, y: moved.minY + 26).doubleClick()
        XCTAssertTrue(wait { window.frame.width > moved.width }, "A double-click on the strip should zoom the window.")
        save("zoomed")
        let zoomed = window.frame
        point(x: (window.buttons["New Tab"].frame.maxX + zoomed.maxX) / 2, y: zoomed.minY + 26).doubleClick()
        XCTAssertTrue(wait { self.near(window.frame, moved) }, "A second double-click should put the window back.")

        // ⌥⌘← moves the keyboard to the split on the left.
        app.typeKey(.leftArrow, modifierFlags: [.command, .option])
        first = run("echo left", in: first)

        // The menu's Find takes ⌘F to the terminal with the keyboard, whose find bar Esc puts away.
        app.typeKey("f", modifierFlags: .command)
        let find = window.searchFields.firstMatch
        XCTAssertTrue(find.waitForExistence(timeout: 10), "⌘F should show the terminal's find bar. \(app.debugDescription)")
        app.typeKey(.escape, modifierFlags: [])
        XCTAssertTrue(find.waitForNonExistence(timeout: 10), "Esc should put the find bar away.")

        // Dragging the divider moves it with the pointer, and a double-click evens it. Both hold the divider a quarter
        // of the way down, clear of where the right column's divider meets it.
        let left = frame(of: first)
        let edge = divider(after: left)
        // Within its reach a divider lights, and where dividers meet they all do.
        edge.hover()
        Thread.sleep(forTimeInterval: 0.4)
        save("divider-hover")
        edge.click(forDuration: 0.2, thenDragTo: edge.withOffset(CGVector(dx: 120, dy: 0)), withVelocity: .slow,
                   thenHoldForDuration: 0.1)
        XCTAssertEqual(frame(of: first).width, left.width + 120, accuracy: 2, "The divider should follow the pointer.")
        save("dragged")
        divider(after: frame(of: first)).doubleClick()
        XCTAssertTrue(wait { abs(self.frame(of: first).width - self.frame(of: second).width) <= 2 },
                      "A double-click should even the divider.")
        // ⌃⌘→ gives the focused split one column more, which takes less than a column's width of the divider, and
        // VoiceOver reads the divider as a stepper with the columns on each side.
        let stepper = window.descendants(matching: .any)
            .matching(NSPredicate(format: "label == 'Divider' AND value CONTAINS 'columns left'")).firstMatch
        func columnsLeft() -> Int? { (stepper.value as? String)?.split(separator: " ").first.flatMap { Int($0) } }
        let even = frame(of: first).width, columns = try XCTUnwrap(columnsLeft(), app.debugDescription)
        app.typeKey(.rightArrow, modifierFlags: [.command, .control])
        XCTAssertTrue(wait { (1...10).contains(self.frame(of: first).width - even) && columnsLeft() == columns + 1 },
                      "⌃⌘→ should move the divider a column. \(even) pt and \(columns) columns became "
                          + "\(frame(of: first).width) pt and \(stepper.value ?? "no value")")
        save("stepped")

        // Where the right column's divider meets the middle one, a drag moves both and a double-click evens both.
        let width = frame(of: first).width, row = rowY(between: second, and: third)
        let corner = point(x: frame(of: first).maxX + 0.5, y: row)
        corner.hover()
        Thread.sleep(forTimeInterval: 0.4)
        save("divider-junction")
        corner.click(forDuration: 0.2, thenDragTo: corner.withOffset(CGVector(dx: -80, dy: 60)), withVelocity: .slow,
                     thenHoldForDuration: 0.1)
        XCTAssertEqual(frame(of: first).width, width - 80, accuracy: 2, "The corner should move the column.")
        XCTAssertEqual(rowY(between: second, and: third), row + 60, accuracy: 2, "The corner should move the row.")
        save("corner")
        point(x: frame(of: first).maxX + 0.5, y: rowY(between: second, and: third)).doubleClick()
        XCTAssertTrue(wait {
            abs(self.frame(of: first).width - self.frame(of: second).width) <= 2
                && abs(self.rowY(between: second, and: third) - row) <= 2
        }, "A double-click where dividers meet should even both.")

        // Dropping a split by its handle on the inner part of another's edge moves it there with the keyboard, and
        // leaves the window where it is, and a drop in the middle of a canvas puts it back.
        let target = frame(of: third), placed = window.frame
        handle(of: first).click(forDuration: 0.2, thenDragTo: point(x: target.maxX - target.width / 4, y: target.midY),
                                withVelocity: .slow, thenHoldForDuration: 0.3)
        XCTAssertTrue(wait {
            let moved = self.frame(of: first), beside = self.frame(of: third)
            return moved.minX >= beside.maxX && moved.minY >= self.frame(of: second).maxY
                && abs(moved.width - beside.width) <= 2
        }, "The split should take the trailing half of the one it was dropped on.")
        XCTAssertEqual(window.frame, placed, "Moving a split shouldn't move the window.")
        save("moved")
        first = run("echo moved", in: first)
        let arranged = [first, second, third].map { frame(of: $0) }
        let middle = frame(of: second)
        handle(of: first).click(forDuration: 0.2, thenDragTo: point(x: middle.midX, y: middle.midY),
                                withVelocity: .slow, thenHoldForDuration: 0.3)
        Thread.sleep(forTimeInterval: 0.5)
        XCTAssertEqual([first, second, third].map { frame(of: $0) }, arranged,
                       "A drop in the middle of a canvas should change nothing.")

        // Nearer the window's edge, the same edge of the split above puts it beside the whole stack, at full height.
        let above = frame(of: second)
        handle(of: first).click(forDuration: 0.2, thenDragTo: point(x: above.maxX - 12, y: above.midY),
                                withVelocity: .slow, thenHoldForDuration: 0.3)
        XCTAssertTrue(wait {
            let moved = self.frame(of: first)
            return moved.minX >= self.frame(of: second).maxX && moved.minX >= self.frame(of: third).maxX
                && abs(moved.minY - self.frame(of: second).minY) <= 2 && abs(moved.maxY - self.frame(of: third).maxY) <= 2
        }, "The split should take the trailing half of the whole stack.")
        save("beside-stack")

        // ⌘T opens a tab with its own terminal, and ⌘1 comes back to the first with its keyboard where it was.
        app.typeKey("t", modifierFlags: .command)
        let tab = run("echo tab", notIn: [first, second, third])
        XCTAssertEqual(visibleTerminals().count, 1, "Only the selected tab's splits should show.")
        save("tab")

        // The handle's buttons act on their own split: Split Down splits this tab of one split, which has nothing to
        // maximize, and the new split's Close Split closes it. Each is the split you're in, so the pointer rests on its
        // handle's place, where it stays.
        let single = frame(of: tab)
        point(x: single.maxX - 20, y: single.minY + 17).hover()
        let splitDown = window.buttons["Split Down"]
        XCTAssertTrue(splitDown.waitForExistence(timeout: 5), app.debugDescription)
        XCTAssertFalse(window.buttons["Maximize Split"].exists, "A tab of one split has nothing to maximize.")
        save("handle")
        splitDown.hover()
        Thread.sleep(forTimeInterval: 0.5)
        save("handle-button")
        press(splitDown, reachingFrom: point(x: single.maxX - 20, y: single.minY + 17))
        XCTAssertTrue(wait { self.visibleTerminals().count == 2 }, "Split Down in the handle should split the tab.")
        let lower = try XCTUnwrap(visibleTerminals().map(\.frame).max { $0.minY < $1.minY })
        point(x: lower.maxX - 62, y: lower.minY + 17).hover()
        let close = window.buttons["Close Split"]
        XCTAssertTrue(wait { close.exists && close.isHittable }, app.debugDescription)
        save("handle-below")
        press(close, reachingFrom: point(x: lower.maxX - 62, y: lower.minY + 17))
        XCTAssertTrue(wait { self.visibleTerminals().count == 1 && self.terminal(tab) != nil },
                      "Close Split in the handle should close its own split.")
        app.typeKey("1", modifierFlags: .command)
        first = run("echo back", in: first)

        // ⌘W closes the focused split, and ⇧⌘T brings back the same terminal.
        app.typeKey("w", modifierFlags: .command)
        XCTAssertTrue(wait { self.visibleTerminals().count == 2 }, "⌘W should close the focused split.")
        save("closed")
        app.typeKey("t", modifierFlags: [.command, .shift])
        XCTAssertTrue(wait { self.visibleTerminals().count == 3 }, "⇧⌘T should reopen the split.")
        first = run("echo again", in: first)
        save("reopened")

        // A ⌘-click on a local link opens it in a web tab beside the terminal's tab.
        let page = try XCTUnwrap(ProcessInfo.processInfo.environment["MUTATION_PAGE"])
        app.typeText("printf '\\e]8;;\(page)\\e\\\\Local page\\e]8;;\\e\\\\\\n'\n")
        let link = app.links["Local page"]
        XCTAssertTrue(link.waitForExistence(timeout: 10), app.debugDescription)
        XCUIElement.perform(withKeyModifiers: .command) {
            link.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).click()
        }
        XCTAssertTrue(app.webViews.firstMatch.waitForExistence(timeout: 10), "A ⌘-click should open a web tab.")
        XCTAssertTrue(app.staticTexts["Mutation page"].waitForExistence(timeout: 10), app.debugDescription)
        save("page")
        // Quitting and opening again restores the windows, tabs and splits, attached to the same terminals.
        app.terminate()
        app.launch()
        XCTAssertTrue(app.webViews.firstMatch.waitForExistence(timeout: 20), "The web tab should come back selected.")
        app.typeKey("1", modifierFlags: .command)
        XCTAssertTrue(wait(timeout: 20) { self.visibleTerminals().count == 3 }, app.debugDescription)
        for marker in [first, second, third] {
            XCTAssertTrue(wait(timeout: 20) { self.terminal(marker) != nil },
                          "The terminal that printed \(marker) should come back.")
        }
        save("restored")
        app.typeKey("3", modifierFlags: .command)
        XCTAssertTrue(wait(timeout: 20) { self.terminal(tab) != nil }, "The other tab's terminal should come back.")
        save("restored-tab")

        // In full screen the strip keeps the top of the screen with nothing over it, and the grid stays under it, even
        // as the menu bar comes down.
        app.windows.firstMatch.buttons["_XCUI:FullScreenWindow"].click()
        XCTAssertTrue(wait { self.app.windows.firstMatch.frame.minY == 0 }, "The window should fill the screen.")
        Thread.sleep(forTimeInterval: 1)
        XCTAssertEqual(frame(of: tab).minY, 52, accuracy: 1, "The grid should start under the strip.")
        app.windows.firstMatch.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0)).hover()
        Thread.sleep(forTimeInterval: 1.5)
        save("full-screen-menu", of: XCUIScreen.main)
        XCTAssertEqual(frame(of: tab).minY, 52, accuracy: 1, "The menu bar shouldn't move the grid.")
        app.windows.firstMatch.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.6)).hover()
        Thread.sleep(forTimeInterval: 1.5)
        let newTab = app.windows.firstMatch.buttons["New Tab"]
        XCTAssertTrue(newTab.isHittable, "New Tab should take clicks in full screen. \(app.debugDescription)")
        newTab.click()
        run("echo full", notIn: [first, second, third, tab])
        save("full-screen", of: XCUIScreen.main)
    }

    /// Where the terminal that printed a marker sits, or nowhere once it's gone.
    private func frame(of marker: String) -> CGRect { terminal(marker)?.frame ?? .zero }

    /// A point on the divider at a split's trailing edge, a quarter of the way down it.
    private func divider(after split: CGRect) -> XCUICoordinate {
        point(x: split.maxX + 0.5, y: split.minY + split.height / 4)
    }

    /// The middle of the row divider between the terminal above and the one below.
    private func rowY(between above: String, and below: String) -> CGFloat {
        (frame(of: above).maxY + frame(of: below).minY) / 2
    }

    /// The handle in the top trailing corner of a terminal's split in a tab of several, at the hairline between its
    /// buttons, once the pointer has rested there for it to show.
    private func handle(of marker: String) -> XCUICoordinate {
        let frame = self.frame(of: marker)
        let grip = point(x: frame.maxX - 62, y: frame.minY + 17)
        grip.hover()
        let close = app.windows.firstMatch.buttons["Close Split"]
        XCTAssertTrue(wait { close.exists && close.isHittable }, "The handle should show. \(app.debugDescription)")
        return grip
    }

    /// Shows a split's handle with the pointer at `reach`, then rests the pointer on one of its buttons until it shows
    /// there and presses it. A press that comes before the handle knows the pointer is on it goes to the terminal.
    private func press(_ button: XCUIElement, reachingFrom reach: XCUICoordinate) {
        reach.hover()
        XCTAssertTrue(wait { button.exists && button.isHittable }, "The handle should show. \(app.debugDescription)")
        button.hover()
        XCTAssertTrue(wait { button.exists && button.isHittable }, "The handle should show. \(app.debugDescription)")
        button.click()
    }

    private func point(x: CGFloat, y: CGFloat) -> XCUICoordinate {
        let window = app.windows.firstMatch
        return window.coordinate(withNormalizedOffset: .zero)
            .withOffset(CGVector(dx: x - window.frame.minX, dy: y - window.frame.minY))
    }

    private func near(_ frame: CGRect, _ other: CGRect) -> Bool {
        [frame.minX - other.minX, frame.minY - other.minY, frame.width - other.width, frame.height - other.height]
            .allSatisfy { abs($0) <= 2 }
    }
}
