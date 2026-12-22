import AppKit
import XCTest

/// Opens folders in Mutation the ways Finder and the Dock do. Folders opened with the app, as a drop on its Dock icon
/// opens them, each open a tab at the end of the strip with the last one selected, and Mutation comes forward. A link
/// to a folder opens it. Finder's New Mutation Tab Here opens a tab in a package's folder, since a package is a file to
/// a person. Mutation takes only folders, so the system never hands it a file to open.
final class FinderTests: AppTestCase {

    func testFoldersFromFinderAndTheDockOpenTabs() throws {
        try launch()
        defer { app.terminate() }
        let bundle = URL(fileURLWithPath: try XCTUnwrap(ProcessInfo.processInfo.environment["MUTATION_APP"]))

        let files = FileManager.default
        let root = files.temporaryDirectory.appending(path: "thrush-finder-\(UUID().uuidString.prefix(8))")
        let folders = ["alpha", "beta", "gamma"].map { root.appending(path: $0, directoryHint: .isDirectory) }
        for folder in folders { try files.createDirectory(at: folder, withIntermediateDirectories: true) }
        defer { try? files.removeItem(at: root) }

        let home = folder()
        // A link to a folder opens it. LaunchServices may hand Mutation the folder the link names rather than the link.
        let linked = root.appending(path: "linked", directoryHint: .isDirectory)
        try files.createSymbolicLink(at: linked, withDestinationURL: folders[1])
        // A package is a file to a person, so New Mutation Tab Here opens its folder.
        let package = folders[2].appending(path: "Tool.app", directoryHint: .isDirectory)
        try files.createDirectory(at: package.appending(path: "Contents"), withIntermediateDirectories: true)

        // TextEdit's in front, as Finder would be, when the folders arrive.
        let textEdit = openTextEdit()
        defer { textEdit.terminate() }
        XCTAssertTrue(wait { self.frontmost == "com.apple.TextEdit" })

        // Two folders open as two tabs at the end, the second selected, and Mutation comes forward from behind
        // TextEdit.
        open([folders[0], linked], with: bundle)
        let mutation = Bundle(url: bundle)?.bundleIdentifier
        XCTAssertTrue(wait { self.frontmost == mutation },
                      "Mutation should come forward. \(frontmost ?? "")")
        XCTAssertTrue(wait(timeout: 20) {
            let folder = self.folder()
            return folder.hasSuffix("/linked") || folder.hasSuffix("/beta")
        }, "The last folder's tab should be selected.")
        save("dropped")
        app.typeKey("[", modifierFlags: [.command, .shift])
        XCTAssertTrue(folder().hasSuffix("/alpha"), "The first folder should open in the tab before it.")
        app.typeKey("[", modifierFlags: [.command, .shift])
        XCTAssertEqual(folder(), home, "The folders' tabs should follow the tab that was open.")

        // New Mutation Tab Here, with a package, opens a tab in the package's folder.
        NSUpdateDynamicServices()
        let pasteboard = NSPasteboard.withUniqueName()
        pasteboard.writeObjects([package as NSURL])
        XCTAssertTrue(wait { NSPerformService("New Mutation Tab Here", pasteboard) },
                      "The Services menu should offer New Mutation Tab Here.")
        XCTAssertTrue(wait(timeout: 20) { self.folder().hasSuffix("/gamma") }, "The package's folder should open.")
        save("service")
    }

    private var frontmost: String? { NSWorkspace.shared.frontmostApplication?.bundleIdentifier }

    private func open(_ urls: [URL], with bundle: URL) {
        let done = expectation(description: "open")
        NSWorkspace.shared.open(urls, withApplicationAt: bundle, configuration: .init()) { _, _ in done.fulfill() }
        wait(for: [done], timeout: 20)
    }

    /// The folder of the terminal that has the keyboard. Each ask has its own name, so an earlier answer never answers.
    private func folder() -> String {
        step += 1
        app.typeText("echo \"folder-\(step)=$(pwd).\"\n")
        let folder = printed("folder-\(step)")
        XCTAssertNotNil(folder, "The terminal should print its folder. \(app.debugDescription)")
        return folder ?? ""
    }
}
