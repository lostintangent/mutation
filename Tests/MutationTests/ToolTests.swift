import Foundation
import Testing
@testable import Mutation

struct ToolTests {
    /// The stand-in's own folder is on PATH too, so finding the tool skips it, or the stand-in would run itself.
    @Test func aToolIsFoundOnPathButNeverWhereItsStandInIs() throws {
        let (own, other) = (try folder(), try folder())
        try tool(in: own)
        try tool(in: other)
        let path = "\(own.path(percentEncoded: false)):\(other.path(percentEncoded: false))"
        #expect(Tool.find("tern", on: path, skipping: own) == other.appending(path: "tern"))
        #expect(Tool.find("tern", on: own.path(percentEncoded: false), skipping: own) == nil)
    }

    /// A script that fails gives its exit status, and one that ends well with no tool on PATH gives 1, so the stand-in
    /// never runs itself.
    @Test func anInstallThatPutsNoToolOnPathFailsWithTheScriptsStatus() throws {
        let (own, installed) = (try folder(), try folder())
        let path = "\(installed.path(percentEncoded: false)):\(own.path(percentEncoded: false))"
        let script = try folder().appending(path: "install.sh")
        func install(_ body: String) throws -> Result<URL, Tool.Failure> {
            try Data(body.utf8).write(to: script)
            return Tool.install("tern", from: script, path: path, skipping: own)
        }

        #expect(try install("exit 3").failure?.status == 3)
        #expect(try install("exit 0").failure?.status == 1)
        try tool(in: own)
        #expect(try install("exit 0").failure?.status == 1, "The stand-in's own folder holds no tool.")
        let tern = installed.appending(path: "tern").path(percentEncoded: false)
        #expect(try install("printf '#!/bin/sh\\n' > \(tern) && chmod +x \(tern)") == .success(URL(filePath: tern)))
        let missing = own.appending(path: "missing.sh")
        #expect(Tool.install("tern", from: missing, path: path, skipping: own).failure?.status != 0,
                "A script that doesn't download never runs.")
    }

    private func folder() throws -> URL {
        let folder = URL.temporaryDirectory.appending(path: "tool-\(UUID().uuidString)", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        return folder
    }

    private func tool(in folder: URL) throws {
        let tool = folder.appending(path: "tern")
        try Data("#!/bin/sh\n".utf8).write(to: tool)
        try FileManager.default.setAttributes([.posixPermissions: 0o755],
                                              ofItemAtPath: tool.path(percentEncoded: false))
    }
}

private extension Result {
    var failure: Failure? {
        if case .failure(let failure) = self { failure } else { nil }
    }
}
