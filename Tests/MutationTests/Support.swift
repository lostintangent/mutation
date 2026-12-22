import Foundation
import Thrush
@testable import Mutation

extension Workspace {
    /// A workspace whose server nothing answers, saved to `file` or to a file of its own in the temporary folder.
    convenience init(file: URL = .temporaryDirectory.appending(path: "\(UUID()).json")) {
        self.init(server: URL(string: "ws://127.0.0.1:9/")!, file: file)
    }

    /// A workspace that opens what `saved` holds, as a launch opens what the last one saved.
    convenience init(opening saved: Saved) throws {
        let file = URL.temporaryDirectory.appending(path: "\(UUID()).json")
        try JSONEncoder().encode(saved).write(to: file)
        defer { try? FileManager.default.removeItem(at: file) }
        self.init(file: file)
    }
}

extension Split {
    /// A terminal split whose client never connects.
    static func terminal(_ id: UUID = UUID()) -> Split {
        Split(id: id, content: .terminal(TerminalClient(url: URL(string: "ws://127.0.0.1:1")!, id: id.uuidString)))
    }
}

/// Whether a condition holds within 15 seconds, checking every 10 ms. A page's navigations can take that long on a
/// hosted Mac.
@MainActor func settles(_ condition: () -> Bool) async -> Bool {
    let deadline = ContinuousClock.now + .seconds(15)
    while !condition() {
        guard ContinuousClock.now < deadline else { return false }
        try? await Task.sleep(for: .milliseconds(10))
    }
    return true
}
