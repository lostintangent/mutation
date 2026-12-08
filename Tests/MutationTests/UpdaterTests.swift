import Foundation
import Security
import Testing
@testable import Mutation

@MainActor struct UpdaterTests {
    @Test func theLatestReleaseOffersItsAppAndNotes() throws {
        func feed(body: String = #""Mutation 0.14 says what's in an update.\r\n\r\n**Fixes**""#, app: String = "Mutation.zip") -> Data {
            Data("""
                {"tag_name": "v0.14.0", "html_url": "https://github.com/lostintangent/mutation/releases/tag/v0.14.0",
                 "body": \(body), "published_at": "2026-12-07T20:30:00Z",
                 "assets": [{"name": "Mutation.dmg", "browser_download_url": "https://example.com/Mutation.dmg"},
                            {"name": "\(app)", "browser_download_url": "https://example.com/\(app)"}]}
                """.utf8)
        }
        let release = try #require(Updater.release(from: feed()))
        #expect(release.version == "0.14.0")
        #expect(release.app == URL(string: "https://example.com/Mutation.zip"))
        #expect(release.page.absoluteString.hasSuffix("/releases/tag/v0.14.0"))
        #expect(release.notes == "Mutation 0.14 says what's in an update.\r\n\r\n**Fixes**")
        #expect(release.released == Date(timeIntervalSince1970: 1_796_675_400))
        #expect(try #require(Updater.release(from: feed(body: "null"))).notes == "", "A release may have no notes.")
        #expect(Updater.release(from: feed(app: "Mutation.pkg")) == nil, "A release without the app's zip has nothing to install.")
    }

    @Test func theRunningVersionsReleaseIsListedByItsTagBesideTheLatest() {
        #expect(Updater.feed(of: "0.13.0", beside: URL(string: "https://api.github.com/repos/lostintangent/mutation/releases/latest")!)
            == URL(string: "https://api.github.com/repos/lostintangent/mutation/releases/tags/v0.13.0"))
        #expect(Updater.feed(of: "0.13.0", beside: URL(string: "http://127.0.0.1:8080/latest.json")!)
            == URL(string: "http://127.0.0.1:8080/tags/v0.13.0"))
    }

    @Test func anUpdatesNotificationTellsItsStoryInTheNotesOpeningSentence() {
        let notes = """
            Updates now say what's in them, and **Restart to Update** keeps
            every `vim` running, as [Safari](https://apple.com/safari) does.

            **Fixes**

            - One fix.
            """
        #expect(Updater.opening(of: notes)
            == "Updates now say what's in them, and Restart to Update keeps every vim running, as Safari does.")
        #expect(Updater.opening(of: "## What's new\r\n\r\nIt opens after a heading.\r\n\r\n- A fix.") == "It opens after a heading.")
        #expect(Updater.opening(of: "Version 0.14.1 fixes one thing. Then another.") == "Version 0.14.1 fixes one thing. Then another.")
        #expect(Updater.opening(of: "- Only a list.\n- Of fixes.") == nil, "Notes without an opening sentence have none.")
        #expect(Updater.opening(of: "") == nil && Updater.opening(of: "  \n\n ") == nil)
    }

    @Test func theNotesReadAsALeadThenHeadingsParagraphsAndBullets() {
        let notes = """
            Updates say what's in them, and **Restart** keeps
            every terminal running.

            **New**

            - A panel of glass with `the notes`, as [Safari](https://apple.com/safari) has.
            - What's New shows them too.

            ## Fixes

            A paragraph with *emphasis*.
            """
        let blocks = ReleaseNotes.blocks(of: notes)
        #expect(blocks.map(\.kind) == [.lead, .heading, .bullet, .bullet, .heading, .paragraph])
        #expect(blocks.map { String($0.text.characters) } == [
            "Updates say what's in them, and Restart keeps every terminal running.", "New",
            "A panel of glass with the notes, as Safari has.", "What's New shows them too.", "Fixes",
            "A paragraph with emphasis.",
        ])
        let code = blocks[2].text.runs.first { $0.inlinePresentationIntent?.contains(.code) == true }
        #expect(code.map { String(blocks[2].text[$0.range].characters) } == "the notes")
        #expect(blocks[2].text.runs.contains { $0.link == URL(string: "https://apple.com/safari") })
        #expect(ReleaseNotes.blocks(of: "- A list first.\n\nThen a paragraph.").map(\.kind) == [.bullet, .paragraph],
                "Notes that open with a list have no lead.")
    }

    @Test func versionsCompareByEachPartAsANumber() {
        #expect(Updater.isNewer("0.14.0", than: "0.13.2"))
        #expect(Updater.isNewer("0.10", than: "0.9.9"))
        #expect(Updater.isNewer("0.13.1", than: "0.13"))
        #expect(!Updater.isNewer("0.13.0", than: "0.13"))
        #expect(!Updater.isNewer("0.12.9", than: "0.13.0"))
        #expect(Updater.name("0.14.0") == "0.14" && Updater.name("0.14.1") == "0.14.1")
    }

    @Test func onlyTheReleasesVersionSignedToTheRequirementIsAccepted() throws {
        let folder = URL.temporaryDirectory.appending(path: "thrush-updater-\(UUID().uuidString)", directoryHint: .isDirectory)
        defer { try? FileManager.default.removeItem(at: folder) }
        let app = try Self.app(at: folder.appending(path: "A/Mutation.app"), version: "0.14.0")
        let other = try Self.app(at: folder.appending(path: "B/Mutation.app"), version: "0.14.0", note: "other")
        var code: SecStaticCode?, requirement: SecRequirement?
        #expect(SecStaticCodeCreateWithPath(app as CFURL, [], &code) == errSecSuccess)
        #expect(SecCodeCopyDesignatedRequirement(try #require(code), [], &requirement) == errSecSuccess)
        let required = try #require(requirement)

        #expect(Updater.accepts(app, version: "0.14.0", requirement: required))
        #expect(!Updater.accepts(app, version: "0.15.0", requirement: required), "The app must be the release's version.")
        #expect(!Updater.accepts(other, version: "0.14.0", requirement: required), "An app signed apart from it isn't accepted.")
        try Data("changed".utf8).write(to: app.appending(path: "Contents/Resources/note"))
        #expect(!Updater.accepts(app, version: "0.14.0", requirement: required), "A file changed since signing fails.")
    }

    /// A small app signed ad hoc, whose designated requirement names its own hash.
    private static func app(at app: URL, version: String, note: String = "note") throws -> URL {
        let files = FileManager.default
        try files.createDirectory(at: app.appending(path: "Contents/MacOS"), withIntermediateDirectories: true)
        try files.createDirectory(at: app.appending(path: "Contents/Resources"), withIntermediateDirectories: true)
        try files.copyItem(at: URL(filePath: "/bin/sleep"), to: app.appending(path: "Contents/MacOS/Mutation"))
        try Data(note.utf8).write(to: app.appending(path: "Contents/Resources/note"))
        let info: [String: Any] = ["CFBundleIdentifier": "dev.thrush.updater-test", "CFBundleExecutable": "Mutation",
                                   "CFBundleShortVersionString": version, "CFBundlePackageType": "APPL"]
        try PropertyListSerialization.data(fromPropertyList: info, format: .xml, options: 0)
            .write(to: app.appending(path: "Contents/Info.plist"))
        let codesign = Process()
        codesign.executableURL = URL(filePath: "/usr/bin/codesign")
        codesign.arguments = ["--force", "--sign", "-", app.path(percentEncoded: false)]
        codesign.standardError = FileHandle.nullDevice
        try codesign.run()
        codesign.waitUntilExit()
        #expect(codesign.terminationStatus == 0)
        return app
    }
}
