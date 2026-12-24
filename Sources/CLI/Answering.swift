import Darwin
import Foundation
import Observation
import Thrush

/// The app's side of the `mutation` command: it listens at the app's socket and answers each request on the main actor,
/// from the splits the workspace shows.
extension CLI {
    static let usage = Refusal(message: """
        usage: mutation list
               mutation run <split> [--timeout <seconds>] -- <command>
               mutation wait <split> [--timeout <seconds>]
               mutation read <split> [<count>]
               mutation send <split> <text>
               mutation open <url>

        run types after anything already on the prompt's line,
        so send ⌃U, $'\\x15', first if something might be there.

        """)

    /// Why the command can't do what it's asked, as it prints it on stderr.
    struct Refusal: Error {
        let message: String
        init(_ reason: String) { message = "mutation: \(reason)\n" }
        init(message: String) { self.message = message }
    }

    /// Listens at the app's socket until the app quits. Only the user can open the socket, as only the user can open
    /// the app's folder.
    @MainActor static func listen() {
        let path = socket(in: MutationApp.folder)
        guard var address = address(of: path) else { return }
        let listener = Darwin.socket(AF_UNIX, SOCK_STREAM, 0)
        unlink(path.path(percentEncoded: false))
        let bound = withUnsafePointer(to: &address) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                bind(listener, $0, socklen_t(MemoryLayout<sockaddr_un>.size))
            }
        }
        guard bound == 0, chmod(path.path(percentEncoded: false), 0o600) == 0, Darwin.listen(listener, 16) == 0 else {
            close(listener)
            return
        }
        // Accepting blocks, so it has a thread of its own, and each request is read and its reply written off the main
        // thread.
        Thread.detachNewThread {
            while true {
                let connection = accept(listener, nil, nil)
                if connection < 0, errno == EINTR || errno == ECONNABORTED { continue }
                guard connection >= 0 else { return }
                // A command stopped with ⌃C before its answer mustn't end the app as the answer is written.
                var on: Int32 = 1
                setsockopt(connection, SOL_SOCKET, SO_NOSIGPIPE, &on, socklen_t(MemoryLayout<Int32>.size))
                DispatchQueue.global().async { answer(connection) }
            }
        }
    }

    private static func answer(_ connection: Int32) {
        let request = try? JSONDecoder().decode(Request.self, from: read(connection))
        Task { @MainActor in
            let reply = if let request {
                await answer(request, in: Workspace.shared)
            } else {
                Reply(error: Refusal("Mutation couldn't read the request").message, status: failed)
            }
            DispatchQueue.global().async {
                if let body = try? JSONEncoder().encode(reply) { _ = write(body, to: connection) }
                close(connection)
            }
        }
    }

    // MARK: Answering

    /// What the command prints and exits with for its arguments, run from the split `caller` names, if any.
    @MainActor static func answer(_ request: Request, in workspace: Workspace) async -> Reply {
        var arguments = request.arguments[...]
        let caller = request.caller.flatMap(UUID.init(uuidString:)).flatMap(workspace.split)
        do throws(Refusal) {
            switch arguments.popFirst() {
            case "list" where arguments.isEmpty:
                return Reply(output: list(in: workspace, caller: caller))
            case "open" where arguments.count == 1:
                guard let url = URL(string: arguments.first!),
                      ["http", "https"].contains(url.scheme?.lowercased()) else {
                    throw Refusal("open takes an http or https URL")
                }
                workspace.open(url, beside: caller)
                return Reply()
            case "send" where arguments.count >= 2:
                let split = try terminal(arguments.removeFirst(), in: workspace)
                await split.client?.send(arguments.joined(separator: " "))
                return Reply()
            case "read" where arguments.count == 1 || arguments.count == 2:
                let split = try terminal(arguments.removeFirst(), in: workspace)
                let count = arguments.isEmpty ? 1 : Int(arguments.first!)
                guard let count, count > 0 else { throw usage }
                return Reply(output: try await commands(last: count, in: split).map(printed).joined())
            case "run" where arguments.count >= 2:
                let split = try terminal(arguments.removeFirst(), in: workspace)
                let timeout = try timeout(from: &arguments)
                // A blank command starts nothing, so nothing would end for `run` to wait for.
                guard arguments.popFirst() == "--", !arguments.joined().allSatisfy(\.isWhitespace) else { throw usage }
                return try await run(arguments.joined(separator: " "), in: split, timeout: timeout)
            case "wait" where arguments.count >= 1:
                let split = try terminal(arguments.removeFirst(), in: workspace)
                let timeout = try timeout(from: &arguments)
                guard arguments.isEmpty else { throw usage }
                return try await wait(for: split, timeout: timeout)
            case "--help", "-h", "help":
                return Reply(output: usage.message)
            default:
                throw usage
            }
        } catch {
            return Reply(error: error.message, status: failed)
        }
    }

    /// One row for each split, in each window's tabs in order and then the quick terminal, with its ID, its tab's
    /// title, its folder or its page's address, the program it runs and its title. A `*` marks the caller's split.
    @MainActor static func list(in workspace: Workspace, caller: Split?) -> String {
        var rows = [["", "ID", "TAB", "FOLDER", "PROGRAM", "TITLE"]]
        func add(_ split: Split, in tab: String) {
            let place = Location(split.page?.address ?? split.folder ?? URL.homeDirectory).text
            rows.append([split === caller ? "*" : "", String(split.id.uuidString.prefix(8)), tab, place,
                         split.program ?? "-", split.title])
        }
        for window in workspace.windows {
            for tab in window.tabs { tab.orderedSplits.forEach { add($0, in: tab.shownTitle) } }
        }
        if let quick = workspace.quick { add(quick, in: "Quick Terminal") }
        let widths = rows[0].indices.map { column in rows.map { $0[column].count }.max() ?? 0 }
        return rows.map { row in
            zip(row, widths).dropLast().map { $0.padding(toLength: $1, withPad: " ", startingAt: 0) + "  " }.joined()
                + row[row.count - 1] + "\n"
        }.joined()
    }

    /// Types a command and Return at the split's prompt, and waits for it to end.
    @MainActor private static func run(_ command: String, in split: Split, timeout: Duration?) async throws(Refusal)
        -> Reply {
        let client = split.client!
        guard client.isAtPrompt else {
            if let program = split.program { throw Refusal("\(name(of: split)) is running \(program)") }
            throw Refusal("\(name(of: split)) isn't at a prompt Mutation can see. Its shell hasn't marked a command "
                + "yet, or the split hasn't shown since Mutation started. `mutation send` types into it anyway.")
        }
        let ended = split.endedCommands
        await client.send(command + "\r")
        let hasEnded = await until(timeout) { split.endedCommands > ended || split.hasEnded }
        return try await result(in: split, hasEnded: hasEnded)
    }

    /// Waits for the command running in the split to end, and gives its result as `run` does. With none running, it's
    /// the last command's.
    @MainActor private static func wait(for split: Split, timeout: Duration?) async throws(Refusal) -> Reply {
        let ended = split.endedCommands
        var hasEnded = true
        if try await commands(last: 1, in: split).last?.isRunning == true {
            hasEnded = await until(timeout) { split.endedCommands > ended || split.hasEnded }
        }
        return try await result(in: split, hasEnded: hasEnded)
    }

    /// What the split's last command printed, with its exit status, or so far when a timeout passed while it ran.
    @MainActor private static func result(in split: Split, hasEnded: Bool) async throws(Refusal) -> Reply {
        guard !split.hasEnded else { throw Refusal("\(name(of: split))'s shell ended") }
        let command = try await commands(last: 1, in: split)[0]
        if !hasEnded {
            let error = Refusal("timed out, and the command is still running").message
            return Reply(output: printed(command), error: error, status: timedOut)
        }
        guard let status = command.status else {
            let error = Refusal("the command ended without an exit status").message
            return Reply(output: printed(command), error: error, status: failed)
        }
        return Reply(output: printed(command), status: status)
    }

    // MARK: Parts

    /// The terminal a split's name names: its ID, or the start of it that no other split's has, as `list` shows 8
    /// characters.
    @MainActor private static func terminal(_ name: String, in workspace: Workspace) throws(Refusal) -> Split {
        let splits = workspace.windows.flatMap { $0.tabs.flatMap(\.orderedSplits) }
            + [workspace.quick].compactMap(\.self)
        let named = splits.filter { !name.isEmpty && $0.id.uuidString.hasPrefix(name.uppercased()) }
        guard named.count == 1 else {
            throw Refusal(named.isEmpty ? "no split is \(name)" : "more than one split's ID starts with \(name)")
        }
        guard named[0].client != nil else { throw Refusal("\(Self.name(of: named[0])) is a web split") }
        return named[0]
    }

    @MainActor private static func commands(last count: Int, in split: Split) async throws(Refusal)
        -> [TerminalCommand] {
        let commands = await split.client!.commands(last: count)
        guard commands.isEmpty else { return commands }
        throw Refusal("\(name(of: split)) has no commands yet. Its shell hasn't marked one, or the split hasn't shown "
            + "since Mutation started.")
    }

    private static func timeout(from arguments: inout ArraySlice<String>) throws(Refusal) -> Duration? {
        guard arguments.first == "--timeout" else { return nil }
        guard arguments.count >= 2, let seconds = Double(arguments[arguments.startIndex + 1]), seconds > 0 else {
            throw usage
        }
        arguments.removeFirst(2)
        return .seconds(seconds)
    }

    /// Waits until `done` holds, or `timeout` passes first, and says whether it holds.
    @MainActor private static func until(_ timeout: Duration?, _ done: @escaping @MainActor @Sendable () -> Bool) async
        -> Bool {
        await withTaskGroup(of: Bool.self) { group in
            group.addTask {
                for await isDone in Observations(done) { if isDone { return true } }
                return false
            }
            if let timeout { group.addTask { try? await Task.sleep(for: timeout); return false } }
            let isDone = await group.next() ?? false
            group.cancelAll()
            return isDone
        }
    }

    @MainActor private static func name(of split: Split) -> String { String(split.id.uuidString.prefix(8)) }

    /// A command's output as the command prints it, ending in a line break.
    private static func printed(_ command: TerminalCommand) -> String {
        command.output.isEmpty || command.output.hasSuffix("\n") ? command.output : command.output + "\n"
    }
}
