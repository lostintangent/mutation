import AppKit
import XCTest

/// Takes Mutation's strip through a progress ring, New Tab's click, chevron and secondary click, a tab that closes
/// as its terminal's program ends, the location field over other tabs, opening a folder and running commands, a tab
/// torn off into a window of its own and dropped back, tabs and splits dropped on edges and off every window, a row of
/// more tabs than the window holds, a tab renamed in place, and the title card a rest on a tab shows.
final class StripTests: AppTestCase {

    func testNewTabAndTheLocationField() throws {
        try launch()
        defer { app.terminate() }
        let window = app.windows.firstMatch
        let first = run("echo one")
        let newTab = window.buttons["New Tab"]
        XCTAssertTrue(newTab.waitForExistence(timeout: 10), app.debugDescription)

        // A ring holds still while a program's progress is a percentage, and turns once it can't say, unless the Mac
        // reduces motion.
        app.typeText("printf '\\e]9;4;1;50\\e\\\\'\n")
        terminal(first)?.hover()
        Thread.sleep(forTimeInterval: 1)
        XCTAssertEqual(Set((0..<3).map { _ in strip(left: newTab) }).count, 1, "A ring at 50% should hold still.")
        app.typeText("printf '\\e]9;4;3\\e\\\\'\n")
        Thread.sleep(forTimeInterval: 1)
        let frames = Set((0..<4).map { _ in strip(left: newTab) }).count
        if NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
            XCTAssertEqual(frames, 1, "With Reduce Motion an indeterminate ring should hold still.")
        } else {
            XCTAssertGreaterThan(frames, 1, "A ring that turns indeterminate should start turning.")
        }
        save("ring")
        app.typeText("printf '\\e]9;4;0\\e\\\\'\n")

        // New Tab's tooltip, whose words only its screenshot shows, names its plus, and its chevron opens the list.
        newTab.hover()
        let tip = app.helpTags.firstMatch
        XCTAssertTrue(tip.waitForExistence(timeout: 10), app.debugDescription)
        XCTAssertEqual(tip.frame.minY, newTab.frame.maxY, accuracy: 8, "The tooltip should be New Tab's.")
        save("tooltip", of: XCUIScreen.main)
        // New Web Tab opens the field on a blank page in a tab of its own.
        newTab.coordinate(withNormalizedOffset: CGVector(dx: 0.8, dy: 0.5)).click()
        try XCTUnwrap(listed("New Web Tab"), app.debugDescription).click()
        let field = window.textFields.firstMatch
        XCTAssertTrue(field.waitForExistence(timeout: 10), app.debugDescription)
        app.typeText("work")
        XCTAssertEqual(field.value as? String, "work", "The location field should take the keyboard.")
        save("field")

        // A click on New Tab opens a terminal in a tab of its own, which closes the first tab's field.
        newTab.click()
        XCTAssertTrue(field.waitForNonExistence(timeout: 10), "Choosing another tab should close the location field.")
        let second = run("echo two", notIn: [first])
        save("new-tab")

        // A secondary click opens the same list.
        newTab.rightClick()
        let item = try XCTUnwrap(listed("New Terminal Tab"), app.debugDescription)
        save("list")
        item.click()
        let third = run("echo three", notIn: [first, second])

        // A secondary click on a tab shows the tab's menu.
        let strip = app.windows.firstMatch.coordinate(withNormalizedOffset: .zero)
        strip.withOffset(CGVector(dx: 160, dy: 26)).rightClick()
        XCTAssertNotNil(shown("Split Right"), app.debugDescription)
        save("tab-menu", of: XCUIScreen.main)
        app.typeKey(.escape, modifierFlags: [])

        // A program that ends, however it ends, closes its terminal, and here its tab, and the keyboard goes on to the
        // tab that takes its place.
        app.typeText("exit 3\n")
        XCTAssertTrue(wait(timeout: 20) { self.terminal(third) == nil },
                      "A terminal should close once its program ends. \(app.debugDescription)")
        run("echo after", notIn: [third])

        app.typeKey("l", modifierFlags: .command)
        XCTAssertTrue(field.waitForExistence(timeout: 10), app.debugDescription)
        app.typeText("/tmp")
        XCTAssertEqual(field.value as? String, "/tmp", "⌘L's field should take the keyboard.")
        // The tabs scroll aside to make room for the field, which covers none of them.
        save("field-beside-tabs")
        // What's typed right after Return reaches the tab it opens, before the tab has even drawn.
        step += 1
        let fourth = "four-\(step)"
        app.typeText("\necho \(fourth); pwd\n")
        XCTAssertTrue(wait(timeout: 20) { self.terminal(fourth) != nil },
                      "Keys typed right after Return should reach the new tab. \(app.debugDescription)")
        let lines = { (self.terminal(fourth)?.value as? String ?? "").split(separator: "\n") }
        XCTAssertTrue(wait { lines().contains { $0.trimmingCharacters(in: .whitespaces).hasSuffix("/tmp") } },
                      "The field should open its folder in a new tab.")
        // A command runs once at the first prompt of a new terminal in the focused split's folder, and ⌥Return runs
        // one in a split.
        step += 1
        let ran = "ran-\(step)"
        app.typeKey("l", modifierFlags: .command)
        XCTAssertTrue(field.waitForExistence(timeout: 10), app.debugDescription)
        app.typeText("echo \(ran)-$((6*7)); pwd\n")
        XCTAssertTrue(wait(timeout: 20) { self.terminal(ran) != nil },
                      "The field should run a command in a new tab. \(app.debugDescription)")
        let ranText = { self.terminal(ran)?.value as? String ?? "" }
        let ranInTmp = {
            ranText().split(separator: "\n").contains { $0.trimmingCharacters(in: .whitespaces).hasSuffix("/tmp") }
        }
        XCTAssertTrue(wait { ranText().contains("\(ran)-42") && ranInTmp() },
                      "The command should run in the focused split's folder. \(ranText())")
        XCTAssertEqual(ranText().components(separatedBy: "\(ran)-$((6*7))").count, 2, "The command should run once.")
        XCTAssertFalse(ranText().contains(fourth), "The command should run in a terminal of its own.")
        save("command")
        step += 1
        let split = "split-\(step)"
        app.typeKey("l", modifierFlags: .command)
        XCTAssertTrue(field.waitForExistence(timeout: 10), app.debugDescription)
        app.typeText("echo \(split)-$((6*7))")
        app.typeKey(.return, modifierFlags: .option)
        XCTAssertTrue(wait(timeout: 20) { (self.terminal(split)?.value as? String ?? "").contains("\(split)-42") },
                      "⌥Return should run a command in a new split. \(app.debugDescription)")
        XCTAssertNotNil(terminal(ran), "The split should open beside the terminal it split.")
        save("command-split")
        // An address typed right after ⌘T and ⌘L stays in the field, though the new tab's terminal was about to take
        // the keyboard.
        app.typeKey("t", modifierFlags: .command)
        app.typeKey("l", modifierFlags: .command)
        app.typeText("example.com")
        XCTAssertTrue(field.waitForExistence(timeout: 10), app.debugDescription)
        Thread.sleep(forTimeInterval: 1.5)
        XCTAssertEqual(field.value as? String, "example.com", "The address should stay in the location field.")
        app.typeKey(.escape, modifierFlags: [])
        XCTAssertTrue(field.waitForNonExistence(timeout: 10), "Esc should close the location field.")

        // New Tab's list, here from a Control-click, lists the folder the field opened, and Esc closes it.
        XCUIElement.perform(withKeyModifiers: .control) { newTab.click() }
        XCTAssertNotNil(listed("/tmp"), app.debugDescription)
        save("list-recents")
        app.typeKey(.escape, modifierFlags: [])
        XCTAssertTrue(wait { self.listed("/tmp", timeout: 0) == nil }, "Esc should close New Tab's list.")

        // The first tab pulled down out of the strip and dropped off every window opens in a window of its own there.
        // The drags go by the screen's points, since a window's own coordinates follow whichever window is in front.
        // ⌘1 scrolls the row back to the first tab, which the tabs after it scrolled out of view.
        app.typeKey("1", modifierFlags: .command)
        XCTAssertTrue(wait { self.terminal(first) != nil }, app.debugDescription)
        let screen = app.menuBars.firstMatch.coordinate(withNormalizedOffset: .zero)
        let at = { (x: CGFloat, y: CGFloat) in screen.withOffset(CGVector(dx: x, dy: y)) }
        let shows = { (frame: CGRect) in
            self.terminal(first).map { frame.contains(CGPoint(x: $0.frame.midX, y: $0.frame.midY)) } ?? false
        }
        let home = window.frame
        let below = try XCTUnwrap(NSScreen.main).frame.height - home.maxY
        let off = below > 40 ? home.maxY + min(below / 2, 80) : home.minY - min(home.minY / 2 + 12, 80)
        at(home.minX + 160, home.minY + 26).click(forDuration: 0.3, thenDragTo: at(home.minX + 160, off),
                                                  withVelocity: 600, thenHoldForDuration: 0.3)
        XCTAssertTrue(wait { self.app.windows.count == 2 }, "The tab should open a window. \(app.debugDescription)")
        let torn = try XCTUnwrap(app.windows.allElementsBoundByIndex.map(\.frame).first { $0 != home })
        XCTAssertTrue(wait { shows(torn) }, "The new window should show the torn off tab. \(app.debugDescription)")
        save("tear-off", of: XCUIScreen.main)

        // Dropped in the first window's strip, before its first tab, it comes back selected, and its window closes.
        at(torn.minX + 160, torn.minY + 26).click(forDuration: 0.3, thenDragTo: at(home.minX + 120, home.minY + 26),
                                                  withVelocity: 600, thenHoldForDuration: 0.3)
        XCTAssertTrue(wait { self.app.windows.count == 1 }, "The emptied window should close. \(app.debugDescription)")
        XCTAssertTrue(wait { shows(home) }, "The tab should come back selected. \(app.debugDescription)")
        save("drop-back")

        // Whether the first tab's terminal sits on the trailing or leading edge of the command's and its split's. One
        // that isn't on screen fails it, so no check measures a terminal it can't see.
        let frame = { (marker: String) in self.terminal(marker)?.frame }
        func joins(trailing: Bool) -> Bool {
            guard let tab = frame(first), let command = frame(ran), let other = frame(split) else { return false }
            return trailing ? tab.minX >= max(command.maxX, other.maxX) : tab.maxX <= min(command.minX, other.minX)
        }

        // Pulled down onto the trailing edge of the tab ⌘5 shows, the command's and its split's, it joins that tab as a
        // split there. The wheel scrolls the row back to the first tab, which ⌘5 scrolled out of view, and leaves ⌘5's
        // tab selected.
        app.typeKey("5", modifierFlags: .command)
        XCTAssertTrue(wait { self.terminal(split) != nil }, app.debugDescription)
        let firstTitle = { () -> CGFloat in
            let titles = window.staticTexts.allElementsBoundByIndex.map(\.frame)
            return titles.filter { abs($0.midY - home.minY - 26) < 10 }.map(\.minX).min() ?? 0
        }
        at(home.minX + 200, home.minY + 26).scroll(byDeltaX: 0, deltaY: 1000)
        XCTAssertTrue(wait { firstTitle() > home.minX + 96 },
                      "The wheel should scroll the row back to its first tab, at \(firstTitle() - home.minX).")
        save("row-scrolled")
        at(home.minX + 160, home.minY + 26).click(forDuration: 0.3, thenDragTo: at(home.maxX - 30, home.midY),
                                                  withVelocity: 600, thenHoldForDuration: 0.3)
        XCTAssertTrue(wait { joins(trailing: true) },
                      "The tab should join the other on its trailing edge. \(app.debugDescription)")
        save("tab-on-edge")

        // Carried by its handle off every window, the split opens in a window of its own there.
        let joined = try XCTUnwrap(frame(first), app.debugDescription)
        let grip = at(joined.maxX - 62, joined.minY + 17), close = app.windows.firstMatch.buttons["Close Split"]
        grip.hover()
        XCTAssertTrue(wait { close.exists && close.isHittable }, "The handle should show. \(app.debugDescription)")
        grip.click(forDuration: 0.3, thenDragTo: at(joined.midX, off), withVelocity: 600, thenHoldForDuration: 0.3)
        XCTAssertTrue(wait { self.app.windows.count == 2 }, "The split should open a window. \(app.debugDescription)")
        let own = try XCTUnwrap(app.windows.allElementsBoundByIndex.map(\.frame).first { $0 != home })
        XCTAssertTrue(wait { shows(own) }, "The new window should show the split. \(app.debugDescription)")
        save("split-off", of: XCUIScreen.main)

        // Its tab, dropped on the leading edge of the first window's tab beside it, joins that tab, and its emptied
        // window closes. The drag starts on the tab's title, wherever the window put it.
        let leading = own.midX > home.midX
        let title = try XCTUnwrap(app.windows.allElementsBoundByIndex.first { $0.frame == own }?.staticTexts.firstMatch,
                                  app.debugDescription).frame
        at(title.midX, title.midY).click(forDuration: 0.3,
                                         thenDragTo: at(leading ? home.minX + 30 : home.maxX - 30, home.minY + 150),
                                         withVelocity: 600, thenHoldForDuration: 0.3)
        XCTAssertTrue(wait { self.app.windows.count == 1 }, "The emptied window should close. \(app.debugDescription)")
        XCTAssertTrue(wait { joins(trailing: !leading) },
                      "The tab should join the first window's on its \(leading ? "leading" : "trailing") edge.")
        save("tab-on-other-window")
    }

    /// A row of more tabs than the window holds scrolls beside its pinned tab, fading where it runs past an end, and
    /// keeps New Tab and the trailing end in the window down to its least width. A tab held at the row's faded end
    /// scrolls it to the end.
    func testAFullRow() throws {
        try launch()
        defer { app.terminate() }
        let window = app.windows.firstMatch
        let newTab = window.buttons["New Tab"]
        XCTAssertTrue(newTab.waitForExistence(timeout: 10), app.debugDescription)
        let strip = window.coordinate(withNormalizedOffset: .zero)
        let pinned = run("echo pinned")
        strip.withOffset(CGVector(dx: 160, dy: 26)).rightClick()
        try XCTUnwrap(shown("Pin Tab"), app.debugDescription).click()
        app.typeKey("t", modifierFlags: .command)
        let held = run("echo held", notIn: [pinned])
        open("localhost:8999")
        XCTAssertTrue(window.staticTexts["Waiting for localhost:8999"].waitForExistence(timeout: 20),
                      app.debugDescription)
        for _ in 0..<9 { app.typeKey("t", modifierFlags: .command) }
        run("echo last", notIn: [pinned, held])
        let inWindow = { newTab.frame.minX > window.frame.minX && newTab.frame.maxX < window.frame.maxX }
        XCTAssertTrue(inWindow(), "New Tab should stay in the window. \(newTab.frame) in \(window.frame)")
        save("row-at-end")

        // ⌘2 scrolls the row back to the first tab after the pinned one, and ⌘6 to one between two fades.
        app.typeKey("2", modifierFlags: .command)
        XCTAssertTrue(wait { self.terminal(held) != nil }, app.debugDescription)
        save("row-at-start")
        app.typeKey("6", modifierFlags: .command)
        save("row-in-middle")

        // Held at the row's faded end, a tab scrolls the row to the end and lands last, where ⌘9 finds it. The row
        // takes about 3 s to get there, and a loaded Mac can deliver the drag a second late without moving its
        // release, so it holds 5 s.
        app.typeKey("2", modifierFlags: .command)
        XCTAssertTrue(wait { self.terminal(held) != nil }, app.debugDescription)
        let end = newTab.frame.minX - window.frame.minX - 48
        strip.withOffset(CGVector(dx: 210, dy: 26)).click(forDuration: 0.3,
                                                         thenDragTo: strip.withOffset(CGVector(dx: end, dy: 26)),
                                                         withVelocity: 600, thenHoldForDuration: 5)
        app.typeKey("1", modifierFlags: .command)
        XCTAssertTrue(wait { self.terminal(pinned) != nil }, app.debugDescription)
        app.typeKey("9", modifierFlags: .command)
        XCTAssertTrue(wait { self.terminal(held) != nil }, "The held tab should land last. \(app.debugDescription)")
        save("held-to-end")

        // Down to the window's least width, New Tab and the trailing end stay in the window.
        for width: CGFloat in [696, 528, 420] {
            let edge = window.coordinate(withNormalizedOffset: CGVector(dx: 1, dy: 0.5))
                .withOffset(CGVector(dx: 2, dy: 0))
            edge.click(forDuration: 0.2, thenDragTo: edge.withOffset(CGVector(dx: width - window.frame.width, dy: 0)),
                       withVelocity: .slow, thenHoldForDuration: 0.3)
            XCTAssertTrue(wait { abs(window.frame.width - width) <= 2 },
                          "The window should narrow to \(width), not \(window.frame.width).")
            XCTAssertTrue(inWindow(), "New Tab should stay in the window. \(newTab.frame) in \(window.frame)")
            save("row-\(Int(width))")
        }
    }

    /// A double-click on the selected tab's title turns it into a field with the title selected, so typing replaces
    /// it and Return keeps it. Rename Tab in the tab's menu opens the same field, where Escape puts the title back. The
    /// title outlives a relaunch, and clearing it brings back the automatic one.
    func testRenamingATab() throws {
        try launch()
        defer { app.terminate() }
        let window = app.windows.firstMatch
        let automatic = window.title
        XCTAssertFalse(automatic.isEmpty, app.debugDescription)
        let tab = window.coordinate(withNormalizedOffset: .zero).withOffset(CGVector(dx: 170, dy: 26))
        let field = window.textFields["Tab Title"]
        let keyboard = app.textViews.matching(NSPredicate(format: "hasKeyboardFocus == true")).firstMatch

        tab.doubleClick()
        XCTAssertTrue(field.waitForExistence(timeout: 10), app.debugDescription)
        XCTAssertEqual(field.value as? String, automatic, "The field should start with the tab's title.")
        save("rename-selected")
        app.typeText("API server")
        save("rename-typed")
        app.typeKey(.return, modifierFlags: [])
        XCTAssertTrue(field.waitForNonExistence(timeout: 10), "Return should keep the title. \(app.debugDescription)")
        XCTAssertTrue(wait { window.title == "API server" }, "The window should take the tab's title: \(window.title)")
        XCTAssertTrue(wait { keyboard.exists }, "The terminal should get the keyboard back. \(app.debugDescription)")
        save("renamed")

        tab.rightClick()
        try XCTUnwrap(shown("Rename Tab"), app.debugDescription).click()
        XCTAssertTrue(field.waitForExistence(timeout: 10), app.debugDescription)
        app.typeText("other")
        app.typeKey(.escape, modifierFlags: [])
        XCTAssertTrue(field.waitForNonExistence(timeout: 10), "Escape should close the field.")
        XCTAssertEqual(window.title, "API server", "Escape should put the title back.")

        app.terminate()
        app.launch()
        XCTAssertTrue(window.waitForExistence(timeout: 20), app.debugDescription)
        XCTAssertTrue(wait { window.title == "API server" }, "The title should outlive a relaunch: \(window.title)")

        tab.doubleClick()
        XCTAssertTrue(field.waitForExistence(timeout: 10), app.debugDescription)
        app.typeKey(.delete, modifierFlags: [])
        app.typeKey(.return, modifierFlags: [])
        XCTAssertTrue(wait { window.title == automatic }, "Clearing the title should bring back \(automatic).")
    }

    /// Resting on a tab hangs its title card under it, with the tab's title over its folder. While it shows, the card
    /// follows the pointer to the next tab, and a click takes it away until the pointer leaves that tab. Off the tabs'
    /// row, it goes.
    func testTheTitleCard() throws {
        try launch()
        defer { app.terminate() }
        let window = app.windows.firstMatch
        // The test server's shells have a home of their own, so the folders are named from the root.
        app.typeText("mkdir -p cards/alpha cards/beta; echo \"folder=$(pwd -P)/cards.\"\n")
        var folder = ""
        XCTAssertTrue(wait(timeout: 20) {
            let text = self.app.textViews.firstMatch.value as? String ?? ""
            guard let match = text.firstMatch(of: /folder=(\/\S+)\./) else { return false }
            folder = String(match.1).replacing(/^\/private\/var\//, with: "/var/")
            return true
        }, app.debugDescription)
        open(folder + "/alpha")
        open(folder + "/beta")
        let alpha = window.staticTexts.matching(NSPredicate(format: "value == %@", "alpha")).firstMatch
        let beta = window.staticTexts.matching(NSPredicate(format: "value == %@", "beta")).firstMatch
        XCTAssertTrue(alpha.waitForExistence(timeout: 20) && beta.waitForExistence(timeout: 20), app.debugDescription)
        // The card is the tab's tooltip, which accessibility finds as a help tag.
        func card(_ title: String) -> XCUIElement {
            app.helpTags.matching(NSPredicate(format: "label == %@", title)).firstMatch
        }

        alpha.hover()
        XCTAssertTrue(card("alpha").waitForExistence(timeout: 10), "A rest on a tab should show its card. \(app.debugDescription)")
        let shown = card("alpha").frame
        XCTAssertTrue((card("alpha").value as? String ?? "").hasSuffix("cards/alpha"),
                      "The card should say the tab's folder: \(card("alpha").value ?? "nothing")")
        XCTAssertGreaterThan(shown.minY, alpha.frame.maxY, "The card should hang under its tab.")
        save("title-card")

        // Once it shows, the card follows the pointer to the next tab.
        beta.hover()
        XCTAssertTrue(card("beta").waitForExistence(timeout: 10), "The card should follow the pointer. \(app.debugDescription)")
        XCTAssertGreaterThan(card("beta").frame.minX, shown.minX, "The card should move under the next tab.")
        XCTAssertEqual(app.helpTags.count, 1, "One card should show at a time. \(app.debugDescription)")
        save("title-card-next")

        // A click takes it away, and the tab brings it back only once the pointer has left it.
        beta.click()
        XCTAssertTrue(card("beta").waitForNonExistence(timeout: 5), "A click should take the card away.")
        Thread.sleep(forTimeInterval: 1.5)
        XCTAssertFalse(card("beta").exists, "The clicked tab shouldn't show its card until the pointer leaves it.")
        alpha.hover()
        XCTAssertTrue(card("alpha").waitForExistence(timeout: 10), "Another tab should show its card after a rest.")

        // Off the tabs' row it goes.
        try XCTUnwrap(visibleTerminals().first, app.debugDescription).hover()
        XCTAssertTrue(card("alpha").waitForNonExistence(timeout: 5), "The card should go once the pointer leaves the row.")
    }

    /// The strip's pixels before New Tab, which change only when something in it moves.
    private func strip(left newTab: XCUIElement) -> Data {
        let window = app.windows.firstMatch
        let image = window.screenshot().image
        var rect = CGRect(origin: .zero, size: image.size)
        guard let full = image.cgImage(forProposedRect: &rect, context: nil, hints: nil) else { return Data() }
        let scale = CGFloat(full.width) / window.frame.width
        let crop = CGRect(x: 0, y: 0, width: (newTab.frame.minX - window.frame.minX) * scale, height: 52 * scale)
        guard let pixels = full.cropping(to: crop.integral) else { return Data() }
        return NSBitmapImageRep(cgImage: pixels).representation(using: .png, properties: [:]) ?? Data()
    }
}
