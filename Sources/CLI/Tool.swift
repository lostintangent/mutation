import Darwin
import Foundation

/// A first-party command line tool each shell has, which installs itself the first time it runs.
///
/// Its name is a stand-in: a link to the app's executable in the folder the server puts last on each shell's PATH.
/// Run, it finds the tool itself earlier on PATH and runs it in its place, or first installs it with the script in
/// its repository, which puts it in `~/.local/bin`, just before the stand-in's folder.
package enum Tool {
    /// Each tool's name, and the GitHub repository whose `scripts/install.sh` installs it.
    package static let repositories = ["tern": "lostintangent/tern", "toy": "lostintangent/toy-box-cli"]

    /// Why a tool couldn't be installed, and the status the stand-in exits with.
    struct Failure: Error, Equatable {
        let reason: String
        let status: Int32
    }

    /// Runs the tool named `name` with the stand-in's arguments, installing it first when PATH has none.
    package static func run(_ name: String, from repository: String) -> Never {
        let path = ProcessInfo.processInfo.environment["PATH"] ?? ""
        // zsh and bash remember where they found a command, so the stand-in can run after the tool is installed.
        if let tool = find(name, on: path, skipping: CLI.folder) { exec(tool) }
        say("Mutation is installing \(name) from github.com/\(repository).")
        let script = URL(string: "https://raw.githubusercontent.com/\(repository)/HEAD/scripts/install.sh")!
        switch install(name, from: script, path: path, skipping: CLI.folder) {
        case .success(let tool): exec(tool)
        case .failure(let failure):
            say(failure.reason)
            exit(failure.status)
        }
    }

    /// The first executable named `name` in a folder on `path`, other than `folder`, where its stand-in is.
    static func find(_ name: String, on path: String, skipping folder: URL) -> URL? {
        let own = canonical(folder.path(percentEncoded: false))
        for entry in path.split(separator: ":") where entry.hasPrefix("/") && canonical(String(entry)) != own {
            let tool = URL(filePath: String(entry), directoryHint: .isDirectory).appending(path: name)
            var isFolder: ObjCBool = false
            let file = tool.path(percentEncoded: false)
            if FileManager.default.fileExists(atPath: file, isDirectory: &isFolder), !isFolder.boolValue,
               FileManager.default.isExecutableFile(atPath: file) {
                return tool
            }
        }
        return nil
    }

    /// Downloads the install script and runs it once, then finds the tool it installed. A download or script that
    /// fails gives its status, and a script that ends well without putting the tool on PATH gives 1.
    static func install(_ name: String, from script: URL, path: String, skipping folder: URL) -> Result<URL, Failure> {
        let file = URL.temporaryDirectory.appending(path: "\(name)-install-\(UUID().uuidString).sh")
        defer { try? FileManager.default.removeItem(at: file) }
        // Piped into sh, a failed download would end in sh's 0, so the script runs only once it's all there.
        let downloaded = run("/usr/bin/curl", ["-fsSL", "-o", file.path(percentEncoded: false), script.absoluteString])
        guard downloaded == 0 else {
            return .failure(Failure(reason: "Mutation couldn't download \(name)'s install script.", status: downloaded))
        }
        let installed = run("/bin/sh", [file.path(percentEncoded: false)])
        guard installed == 0 else {
            return .failure(Failure(reason: "Mutation couldn't install \(name).", status: installed))
        }
        guard let tool = find(name, on: path, skipping: folder) else {
            return .failure(Failure(reason: "\(name)'s install script ended, but \(name) isn't on PATH.", status: 1))
        }
        return .success(tool)
    }

    /// Runs a program with nothing on stdin and its output on stderr, so what the tool prints stays its own, and
    /// returns its exit status, or 128 and the signal that ended it, as shells do.
    private static func run(_ program: String, _ arguments: [String]) -> Int32 {
        let process = Process()
        process.executableURL = URL(filePath: program)
        process.arguments = arguments
        process.standardInput = FileHandle.nullDevice
        process.standardOutput = FileHandle.standardError
        do { try process.run() } catch { return 1 }
        process.waitUntilExit()
        return process.terminationReason == .exit ? process.terminationStatus : 128 + process.terminationStatus
    }

    /// Runs the tool in the stand-in's place, with its arguments.
    private static func exec(_ tool: URL) -> Never {
        execv(tool.path(percentEncoded: false), CommandLine.unsafeArgv)
        say("Mutation couldn't run \(tool.path(percentEncoded: false)): \(String(cString: strerror(errno))).")
        exit(126)
    }

    private static func say(_ line: String) {
        FileHandle.standardError.write(Data((line + "\n").utf8))
    }

    /// A path with every link followed, or nil when nothing is there.
    private static func canonical(_ path: String) -> String? {
        guard let resolved = realpath(path, nil) else { return nil }
        defer { free(resolved) }
        return String(cString: resolved)
    }
}
