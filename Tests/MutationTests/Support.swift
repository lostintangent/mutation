import Foundation
import Thrush
@testable import Mutation

extension Workspace {
    /// A workspace whose server nothing answers, saved to `file` or to a file of its own in the temporary folder.
    convenience init(file: URL = .temporaryDirectory.appending(path: "\(UUID()).json")) {
        self.init(server: URL(string: "ws://127.0.0.1:9/")!, file: file)
    }
}

extension Split {
    /// A terminal split whose client never connects.
    static func terminal(_ id: UUID = UUID()) -> Split {
        Split(id: id, content: .terminal(TerminalClient(url: URL(string: "ws://127.0.0.1:1")!, id: id.uuidString)))
    }
}

/// Whether a condition holds within 3 seconds, checking every 10 ms.
@MainActor func settles(_ condition: () -> Bool) async -> Bool {
    for _ in 0..<300 where !condition() { try? await Task.sleep(for: .milliseconds(10)) }
    return condition()
}
