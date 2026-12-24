import Foundation
import Mutation
import ThrushServer

/// The app's executable runs as the app, as its server, as the supervisor of one of the server's terminals, or as the
/// `mutation` command each terminal has.
@main
enum Main {
    @MainActor static func main() {
        TerminalServer.runShellIfLaunched()
        if URL(filePath: CommandLine.arguments[0]).lastPathComponent == CLI.name {
            CLI.run()
        } else if CommandLine.arguments.contains(Server.argument) {
            Server.serve()
        } else {
            // An update moves the server onto this build before any terminal attaches to it.
            Server.update()
            MutationApp.main()
        }
    }
}
