import AppKit
import XCTest

/// Takes Mutation's Settings, the list under the gear, through Option as Meta, the cursor and the font size with a
/// terminal open, which follows each change as it's made, and zooms one split from the keyboard. A program's own cursor
/// wins over the setting until it asks for the default. Then it quits and opens the app again to find them all kept,
/// and flips a switch. It also names the shell new terminals start, and keeps the Mac awake after the app quits.
final class SettingsTests: AppTestCase {

    func testOpenTerminalsFollowSettings() throws {
        try launch()
        // A short prompt keeps the cursor beside it, where Settings' list doesn't cover it.
        app.typeText("PS1='%% '; clear\n")

        // With Option as Meta off, ⌥B types ∫ as in any Mac app.
        change(optionAsMeta: "Off", cursor: "Bar", size: 13)
        XCTAssertTrue(wait { self.visibleTerminals().count == 1 }, app.debugDescription)
        typeBackWord("off", expecting: "two∫x")
        // A program that asks for a steady block gets one, and asking for the default brings back the bar.
        app.typeText("printf '\\e[2 q'\n")
        save("cursor-program-block")
        app.typeText("printf '\\e[0 q'\n")
        save("cursor-default-bar")
        let columns = try self.columns()

        // ⌘= and ⌘+ each zoom the split in a point, and ⌘− zooms it out, to 15 points.
        for key in ["=", "=", "+", "-"] { app.typeKey(key, modifierFlags: .command) }
        let stepped = try self.columns()
        XCTAssertLessThan(stepped, columns, "⌘+ should make the font larger.")

        // A split made from it starts at its size, so ⌘0 there makes its font smaller and leaves the first split's.
        app.typeKey("d", modifierFlags: .command)
        XCTAssertTrue(wait { self.visibleTerminals().count == 2 }, app.debugDescription)
        let split = try self.columns()
        app.typeKey("0", modifierFlags: .command)
        XCTAssertGreaterThan(try self.columns(), split, "The new split should start at 15 points and reset to 13.")
        save("split-reset")
        app.typeKey("w", modifierFlags: .command)
        XCTAssertTrue(wait { self.visibleTerminals().count == 1 }, app.debugDescription)
        XCTAssertEqual(try self.columns(), stepped, "The first split should keep its size.")

        // Both Option keys become Meta, so ⌥B moves back a word, and a larger font gives every open terminal fewer
        // columns. The split keeps its two points over it, at 22.
        change(optionAsMeta: "Both Option Keys", cursor: "Underline", size: 20)
        typeBackWord("both", expecting: "xtwo")
        let larger = try self.columns()
        XCTAssertLessThan(larger, columns * 2 / 3, "The open terminal should take the larger font.")
        save("larger")

        // Quitting and opening again keeps both settings and the split's step, which ⌘0 then clears.
        app.terminate()
        app.launch()
        XCTAssertTrue(app.textViews.firstMatch.waitForExistence(timeout: 20), app.debugDescription)
        typeBackWord("kept", expecting: "xtwo")
        XCTAssertEqual(try self.columns(), larger, "The font size should be kept.")
        save("relaunched")
        app.typeKey("0", modifierFlags: .command)
        let reset = try self.columns()
        XCTAssertGreaterThan(reset, larger, "⌘0 should bring the split back to the Settings size.")
        XCTAssertLessThan(reset, columns * 3 / 4, "⌘0 should keep the Settings size.")

        // With no window open, ⌘, opens one to show Settings in.
        app.typeKey("w", modifierFlags: [.command, .shift])
        XCTAssertTrue(wait { self.app.windows.count == 0 }, app.debugDescription)
        openSettings()
        XCTAssertEqual(app.windows.count, 1, "⌘, should open a window for Settings. \(app.debugDescription)")
        XCTAssertEqual(setting("Cursor").value as? String, "Underline", "The cursor should be kept.")

        // A switch flips where it's clicked.
        let pasting = setting("Ask before pasting several lines")
        pasting.click()
        XCTAssertTrue(wait { pasting.value as? String == "Off" }, "A click should flip the switch. \(app.debugDescription)")
        pasting.click()
        XCTAssertTrue(wait { pasting.value as? String == "On" }, app.debugDescription)
        closeSettings()
        XCTAssertTrue(app.textViews.firstMatch.waitForExistence(timeout: 20), app.debugDescription)
    }

    func testNewTerminalsStartTheShellSettingsNames() throws {
        try launch()
        XCTAssertEqual(self.shell(), "zsh", "The server starts zsh.")

        // Other… closes Settings and picks bash in the open panel, so a new tab starts it, and the terminal that was
        // open keeps zsh.
        openSettings()
        let shell = setting("Shell")
        shell.click()
        let other = setting("Other…")
        XCTAssertTrue(other.waitForExistence(timeout: 10), "Shell should open its choices. \(app.debugDescription)")
        other.click()
        let panel = app.sheets.firstMatch
        XCTAssertTrue(panel.waitForExistence(timeout: 10), "Other… should open the open panel. \(app.debugDescription)")
        XCTAssertFalse(settingsList.exists, "Other… should close Settings.")
        save("shell-panel", of: XCUIScreen.main)
        // Go to Folder selects bash, and some releases of macOS choose it with the same Return.
        app.typeKey("g", modifierFlags: [.command, .shift])
        app.typeText("/bin/bash\n")
        let choose = panel.buttons["Choose"]
        XCTAssertTrue(wait { !panel.exists || choose.isEnabled }, "The panel should choose bash. \(app.debugDescription)")
        if panel.exists { choose.click() }
        XCTAssertTrue(wait { !panel.exists }, app.debugDescription)
        openSettings()
        XCTAssertEqual(shell.value as? String, "/bin/bash")
        save("shell-bash")
        closeSettings()
        app.typeKey("t", modifierFlags: .command)
        XCTAssertEqual(self.shell(), "bash", "A new terminal should start the shell Settings names.")
        save("shell-new-tab")
        app.typeKey("1", modifierFlags: .command)
        XCTAssertEqual(self.shell(), "zsh", "An open terminal should keep its shell.")

        // Login Shell names none again, so a new terminal starts the server's.
        openSettings()
        shell.click()
        let login = settingsList.descendants(matching: .any)
            .matching(NSPredicate(format: "label BEGINSWITH 'Login Shell'")).firstMatch
        XCTAssertTrue(login.waitForExistence(timeout: 10), app.debugDescription)
        login.click()
        XCTAssertTrue(wait { (shell.value as? String)?.hasPrefix("Login Shell") == true }, app.debugDescription)
        closeSettings()
        app.typeKey("t", modifierFlags: .command)
        XCTAssertEqual(self.shell(), "zsh", "With no shell named, a new terminal should start the server's.")
    }

    func testKeepAwakeOutlastsTheApp() throws {
        try launch(onItsOwnServer: true)
        let gear = app.windows.firstMatch.buttons["Settings"]
        XCTAssertEqual(gear.value as? String, "", app.debugDescription)
        XCTAssertTrue(wait(timeout: 60) { self.held() == [] }, "Nothing should keep the Mac awake yet.")

        // Mac has the server keep the Mac awake, which the gear wears, and `pmset` lists as Mutation's.
        choose(keepAwake: "Mac", saving: "keep-awake-choices")
        XCTAssertTrue(wait { gear.value as? String == "keeping your Mac awake" }, app.debugDescription)
        save("keep-awake-gear", of: gear)
        save("keep-awake")
        XCTAssertTrue(wait(timeout: 60) { self.held() == ["PreventUserIdleSystemSleep"] },
                      "The server should keep the Mac awake.")

        // Quitting leaves the server holding it, and the app comes back wearing it.
        app.terminate()
        app.launch()
        XCTAssertTrue(app.textViews.firstMatch.waitForExistence(timeout: 20), app.debugDescription)
        XCTAssertEqual(gear.value as? String, "keeping your Mac awake", app.debugDescription)
        XCTAssertTrue(wait(timeout: 60) { self.held() == ["PreventUserIdleSystemSleep"] },
                      "The Mac should stay awake after Mutation quits.")

        // Mac and Display keeps the display on too, and Off lets both sleep.
        choose(keepAwake: "Mac and Display")
        XCTAssertTrue(wait { gear.value as? String == "keeping your Mac and display awake" }, app.debugDescription)
        XCTAssertTrue(wait(timeout: 60) { self.held() == ["PreventUserIdleDisplaySleep"] },
                      "The server should keep the display awake.")
        choose(keepAwake: "Off")
        XCTAssertTrue(wait { gear.value as? String == "" }, app.debugDescription)
        XCTAssertTrue(wait(timeout: 60) { self.held() == [] }, "Off should let the Mac sleep.")
    }

    /// The kinds of the assertions Keep Awake holds, as `pmset` lists them in the focused terminal.
    private func held() -> [String]? {
        step += 1
        app.typeText("echo \"held\(step)=[$(pmset -g assertions | grep 'named: .Keep Awake in Mutation' | "
                     + "grep -o 'PreventUserIdle[A-Za-z]*' | paste -sd , -)].\"\n")
        guard let value = printed("held\(step)") else { return nil }
        return value.dropFirst().dropLast().split(separator: ",").map(String.init)
    }

    /// Chooses Keep Awake on its page, saving the page as `name`.
    private func choose(keepAwake choice: String, saving name: String? = nil) {
        openSettings()
        let row = setting("Keep Awake")
        row.click()
        let option = setting(choice)
        XCTAssertTrue(option.waitForExistence(timeout: 10), "Keep Awake should open its choices. \(app.debugDescription)")
        if let name { save(name) }
        option.click()
        XCTAssertTrue(wait { row.value as? String == choice }, app.debugDescription)
        closeSettings()
    }

    /// The shell the focused terminal runs, bash or zsh, from the variable each sets.
    private func shell() -> String? {
        step += 1
        app.typeText("echo \"shell\(step)=${BASH_VERSION:+bash}${ZSH_VERSION:+zsh}.\"\n")
        return printed("shell\(step)")
    }

    /// Chooses Option as Meta and Cursor on their pages, then steps Font Size with − and +, which step it while its
    /// row is selected.
    private func change(optionAsMeta: String, cursor: String, size: Int) {
        openSettings()
        let meta = setting("Option as Meta")
        meta.click()
        let choice = setting(optionAsMeta)
        XCTAssertTrue(choice.waitForExistence(timeout: 10),
                      "Option as Meta should open its choices. \(app.debugDescription)")
        choice.click()
        XCTAssertTrue(wait { meta.value as? String == optionAsMeta }, app.debugDescription)
        choose(cursor: cursor)
        // Going back selects the row the page came from, and Font Size is the row above it.
        app.typeKey(.upArrow, modifierFlags: [])
        let fontSize = setting("Font Size")
        let shown = Int(fontSize.value as? String ?? "") ?? 13
        app.typeText(String(repeating: size > shown ? "+" : "-", count: abs(size - shown)))
        XCTAssertTrue(wait { fontSize.value as? String == "\(size)" }, app.debugDescription)
        save("settings-\(size)")
        closeSettings()
    }

    /// Chooses a shape on Cursor's page with ↑ or ↓, which preview each shape on the terminal behind the list, and
    /// Return.
    private func choose(cursor: String) {
        let shapes = ["Block", "Underline", "Bar"]
        let row = setting("Cursor")
        let from = shapes.firstIndex(of: row.value as? String ?? "") ?? 0
        row.click()
        XCTAssertTrue(setting(cursor).waitForExistence(timeout: 10),
                      "Cursor should open its choices. \(app.debugDescription)")
        let to = shapes.firstIndex(of: cursor) ?? 0
        for _ in 0..<abs(to - from) { app.typeKey(to > from ? .downArrow : .upArrow, modifierFlags: []) }
        save("cursor-preview-\(cursor.lowercased())")
        app.typeKey(.return, modifierFlags: [])
        XCTAssertTrue(wait { row.value as? String == cursor }, app.debugDescription)
    }

    /// Types `echo WORD-STEP two`, then ⌥B and x, and waits for the shell to print what it read.
    private func typeBackWord(_ word: String, expecting tail: String) {
        step += 1
        let output = "\(word)-\(step) \(tail)"
        app.typeText("echo \(word)-\(step) two")
        app.typeKey("b", modifierFlags: .option)
        app.typeText("x\n")
        XCTAssertTrue(wait(timeout: 20) { self.text().components(separatedBy: output).count > 2 },
                      "The shell should read \(output). \(app.debugDescription)")
    }

    /// The columns the terminal has, from its shell's COLUMNS variable.
    private func columns() throws -> Int {
        step += 1
        app.typeText("echo \"cols\(step)=$COLUMNS.\"\n")
        return try XCTUnwrap(printed("cols\(step)").flatMap(Int.init), app.debugDescription)
    }

    private func text() -> String {
        visibleTerminals().map { $0.value as? String ?? "" }.joined(separator: "\n")
    }
}
