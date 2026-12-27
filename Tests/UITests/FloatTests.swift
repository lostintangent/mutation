import XCTest

/// Floats a split with ⌥⌘F into the window's bottom trailing corner, where it stays over another tab, takes the
/// keyboard with ⌥⌘ and an arrow and gives it back the same way, tucks away past the window's edge and shows again,
/// and goes back beside the split it left from Put Back in its handle. Then a page floats.
final class FloatTests: AppTestCase {

    func testFloatingASplitAndPuttingItBack() throws {
        try launch()
        defer { app.terminate() }
        let window = app.windows.firstMatch
        let first = run("echo one")
        app.typeKey("d", modifierFlags: .command)
        let second = run("echo two", notIn: [first])
        let beside = restingFrame(of: try XCTUnwrap(terminal(second), app.debugDescription))

        // The focused split floats, and the keyboard goes to the split that took its room, so the float starts out
        // being watched.
        app.typeKey("f", modifierFlags: [.command, .option])
        let corner = restingFrame(of: try XCTUnwrap(terminal(second), app.debugDescription))
        XCTAssertEqual(corner.maxX, window.frame.maxX - 8, accuracy: 2, "The float should sit 8 pt inside the window.")
        XCTAssertEqual(corner.maxY, window.frame.maxY - 8, accuracy: 2, "The float should sit 8 pt above its bottom.")
        XCTAssertLessThanOrEqual(corner.width, 401, "The float should be at most 400 pt wide.")
        XCTAssertTrue(wait { self.terminal(first)?.frame.width ?? 0 > window.frame.width - 20 },
                      "The split left should fill the tab. \(app.debugDescription)")
        run("echo three", in: first)
        save("float")

        // A new tab keeps the float over it. ⌥⌘→ reaches the float past the tab's trailing edge, and the float's text
        // takes the keys, then ⌥⌘← gives the keyboard back.
        app.typeKey("t", modifierFlags: .command)
        let third = run("echo four", notIn: [first, second])
        XCTAssertNil(terminal(first), "The first tab's split should be out of sight.")
        let over = try XCTUnwrap(terminal(second), "The float should stay over the new tab. \(app.debugDescription)")
        XCTAssertEqual(over.frame.minX, corner.minX, accuracy: 1, "The float should keep its corner over the new tab.")
        XCTAssertEqual(over.frame.minY, corner.minY, accuracy: 1, "The float should keep its corner over the new tab.")
        app.typeKey(.rightArrow, modifierFlags: [.command, .option])
        run("echo five", in: second)
        save("float-keyboard")
        app.typeKey(.leftArrow, modifierFlags: [.command, .option])
        run("echo six", in: third)

        // Back in the first tab, Put Back in the float's handle returns it beside the split it left.
        app.typeKey("[", modifierFlags: [.command, .shift])
        XCTAssertTrue(wait { self.terminal(first) != nil }, app.debugDescription)

        // Dragged by its row past the window's trailing edge, the float becomes its sliver in hand, and let go it tucks
        // away until the 24 pt sliver shows there. A rest on the sliver hangs its tab's title card beside it, and a
        // click on it shows the float in its corner again.
        let held = CGPoint(x: corner.minX + 60, y: corner.minY - 14)
        let row = window.coordinate(withNormalizedOffset: .zero)
            .withOffset(CGVector(dx: held.x - window.frame.minX, dy: held.y - window.frame.minY))
        let past = row.withOffset(CGVector(dx: window.frame.maxX + 40 - held.x, dy: 0))
        row.click(forDuration: 0.2, thenDragTo: past, withVelocity: .default, thenHoldForDuration: 0.3)
        let show = window.buttons["Show"]
        XCTAssertTrue(wait { show.exists && abs(show.frame.maxX - window.frame.maxX) <= 1
                          && abs(show.frame.width - 24) <= 1 },
                      "A float dragged past the edge should tuck away into a 24 pt sliver. \(app.debugDescription)")
        show.hover()
        let card = app.helpTags.firstMatch
        XCTAssertTrue(card.waitForExistence(timeout: 10),
                      "A rest on the sliver should show its card. \(app.debugDescription)")
        XCTAssertEqual(card.frame.maxX, show.frame.minX - 6, accuracy: 1, "The card should hang beside the sliver.")
        XCTAssertEqual(card.frame.midY, show.frame.midY, accuracy: 2, "The card should hang by the sliver's middle.")
        save("float-tucked")
        show.click()
        // The float slides back into its corner, and its terminal can't be reached until it's in the window.
        XCTAssertTrue(wait { !show.exists && self.terminal(second) != nil },
                      "A click on the sliver should show the float. \(app.debugDescription)")
        let shown = restingFrame(of: try XCTUnwrap(terminal(second), app.debugDescription))
        XCTAssertEqual(shown.maxX, corner.maxX, accuracy: 2, "The float should come back to its corner.")
        XCTAssertEqual(shown.maxY, corner.maxY, accuracy: 2, "The float should come back to its corner.")

        let putBack = window.buttons["Put Back"]
        // The grip sits 5 pt into the float's 28 pt row, above its text.
        let floated = try XCTUnwrap(terminal(second), app.debugDescription).frame
        grow(CGRect(x: floated.minX, y: floated.minY - 28, width: floated.width, height: floated.height + 28))
        XCTAssertTrue(putBack.exists, "The float's handle should offer Put Back. \(app.debugDescription)")
        save("float-handle")
        press(putBack)
        XCTAssertTrue(wait { self.visibleTerminals().count == 2 && !putBack.exists },
                      "Put Back should return the split to its tab. \(app.debugDescription)")
        let back = restingFrame(of: try XCTUnwrap(terminal(second), app.debugDescription))
        XCTAssertEqual(back.minX, beside.minX, accuracy: 2, "Put Back should return the split where it was.")
        XCTAssertEqual(back.width, beside.width, accuracy: 2, "Put Back should return the split at its share.")
        save("put-back")

        // A page floats as a terminal does, its row in the page's color, and once a click in it gives it the keyboard,
        // it brings its own controls to the strip.
        let page = "<!doctype html><title>Floated</title><style>html { background: #1F4D3A; color: #fff }</style>"
            + "<h1>Floated page</h1>"
        let port = try makeSite(["float.html": Data(page.utf8)])
        serveSite()
        Thread.sleep(forTimeInterval: 1)
        app.typeKey("l", modifierFlags: .command)
        XCTAssertTrue(window.textFields.firstMatch.waitForExistence(timeout: 10), app.debugDescription)
        app.typeKey("a", modifierFlags: .command)
        app.typeText("http://127.0.0.1:\(port)/float.html")
        app.typeKey(.return, modifierFlags: .option)
        XCTAssertTrue(app.webViews.staticTexts["Floated page"].waitForExistence(timeout: 20), app.debugDescription)
        app.typeKey("f", modifierFlags: [.command, .option])
        let address = window.buttons["Address"]
        XCTAssertTrue(wait { !address.exists && abs(self.app.webViews.firstMatch.frame.maxX - corner.maxX) <= 2 },
                      "The page should float into the corner. \(app.debugDescription)")
        app.webViews.firstMatch.click()
        XCTAssertTrue(wait { address.exists && (address.value as? String ?? "").hasSuffix("float.html") },
                      "The strip should show the floated page's address. \(app.debugDescription)")
        save("float-page")
    }
}
