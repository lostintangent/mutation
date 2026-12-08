import AppKit
import XCTest

/// Updates Mutation from a feed the runner serves, whose latest release is this app a version later, both signed by one
/// throwaway identity. The update downloads in the background, and the Mutation menu offers Restart to Update…, which
/// opens its release notes with Later and Restart. They scroll with Page Down, and Esc, ⌘W and Later close them without
/// touching the tab beneath. Restart quits the app, which takes the new version's place and opens again, with its
/// terminal still running on the server the older app left. Then What's New shows the new version's
/// notes, and Check for Updates says it's up to date. The app runs its own server here, as it does for a person, rather
/// than the runner's.
final class UpdateTests: AppTestCase {
    func testRestartToUpdateKeepsTheTerminalRunning() throws {
        let env = ProcessInfo.processInfo.environment
        let bundle = URL(fileURLWithPath: try XCTUnwrap(env["MUTATION_APP"]))
        let version = try XCTUnwrap(env["MUTATION_UPDATE"])
        let info = bundle.appending(path: "Contents/Info.plist")
        let identifier = try XCTUnwrap(NSDictionary(contentsOf: info)?["CFBundleIdentifier"] as? String)
        app = XCUIApplication(url: bundle)
        app.launch()
        defer { app.terminate() }
        XCTAssertTrue(app.textViews.firstMatch.waitForExistence(timeout: 30), app.debugDescription)
        let shell = try process(after: "before")

        // The update downloads in the background, and the Mutation menu offers it, with its notes first.
        let name = version.hasSuffix(".0") ? String(version.dropLast(2)) : version
        let lead = "Updates now say what's in them, and Restart keeps every terminal running."
        XCTAssertTrue(menu(offers: "Restart to Update…", timeout: 90), "The update should be ready. \(app.debugDescription)")
        save("update-ready", of: XCUIScreen.main)
        app.menuItems["Restart to Update…"].click()
        XCTAssertTrue(app.staticTexts["Mutation \(name) is ready"].waitForExistence(timeout: 10), app.debugDescription)
        XCTAssertTrue(app.staticTexts[lead].exists, "The notes should open with their lead. \(app.debugDescription)")
        save("update-notes", of: XCUIScreen.main)
        // Notes longer than the panel scroll with Page Down.
        let last = app.staticTexts["The last fix, which shows once the notes scroll."]
        let resting = last.frame.minY
        app.typeKey(.pageDown, modifierFlags: [])
        XCTAssertTrue(wait(timeout: 5) { last.frame.minY < resting - 50 }, "Page Down should scroll the notes.")
        save("update-notes-scrolled", of: XCUIScreen.main)
        // Esc, ⌘W and Later each close them and leave the terminal beneath, and the update waits.
        let closings: [(String, () -> Void)] = [
            ("Esc", { self.app.typeKey(.escape, modifierFlags: []) }),
            ("⌘W", { self.app.typeKey("w", modifierFlags: .command) }),
            ("Later", { self.app.buttons["Later"].firstMatch.click() }),
        ]
        for (index, (closing, close)) in closings.enumerated() {
            if index > 0 { try openNotes() }
            close()
            XCTAssertTrue(app.staticTexts[lead].waitForNonExistence(timeout: 5), "\(closing) should close the notes.")
            XCTAssertTrue(app.textViews.firstMatch.exists, "\(closing) should leave the terminal beneath.")
        }
        try openNotes()
        let before = Set(NSRunningApplication.runningApplications(withBundleIdentifier: identifier).map(\.processIdentifier))
        app.buttons["Restart"].firstMatch.click()

        // The app quits, takes the new version's place and opens again on its own.
        XCTAssertTrue(wait(timeout: 60) {
            NSRunningApplication.runningApplications(withBundleIdentifier: identifier)
                .contains { !before.contains($0.processIdentifier) && !$0.isTerminated }
        }, "The new version should open once the old one quits.")
        XCTAssertEqual(NSDictionary(contentsOf: info)?["CFBundleShortVersionString"] as? String, version,
                       "The new version should be in the app's place.")
        app.activate()
        XCTAssertTrue(app.textViews.firstMatch.waitForExistence(timeout: 30), app.debugDescription)
        XCTAssertEqual(try process(after: "after"), shell,
                       "The terminal should keep running on the server the older app left.")
        save("update-updated", of: XCUIScreen.main)

        // What's New shows the version that's running, and Return closes it.
        app.menuBars.menuBarItems["Help"].click()
        app.menuItems["What's New"].click()
        XCTAssertTrue(app.staticTexts["What's new in Mutation \(name)"].waitForExistence(timeout: 10), app.debugDescription)
        XCTAssertTrue(app.staticTexts[lead].waitForExistence(timeout: 20), "What's New should show the notes. \(app.debugDescription)")
        save("update-whats-new", of: XCUIScreen.main)
        app.typeKey(.return, modifierFlags: [])
        XCTAssertTrue(app.staticTexts[lead].waitForNonExistence(timeout: 5), "Return should press Done.")

        // The new version is the latest, and Check for Updates says so.
        XCTAssertTrue(menu(offers: "Check for Updates…", timeout: 10), app.debugDescription)
        app.menuItems["Check for Updates…"].click()
        XCTAssertTrue(app.staticTexts["Mutation is up to date"].waitForExistence(timeout: 20), app.debugDescription)
        save("update-up-to-date", of: XCUIScreen.main)
        app.buttons["OK"].firstMatch.click()
    }

    /// Opens the update's notes from the Mutation menu.
    private func openNotes() throws {
        XCTAssertTrue(menu(offers: "Restart to Update…", timeout: 10), app.debugDescription)
        app.menuItems["Restart to Update…"].click()
        XCTAssertTrue(app.buttons["Restart"].firstMatch.waitForExistence(timeout: 10), app.debugDescription)
    }

    /// The terminal's shell, from the number it prints after `label`. The typed line has `$$` there, so it never
    /// matches.
    private func process(after label: String) throws -> String {
        app.typeText("echo \(label)=$$.\n")
        var shell = ""
        XCTAssertTrue(wait(timeout: 20) {
            let text = self.app.textViews.firstMatch.value as? String ?? ""
            guard let start = text.range(of: "\(label)=", options: .backwards)?.upperBound else { return false }
            shell = String(text[start...].prefix(while: \.isNumber))
            return !shell.isEmpty
        }, app.debugDescription)
        return try XCTUnwrap(shell.isEmpty ? nil : shell)
    }

    /// Opens the Mutation menu until it offers `title`, and leaves it open.
    private func menu(offers title: String, timeout: TimeInterval) -> Bool {
        wait(timeout: timeout) {
            self.app.menuBars.menuBarItems["Mutation"].click()
            if self.app.menuItems[title].waitForExistence(timeout: 2) { return true }
            self.app.typeKey(.escape, modifierFlags: [])
            Thread.sleep(forTimeInterval: 2)
            return false
        }
    }
}
