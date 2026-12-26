import Darwin
import Foundation
import Observation
import Thrush

/// The app's side of the `mutation` command: it listens at the app's socket and answers each request on the main actor,
/// from the splits the workspace shows.
extension CLI {
    static let usage = Refusal(message: """
        usage: mutation list
               mutation split
               mutation run <split> <command>
               mutation wait <split>
               mutation read <split>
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
            await reply(on: connection) {
                guard let request else {
                    return Reply(error: Refusal("Mutation couldn't read the request").message, status: failed)
                }
                return await answer(request, in: Workspace.shared)
            }
        }
    }

    /// Writes the reply `answer` gives on a request's connection, then closes it. The command keeps the connection
    /// open until the reply and sends nothing after its request, so the connection's end means it went away, as when a
    /// harness kills one waiting on a dev server. The answer is cancelled then, rather than hold the connection until
    /// the command it waits for ends.
    @MainActor static func reply(on connection: Int32, with answer: @escaping @MainActor () async -> Reply) async {
        let answering = Task { await answer() }
        let queue = DispatchQueue(label: "CLI connection")
        let hangup = DispatchSource.makeReadSource(fileDescriptor: connection, queue: queue)
        // The handlers run on the queue, not the main actor.
        hangup.setEventHandler { @Sendable in
            answering.cancel()
            hangup.cancel()
        }
        hangup.setCancelHandler { @Sendable in close(connection) }
        hangup.resume()
        let reply = await answering.value
        queue.async {
            guard !hangup.isCancelled else { return }
            if let body = try? JSONEncoder().encode(reply) { _ = write(body, to: connection) }
            hangup.cancel()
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
            case "split" where arguments.isEmpty:
                return try await prompted(workspace.openTerminal(beside: caller))
            case "send" where arguments.count >= 2:
                let split = try await terminal(arguments.removeFirst(), in: workspace)
                await split.client?.send(arguments.joined(separator: " "))
                return Reply()
            case "read" where arguments.count == 1:
                let split = try await terminal(arguments.removeFirst(), in: workspace)
                guard split.client!.size != nil else {
                    throw Refusal("\(name(of: split)) hasn't shown since Mutation started, so it has no screen to read")
                }
                return Reply(output: await split.client!.screenText())
            case "run" where arguments.count >= 2:
                let name = arguments.removeFirst()
                // A blank command starts nothing, so nothing would end for `run` to wait for.
                guard !arguments.joined().allSatisfy(\.isWhitespace) else { throw usage }
                return try await run(arguments.joined(separator: " "), in: try await terminal(name, in: workspace))
            case "wait" where arguments.count == 1:
                return try await wait(for: try await terminal(arguments.removeFirst(), in: workspace))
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
            if let float = window.float { add(float.split, in: float.tab.shownTitle) }
        }
        if let quick = workspace.quick { add(quick, in: "Quick Terminal") }
        let widths = rows[0].indices.map { column in rows.map { $0[column].count }.max() ?? 0 }
        return rows.map { row in
            zip(row, widths).dropLast().map { $0.padding(toLength: $1, withPad: " ", startingAt: 0) + "  " }.joined()
                + row[row.count - 1] + "\n"
        }.joined()
    }

    /// Types a command and Return at the split's prompt, and waits for it to end.
    @MainActor private static func run(_ command: String, in split: Split) async throws(Refusal) -> Reply {
        let client = split.client!
        guard client.isAtPrompt else {
            if let program = split.program { throw Refusal("\(name(of: split)) is running \(program)") }
            throw Refusal("\(name(of: split)) isn't at a prompt Mutation can see. Its shell hasn't marked a command "
                + "yet, or the split hasn't shown since Mutation started. `mutation send` types into it anyway.")
        }
        let ended = split.endedCommands
        await client.send(command + "\r")
        return try await result(in: split, after: ended)
    }

    /// Waits for the command running in the split to end, and gives its result as `run` does. With none running, it's
    /// the last command's.
    @MainActor private static func wait(for split: Split) async throws(Refusal) -> Reply {
        let ended = split.endedCommands
        let command = try await lastCommand(in: split)
        if command.isRunning || split.hasEnded { return try await result(in: split, after: ended) }
        return reply(printed(command), status: command.status)
    }

    /// Waits for the split's shell to end a command after the `ended` it had, and gives what the command printed with
    /// the exit status the shell gave as it ended. A command that leaves no rows, as `clear` does, printed nothing.
    @MainActor private static func result(in split: Split, after ended: Int) async throws(Refusal) -> Reply {
        await until { split.endedCommands > ended || split.hasEnded }
        guard !split.hasEnded else { throw Refusal("\(name(of: split))'s shell ended") }
        let command = await split.client!.commands(last: 1).last
        return reply(command.map(printed) ?? "", status: split.endedStatus)
    }

    private static func reply(_ output: String, status: Int32?) -> Reply {
        guard let status else {
            return Reply(output: output, error: Refusal("the command ended without an exit status").message,
                         status: failed)
        }
        return Reply(output: output, status: status)
    }

    /// A new split's ID, once its shell marks its first prompt so `run` can use it. A shell that never does, as fish
    /// doesn't before its first command, or that's slow to, still leaves the split open, so its ID comes with why `run`
    /// can't use it yet.
    @MainActor private static func prompted(_ split: Split) async throws(Refusal) -> Reply {
        let client = split.client!
        await until(.seconds(10)) { client.isAtPrompt || client.status == .closed }
        guard client.status != .closed else { throw Refusal("\(name(of: split))'s shell ended") }
        let id = name(of: split) + "\n"
        guard client.isAtPrompt else {
            let why = client.status == .connected ? "its shell hasn't marked a prompt" : "it hasn't reached its shell"
            return Reply(output: id, error: Refusal("\(name(of: split)) opened, but \(why) after 10 s, so `run` can't "
                + "use it yet. `mutation send` types into it anyway.").message, status: failed)
        }
        return Reply(output: id)
    }

    // MARK: Parts

    /// The terminal a split's name names: its ID, or the start of it that no other split's has, as `list` shows 8
    /// characters. Its client connects a moment after the app opens, as when this request opened it, so the request
    /// gives it up to a second. One in a tab that hasn't shown since Mutation started doesn't connect until it shows.
    @MainActor private static func terminal(_ name: String, in workspace: Workspace) async throws(Refusal) -> Split {
        let splits = workspace.windows.flatMap { $0.tabs.flatMap(\.orderedSplits) + [$0.float?.split].compactMap(\.self) }
            + [workspace.quick].compactMap(\.self)
        let named = splits.filter { !name.isEmpty && $0.id.uuidString.hasPrefix(name.uppercased()) }
        guard named.count == 1 else {
            throw Refusal(named.isEmpty ? "no split is \(name)" : "more than one split's ID starts with \(name)")
        }
        guard let client = named[0].client else { throw Refusal("\(Self.name(of: named[0])) is a web split") }
        if client.status == .disconnected { await until(.seconds(1)) { client.status != .disconnected } }
        return named[0]
    }

    @MainActor private static func lastCommand(in split: Split) async throws(Refusal) -> TerminalCommand {
        guard let command = await split.client!.commands(last: 1).last else {
            throw Refusal("\(name(of: split)) has no commands yet. Its shell hasn't marked one, or the split hasn't "
                + "shown since Mutation started.")
        }
        return command
    }

    /// Waits until `done` holds, or `timeout` passes first.
    @MainActor private static func until(_ timeout: Duration? = nil, _ done: @escaping @MainActor @Sendable () -> Bool)
        async {
        await withTaskGroup(of: Void.self) { group in
            group.addTask { for await isDone in Observations(done) { if isDone { return } } }
            if let timeout { group.addTask { try? await Task.sleep(for: timeout) } }
            await group.next()
            group.cancelAll()
        }
    }

    @MainActor private static func name(of split: Split) -> String { String(split.id.uuidString.prefix(8)) }

    /// A command's output as the command prints it, ending in a line break.
    private static func printed(_ command: TerminalCommand) -> String {
        command.output.isEmpty || command.output.hasSuffix("\n") ? command.output : command.output + "\n"
    }
}
