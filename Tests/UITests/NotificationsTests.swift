import AppKit
import XCTest

/// Takes what the shell's command marks give Mutation: marks on tabs nobody is looking at, for a long command
/// that finishes, one that fails, the bell, a program's notification and output, each of which goes as its tab comes
/// in front, none of which a muted split raises, and Select Output.
final class NotificationsTests: AppTestCase {

    func testMarks() throws {
        try launch()
        defer { app.terminate() }
        let window = app.windows.firstMatch

        // Five tabs start something that ends a moment later, and a sixth after them is the one in front by then. The
        // server's zsh marks each command's start and end itself.
        for command in ["sleep 6; echo later",
                        "sleep 14",
                        "sleep 6; false",
                        "sleep 6; printf '\\a'",
                        "sleep 6; printf '\\e]9;Build finished\\a'"] {
            app.typeKey("t", modifierFlags: .command)
            app.typeText(command + "\n")
        }
        app.typeKey("t", modifierFlags: .command)

        let marked = { (mark: String) in window.tabs.matching(NSPredicate(format: "label ENDSWITH %@", ", " + mark)) }
        let bells = marked("Bell")
        XCTAssertTrue(wait(timeout: 10) { bells.count == 2 && marked("Failed").count == 1 },
                      "The bell, a program's notification and a failed command should mark their tabs. \(app.debugDescription)")
        XCTAssertTrue(marked("Activity").firstMatch.waitForExistence(timeout: 5),
                      "Output should mark its tab. \(app.debugDescription)")
        XCTAssertTrue(marked("Finished").firstMatch.waitForExistence(timeout: 15),
                      "A command that ran for 10 s should mark its tab as it finishes. \(app.debugDescription)")
        save("marks")
        save("marks-screen", of: XCUIScreen.main)

        // The tab before this one posted a notification, and its mark goes as it comes in front.
        app.typeKey("[", modifierFlags: [.command, .shift])
        XCTAssertTrue(wait { bells.count == 1 }, "A tab's mark should go as it comes in front. \(app.debugDescription)")
        save("seen")

        for _ in 0..<6 { app.typeKey("w", modifierFlags: .command) }
    }

    /// A split mutes from its menu and a tab from the Window menu. The muted tab shows the muted symbol, and a click on
    /// it unmutes the tab. NotificationsTests in MutationTests prove that a muted split raises nothing and keeps nothing.
    func testMutingFromTheMenus() throws {
        try launch()
        defer { app.terminate() }
        let window = app.windows.firstMatch
        let quiet = run("echo quiet")

        app.typeKey("d", modifierFlags: .command)
        XCTAssertTrue(wait { self.visibleTerminals().count == 2 }, app.debugDescription)
        let focused = app.textViews.matching(NSPredicate(format: "hasKeyboardFocus == true")).firstMatch
        XCTAssertTrue(wait { focused.exists && !(focused.value as? String ?? "").contains(quiet) },
                      "The new split should have the keyboard. \(app.debugDescription)")
        focused.rightClick()
        try XCTUnwrap(shown("Mute Split"), app.debugDescription).click()

        focused.rightClick()
        XCTAssertNotNil(shown("Unmute Split"), "The muted split's menu should offer to unmute it.")
        app.typeKey(.escape, modifierFlags: [])

        app.typeKey("t", modifierFlags: .command)
        app.menuBars.menuBarItems["Window"].click()
        try XCTUnwrap(shown("Mute Tab"), app.debugDescription).click()
        let unmute = window.descendants(matching: .any).matching(NSPredicate(format: "label == 'Unmute Tab'"))
            .firstMatch
        XCTAssertTrue(unmute.waitForExistence(timeout: 10),
                      "A muted tab should show the muted symbol. \(app.debugDescription)")
        app.typeKey("t", modifierFlags: .command)
        save("muted")
        save("muted-screen", of: XCUIScreen.main)

        unmute.click()
        XCTAssertTrue(unmute.waitForNonExistence(timeout: 10), "A click should unmute the tab. \(app.debugDescription)")
        save("unmuted")

        for _ in 0..<3 { app.typeKey("w", modifierFlags: .command) }
    }

    /// ⇧⌘A selects the last command's output, below its command line, which ⌘C then copies.
    func testSelectOutput() throws {
        try launch()
        defer { app.terminate() }
        let marker = run("printf 'one\\ntwo\\n'; echo three")
        NSPasteboard.general.clearContents()
        let copied = { NSPasteboard.general.string(forType: .string)?.trimmingCharacters(in: .whitespacesAndNewlines) }
        // The command's end mark can follow its last line by a moment, so select and copy until it's there.
        XCTAssertTrue(wait {
            app.typeKey("a", modifierFlags: [.command, .shift])
            app.typeKey("c", modifierFlags: .command)
            return copied() == "one\ntwo\n\(marker)"
        }, "Select Output should take the command's output alone, not \(copied() ?? "nothing").")
        save("selected-output")
    }
}
