import Foundation
import Testing
@testable import Mutation

@MainActor struct CLITests {
    /// A blank command types a blank line, which starts no command, so `run` would wait forever for it to end.
    @Test func runRefusesABlankCommand() async throws {
        let split = UUID()
        let tab = Workspace.Saved.Tab(id: UUID(), focus: split, tree: SplitTree(split), splits: [])
        let workspace = try Workspace(opening: .init(windows: [.init(id: UUID(), tabs: [tab], selection: tab.id)]))
        for command in [[], [""], ["  ", "\t"]] {
            let request = CLI.Request(arguments: ["run", split.uuidString] + command)
            let reply = await CLI.answer(request, in: workspace)
            #expect(reply.error == CLI.usage.message && reply.status == CLI.failed)
        }
    }

    /// A command that goes away, as one a harness's timeout kills does, cancels its request's answer, so the app
    /// doesn't hold its connection until the command it waits for ends.
    @Test func aHungUpRequestStopsBeingAnswered() async throws {
        var ends: [Int32] = [0, 0]
        #expect(socketpair(AF_UNIX, SOCK_STREAM, 0, &ends) == 0)
        close(ends[1])
        let replying = await ContinuousClock().measure {
            await CLI.reply(on: ends[0]) {
                try? await Task.sleep(for: .seconds(60))
                return CLI.Reply()
            }
        }
        #expect(replying < .seconds(30))
    }
}
