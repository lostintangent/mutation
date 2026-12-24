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
            let request = CLI.Request(arguments: ["run", split.uuidString, "--"] + command)
            let reply = await CLI.answer(request, in: workspace)
            #expect(reply.error == CLI.usage.message && reply.status == CLI.failed)
        }
    }
}
