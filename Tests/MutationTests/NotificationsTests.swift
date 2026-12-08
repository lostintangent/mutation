import Foundation
import Testing
import Thrush
@testable import Mutation

@MainActor struct NotificationsTests {
    private let notifications = Notifications.shared

    private func terminal() -> (Split, TerminalClient) {
        let id = UUID()
        let client = TerminalClient(url: URL(string: "ws://127.0.0.1:1")!, id: id.uuidString)
        let split = Split(id: id, content: .terminal(client))
        notifications.listen(to: split)
        return (split, client)
    }

    /// Runs a command in a split that ends after `seconds` with `status`.
    private func run(in split: Split, client: TerminalClient, for seconds: Int, status: Int32?) throws {
        client.onCommandStart?()
        let start = try #require(split.command?.start)
        notifications.endCommand(in: split, status: status, at: start + .seconds(seconds))
    }

    @Test func aTabShowsTheMarkThatSaysTheMostUntilItsSplitComesInFront() throws {
        let (left, leftClient) = terminal()
        let (right, rightClient) = terminal()
        let tab = Tab(left)
        tab.insert(right, beside: left.id, on: .horizontal)

        try run(in: left, client: leftClient, for: 12, status: 0)
        #expect(tab.mark == .finished)
        rightClient.onBell?()
        #expect(tab.mark == .bell)
        try run(in: right, client: rightClient, for: 1, status: 2)
        #expect(tab.mark == .failed)
        // A mark that says less never replaces one that says more.
        rightClient.onNotification?(TerminalNotification(title: "", body: "Done"))
        #expect(right.mark == .failed)

        right.isInFront = true
        #expect(right.mark == nil)
        #expect(tab.mark == .finished)
        // Nothing marks a split in front of a person.
        rightClient.onBell?()
        try run(in: right, client: rightClient, for: 30, status: 1)
        #expect(right.mark == nil)
    }

    @Test func onlyAFailureOrALongCommandLeavesAMark() throws {
        let cases: [(seconds: Int, status: Int32?, mark: Split.Mark?)] = [
            (9, 0, nil), (10, 0, .finished), (10, nil, .finished),
            (1, 1, .failed), (1, -1, .failed), (1, 130, nil), (1, nil, nil), (600, 130, .finished),
        ]
        for (seconds, status, mark) in cases {
            let (split, client) = terminal()
            try run(in: split, client: client, for: seconds, status: status)
            #expect(split.mark == mark, "\(seconds) s with status \(String(describing: status))")
        }
        // A client that attached while the command ran didn't hear it start, so only a failure marks its end.
        let (split, client) = terminal()
        client.onCommandEnd?(0)
        #expect(split.mark == nil)
        client.onCommandEnd?(1)
        #expect(split.mark == .failed)
    }

    @Test func aClosedSplitAsksForNothingUntilItsBroughtBack() async throws {
        let file = FileManager.default.temporaryDirectory.appending(path: "\(UUID().uuidString).json")
        defer { try? FileManager.default.removeItem(at: file) }
        let tabs = (0..<3).map { _ in let id = UUID(); return Workspace.Saved.Tab(id: UUID(), focus: id, tree: SplitTree(id), splits: []) }
        let saved = Workspace.Saved(windows: [.init(id: UUID(), tabs: tabs, selection: tabs[0].id)])
        try JSONEncoder().encode(saved).write(to: file)
        let workspace = Workspace(server: URL(string: "ws://127.0.0.1:9/")!, file: file)
        let window = try #require(workspace.windows.first)
        let (closing, ending) = (window.tabs[1].focused, window.tabs[2].focused)
        guard case .terminal(let client) = closing.content, case .terminal(let program) = ending.content else {
            Issue.record("Both splits should be terminals.")
            return
        }

        client.onBell?()
        #expect(closing.mark == .bell)
        workspace.close(window.tabs[1], in: window)
        #expect(closing.mark == nil)
        client.onBell?()
        client.onCommandEnd?(1)
        #expect(closing.mark == nil, "A split ⇧⌘T could still bring back should ask for nothing.")
        workspace.reopen(in: window)
        client.onBell?()
        #expect(window.tabs[1].mark == .bell)

        program.onCommandEnd?(1)
        #expect(ending.mark == .failed)
        workspace.close(ended: ending, in: window)
        #expect(ending.mark == nil)
        await workspace.saved()
    }

    @Test func aMutedSplitAsksForNothingAndKeepsNothingForLater() throws {
        let (quiet, quietClient) = terminal()
        let (muted, client) = terminal()
        let tab = Tab(quiet)
        tab.insert(muted, beside: quiet.id, on: .horizontal)
        client.onBell?()
        client.hasUnseenOutput = true
        #expect(tab.mark == .bell && tab.hasUnseenOutput)

        // Muting takes away the split's mark and unseen output, and it raises neither again while it's muted.
        muted.isMuted = true
        #expect(muted.mark == nil && !client.hasUnseenOutput && !tab.hasUnseenOutput)
        client.onBell?()
        client.onNotification?(TerminalNotification(title: "", body: "Done"))
        try run(in: muted, client: client, for: 30, status: 1)
        client.hasUnseenOutput = true
        #expect(tab.mark == nil && !tab.hasUnseenOutput)
        #expect(!tab.isMuted, "A tab with only some splits muted looks like any other.")

        // Unmuting keeps nothing that happened meanwhile, and the split asks again from then on.
        muted.isMuted = false
        #expect(!client.hasUnseenOutput && tab.mark == nil)
        client.onBell?()
        #expect(tab.mark == .bell)

        // Mute Tab mutes every split, and a split opened in the muted tab starts muted.
        tab.mute(true)
        #expect(tab.isMuted && quiet.isMuted && tab.mark == nil)
        let (opened, _) = terminal()
        tab.insert(opened, beside: quiet.id, on: .vertical)
        #expect(opened.isMuted && tab.isMuted)
        quietClient.onBell?()
        #expect(tab.mark == nil)
    }

    @Test func aLongCommandsNotificationSaysHowItEndedAndHowLongItRan() {
        #expect(Notifications.summary(afterRunning: .seconds(134), status: 0) == "Finished in 2 min 14 s")
        #expect(Notifications.summary(afterRunning: .seconds(134), status: 1)
            == "Failed with exit status 1 after 2 min 14 s")
        #expect(Notifications.summary(afterRunning: .seconds(14), status: nil) == "Finished in 14 s")
        #expect(Notifications.text(.seconds(120)) == "2 min")
        #expect(Notifications.text(.seconds(3600)) == "1 h")
        #expect(Notifications.text(.seconds(3_789)) == "1 h 3 min")
    }
}
