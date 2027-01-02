import Darwin
import Foundation
import ServiceManagement
import ThrushServer

/// The app's own server: the app's executable run as its login item, which keeps every terminal running when the app
/// quits.
///
/// The server keeps its address and its process in its file, as `TerminalServer` does for any app, so the app knows
/// where its terminals are before the server answers, a server that restarts comes back where the app's terminals left
/// it, and the app that an update brings in can move the server onto the new build with every terminal.
package enum Server {
    /// The argument that runs the app's executable as the server.
    package static let argument = "--server"

    package static let file = MutationApp.folder.appending(path: "Server.json")

    /// A server to use in place of the app's own, as the `server` default, for tests and working on the app.
    private static let override = UserDefaults.standard.string(forKey: "server").flatMap(URL.init(string:))

    /// The most terminals the server keeps. Hidden tabs keep theirs attached, so it's well past the tabs anyone opens.
    private static let limit = 128
    /// The rows of history each terminal keeps, which a client gets whole when it attaches.
    private static let historyLimit = 10_000

    // MARK: The app

    /// Where the app's terminals attach, with the server's secret.
    static func url() -> URL { override ?? TerminalServer.url(file: file) }

    /// Starts the server when it isn't running, as the app's login item, or as a process of its own when the system
    /// won't run that.
    static func start() {
        guard override == nil, !isRunning else { return }
        let label = (Bundle.main.bundleIdentifier ?? "") + ".server"
        let agent = SMAppService.agent(plistName: label + ".plist")
        Task.detached {
            // launchd starts the login item as it's registered, at login and after a crash, but not after it has closed
            // its terminals. Then the app asks launchd to start it, since a server the app started itself would count
            // as the app's, and the Dock would show the app running in the background after it quits.
            if agent.status == .enabled {
                if kickstart(label), await serves() { return }
                // launchd runs only the build that registered the login item, so another build registers it again.
                try? await agent.unregister()
            }
            do { try agent.register() } catch {
                let message = "Mutation couldn't add its server as a login item: \(error)\n"
                FileHandle.standardError.write(Data(message.utf8))
            }
            if agent.status == .enabled, await serves() { return }
            try? spawn()
        }
    }

    /// Closes every terminal along with the server, which starts again when the app next opens.
    static func end() {
        guard override == nil, let process = TerminalServer.process(file: file) else { return }
        kill(process, SIGTERM)
    }

    /// Moves a server that an older build runs onto this one, keeping every terminal, once an update has put this build
    /// where the server's executable was. The server runs this build in its own place, as the same process, and listens
    /// again within a moment, which the app waits for so its terminals attach to this build rather than reconnect to
    /// it.
    package static func update() {
        if override == nil { TerminalServer.update(file: file) }
    }

    private static var isRunning: Bool { TerminalServer.process(file: file) != nil }

    /// Asks launchd to start a login item, and whether it took the request.
    private static func kickstart(_ label: String) -> Bool {
        let launchctl = Process()
        launchctl.executableURL = URL(filePath: "/bin/launchctl")
        launchctl.arguments = ["kickstart", "gui/\(getuid())/\(label)"]
        launchctl.standardOutput = FileHandle.nullDevice
        launchctl.standardError = FileHandle.nullDevice
        guard (try? launchctl.run()) != nil else { return false }
        launchctl.waitUntilExit()
        return launchctl.terminationStatus == 0
    }

    /// Whether a server records its process within a few seconds, which a start at login can take.
    private static func serves() async -> Bool {
        for _ in 0..<100 {
            if isRunning { return true }
            try? await Task.sleep(for: .milliseconds(50))
        }
        return isRunning
    }

    private static func spawn() throws {
        let server = Process()
        server.executableURL = Bundle.main.executableURL
        server.arguments = [argument]
        server.standardInput = FileHandle.nullDevice
        server.standardOutput = FileHandle.nullDevice
        try server.run()
    }

    // MARK: The server

    /// Serves terminals at the app's address until the system ends the server, keeping the Mac awake while Settings
    /// ask. Each shell has the `mutation` command and the tools' stand-ins, in a folder last on its PATH after
    /// `~/.local/bin`, where tools such as `tern` install, and the ID of its split in `MUTATION_SPLIT`.
    package static func serve() {
        // The server leaves the app's process group, so it outlives the app that started it.
        setsid()
        KeepAwake.followSettings()
        let tools = URL.homeDirectory.appending(path: ".local/bin").path(percentEncoded: false)
        let path = "/usr/bin:/bin:/usr/sbin:/sbin:\(tools):" + CLI.folder.path(percentEncoded: false)
        do {
            try TerminalServer(file: file, limit: limit, historyLimit: historyLimit) { id in
                var variables = ["PATH": path]
                variables[CLI.split] = id
                return variables
            }.run()
        } catch {
            FileHandle.standardError.write(Data("Mutation's server stopped: \(error)\n".utf8))
            exit(EXIT_FAILURE)
        }
    }
}
