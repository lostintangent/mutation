import Mutation
import ThrushServer

/// The app's executable runs as the app, as its server, or as the supervisor of one of the server's terminals.
@main
enum Main {
    @MainActor static func main() {
        TerminalServer.runShellIfLaunched()
        if CommandLine.arguments.contains(Server.argument) {
            Server.serve()
        } else {
            // An update moves the server onto this build before any terminal attaches to it.
            Server.update()
            MutationApp.main()
        }
    }
}
