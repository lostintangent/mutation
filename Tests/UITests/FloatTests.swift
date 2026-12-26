import XCTest

/// Floats a split with ⌥⌘F into the window's bottom trailing corner, where it stays over another tab, takes the
/// keyboard with ⌥⌘ and an arrow and gives it back the same way, and goes back beside the split it left from Put Back
/// in its handle.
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
        let putBack = window.buttons["Put Back"]
        let floated = try XCTUnwrap(terminal(second), app.debugDescription)
        floated.coordinate(withNormalizedOffset: CGVector(dx: 0.3, dy: 0.6)).hover()
        Thread.sleep(forTimeInterval: 0.1)
        // The grip sits 5 pt into the float's 28 pt row, above its text.
        floated.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0)).withOffset(CGVector(dx: 0, dy: -14)).hover()
        XCTAssertTrue(wait { putBack.exists && putBack.isHittable },
                      "The pointer on the float's grip should grow its handle. \(app.debugDescription)")
        save("float-handle")
        press(putBack)
        XCTAssertTrue(wait { self.visibleTerminals().count == 2 && !putBack.exists },
                      "Put Back should return the split to its tab. \(app.debugDescription)")
        let back = restingFrame(of: try XCTUnwrap(terminal(second), app.debugDescription))
        XCTAssertEqual(back.minX, beside.minX, accuracy: 2, "Put Back should return the split where it was.")
        XCTAssertEqual(back.width, beside.width, accuracy: 2, "Put Back should return the split at its share.")
        save("put-back")
    }
}
