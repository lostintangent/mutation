import Foundation
import Testing
@testable import Mutation

struct ServerTests {
    @Test func aServerIsKnownByItsArgumentsAfterAnUpdateTakesItsExecutable() throws {
        let folder = URL.temporaryDirectory.appending(path: "thrush-server-\(UUID().uuidString)", directoryHint: .isDirectory)
        let executable = folder.appending(path: "Mutation.app/Contents/MacOS/Mutation")
        try FileManager.default.createDirectory(at: executable.deletingLastPathComponent(), withIntermediateDirectories: true)
        try FileManager.default.copyItem(at: URL(filePath: "/bin/sleep"), to: executable)
        let process = Process()
        process.executableURL = executable
        process.arguments = ["30"]
        try process.run()
        defer { process.terminate() }
        let arguments = [executable.path(percentEncoded: false), "30"]
        let command = Server.command(of: process.processIdentifier)
        #expect(command?.arguments == arguments)
        #expect(command.map { URL(filePath: $0.path).resolvingSymlinksInPath() } == executable.resolvingSymlinksInPath())
        try FileManager.default.removeItem(at: folder)
        let replaced = Server.command(of: process.processIdentifier)
        #expect(replaced?.arguments == arguments, "A server whose app was replaced still runs with its arguments.")
        #expect(replaced?.path == command?.path, "It still names the path it ran from, where an update puts the new build.")

        #expect(Server.isServer(["Mutation", "--server"], executable: "Mutation"), "As launchd starts the login item.")
        #expect(Server.isServer([executable.path(percentEncoded: false), "--server"], executable: "Mutation"))
        #expect(!Server.isServer([executable.path(percentEncoded: false), "30"], executable: "Mutation"))
        #expect(!Server.isServer(["/bin/zsh", "--server"], executable: "Mutation"))
    }
}
