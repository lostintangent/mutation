import Darwin
import Foundation

/// The `mutation` command, which a person or an agent in any of the app's terminals runs to list the app's splits, run
/// a command in one and get back what it printed, wait for one, read what one shows, type into one or open a page
/// beside their own.
///
/// It's the app's executable under another name, linked from a folder the server puts on each shell's PATH. It sends
/// its arguments to the app over a Unix socket in the app's folder, which only the user can open, and prints what the
/// app answers, so the work happens in the app, on the splits it shows.
package enum CLI {
    /// The name the executable runs under as the command.
    package static let name = "mutation"
    /// The variable that holds the ID of each shell's split.
    static let split = "MUTATION_SPLIT"
    /// The exit status when the command can't do what it's asked, as `timeout` exits when it fails itself.
    static let failed: Int32 = 125

    /// The app the executable is in, whichever link it runs from.
    static var app: URL {
        let executable = Bundle.main.executableURL!.resolvingSymlinksInPath()
        return executable.deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
    }

    /// The folder in the app that holds the command and each tool's stand-in, which the server puts last on each
    /// shell's PATH.
    static var folder: URL { app.appending(path: "Contents/Resources/bin") }

    /// Where the app listens for the command, in the app's folder.
    static func socket(in folder: URL) -> URL { folder.appending(path: "CLI.socket") }

    struct Request: Codable {
        var arguments: [String]
        /// The ID of the split the command runs in, when it runs in one.
        var caller: String?
    }

    /// What the command prints on stdout and stderr, and the status it exits with.
    struct Reply: Codable {
        var output = ""
        var error: String?
        var status: Int32 = 0
    }

    // MARK: The command

    /// Asks the app to do what the arguments say, prints its answer and exits with the status it gives.
    package static func run() -> Never {
        signal(SIGPIPE, SIG_IGN)
        let request = Request(arguments: Array(CommandLine.arguments.dropFirst()),
                              caller: ProcessInfo.processInfo.environment[split])
        let reply = ask(request) ?? Reply(error: "mutation: Mutation didn't answer\n", status: failed)
        // A reader that stops early, as `head` does, ends the output without the error a FileHandle would throw.
        _ = write(Data(reply.output.utf8), to: STDOUT_FILENO)
        _ = write(Data((reply.error ?? "").utf8), to: STDERR_FILENO)
        exit(reply.status)
    }

    /// Sends a request to the app and returns its reply. When the app isn't running, it opens in the background,
    /// without coming forward, and the request waits up to 10 s for it.
    private static func ask(_ request: Request) -> Reply? {
        let socket = socket(in: MutationApp.folder(named: Bundle(url: app)?.bundleIdentifier))
        var connection = connect(to: socket)
        if connection == nil {
            let open = Process()
            open.executableURL = URL(filePath: "/usr/bin/open")
            open.arguments = ["-g", app.path(percentEncoded: false)]
            try? open.run()
            open.waitUntilExit()
            let deadline = ContinuousClock.now + .seconds(10)
            while connection == nil, .now < deadline {
                usleep(20_000)
                connection = connect(to: socket)
            }
        }
        guard let connection, let body = try? JSONEncoder().encode(request) else { return nil }
        defer { close(connection) }
        // The connection stays open until the reply, so the app stops answering if this command is stopped first.
        guard write(body + Data("\n".utf8), to: connection) else { return nil }
        return try? JSONDecoder().decode(Reply.self, from: read(connection))
    }

    private static func connect(to socket: URL) -> Int32? {
        guard var address = address(of: socket) else { return nil }
        let connection = Darwin.socket(AF_UNIX, SOCK_STREAM, 0)
        let connected = withUnsafePointer(to: &address) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                Darwin.connect(connection, $0, socklen_t(MemoryLayout<sockaddr_un>.size))
            }
        }
        guard connected == 0 else {
            close(connection)
            return nil
        }
        return connection
    }

    // MARK: The socket

    /// A Unix socket's address, or nil for a path too long for one.
    static func address(of socket: URL) -> sockaddr_un? {
        var address = sockaddr_un()
        address.sun_family = sa_family_t(AF_UNIX)
        let path = Array(socket.path(percentEncoded: false).utf8) + [0]
        guard path.count <= MemoryLayout.size(ofValue: address.sun_path) else { return nil }
        withUnsafeMutableBytes(of: &address.sun_path) { $0.copyBytes(from: path) }
        return address
    }

    /// Reads a socket through a line break, as a request ends with, or until the other end stops writing, as it does
    /// after a reply. JSON as the encoder writes it holds no line break of its own.
    static func read(_ socket: Int32) -> Data {
        var data = Data()
        var buffer = [UInt8](repeating: 0, count: 65_536)
        while true {
            let count = Darwin.read(socket, &buffer, buffer.count)
            if count < 0, errno == EINTR { continue }
            guard count > 0 else { return data }
            data.append(contentsOf: buffer[..<count])
            if data.last == UInt8(ascii: "\n") { return data }
        }
    }

    /// Writes all of `data` to a socket or file, and says whether it could.
    static func write(_ data: Data, to file: Int32) -> Bool {
        data.withUnsafeBytes { bytes in
            var written = 0
            while written < bytes.count, let start = bytes.baseAddress {
                let count = Darwin.write(file, start + written, bytes.count - written)
                if count < 0, errno == EINTR { continue }
                guard count > 0 else { return false }
                written += count
            }
            return true
        }
    }
}
