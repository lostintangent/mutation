import Foundation
import Mutation
import ThrushServer

/// The app's executable runs as the app, as its server, as the supervisor of one of the server's terminals, or as the
/// `mutation` command or a tool's stand-in, which each terminal has.
@main
enum Main {
    @MainActor static func main() {
        TerminalServer.runShellIfLaunched()
        let name = URL(filePath: CommandLine.arguments[0]).lastPathComponent
        if name == CLI.name {
            CLI.run()
        } else if let repository = Tool.repositories[name] {
            Tool.run(name, from: repository)
        } else if CommandLine.arguments.contains(Server.argument) {
            Server.serve()
        } else {
            // An update moves the server onto this build before any terminal attaches to it.
            Server.update()
            MutationApp.main()
        }
    }
}
