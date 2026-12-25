import XCTest

/// The `mutation` command, as an agent in one split would use it. The app runs its own server here, as it does for a
/// person, since only its shells have the command on their PATH and their split's ID, and zsh, which marks its
/// commands, whatever the Mac's login shell is. `list` marks the split it runs in, `run` in a second split types a
/// command at the first one's prompt and gives back what it printed and its exit status, and `read` gives back the
/// first one's screen, the command as it was typed included. `clear` erases its own rows and still gives its status.
/// `split` opens a third split in the second's folder, whose shell `run` can use as soon as `split` answers.
final class CLITests: AppTestCase {
    func testListRunAndReadReachAnotherSplit() throws {
        let env = ProcessInfo.processInfo.environment
        app = XCUIApplication(url: URL(fileURLWithPath: try XCTUnwrap(env["MUTATION_APP"])))
        app.launchArguments = ["-shell", "/bin/zsh"]
        app.launch()
        defer { app.terminate() }
        XCTAssertTrue(app.textViews.firstMatch.waitForExistence(timeout: 30), app.debugDescription)

        app.typeText("echo \"listed=$(mutation list | awk '/^[*]/ { print $2 }')-${MUTATION_SPLIT%%-*}.\"\n")
        let listed = try XCTUnwrap(printed("listed"), app.debugDescription)
        let split = String(listed.prefix(8))
        XCTAssertEqual(listed, "\(split)-\(split)", "list should mark the split it runs in by its ID.")

        app.typeKey("d", modifierFlags: .command)
        XCTAssertTrue(wait { self.visibleTerminals().count == 2 }, app.debugDescription)
        app.typeText("out=$(mutation run \(split) 'echo hello; (exit 3)'); echo \"ran=$out-$?.\"\n")
        XCTAssertEqual(printed("ran"), "hello-3", "run should give back the command's output and status. "
            + app.debugDescription)

        app.typeText("echo \"read=$(mutation read \(split) | grep -c 'echo hello; (exit 3)').\"\n")
        XCTAssertEqual(printed("read"), "1", "read should give back what the first split shows. "
            + app.debugDescription)
        save("read")

        app.typeText("out=$(mutation run \(split) clear); echo \"cleared=$out-$?.\"\n")
        XCTAssertEqual(printed("cleared"), "-0", "run should give back the status of a command that erased itself. "
            + app.debugDescription)

        app.typeText("echo \"split=$(mutation run \"$(mutation split)\" 'pwd -P' | grep -cxF \"$(pwd -P)\").\"\n")
        XCTAssertEqual(printed("split"), "1", "split should give back a split in its folder that run can use. "
            + app.debugDescription)
    }
}
