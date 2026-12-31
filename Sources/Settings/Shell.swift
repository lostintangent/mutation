import AppKit

/// The shell new terminals start: the one Settings names, or the login shell.
extension TerminalSettings {
    /// The shell Settings names for new terminals, or `nil` for the login shell.
    static var namedShell: String? {
        let shell = TerminalSettings().shell.trimmingCharacters(in: .whitespaces)
        return shell.isEmpty ? nil : shell
    }

    /// The name of the shell new terminals start, such as bash, which a paste at its prompt goes to.
    static var shellName: String { URL(filePath: namedShell ?? loginShell).lastPathComponent }

    /// The user's login shell, which new terminals start unless Settings names another, or zsh as the server takes it.
    static var loginShell: String {
        let shell = getpwuid(getuid()).map { String(cString: $0.pointee.pw_shell) } ?? ""
        return FileManager.default.runs(shell) ? shell : "/bin/zsh"
    }

    /// The shells /etc/shells lists that can run, which the system offers as login shells.
    static func listedShells() -> [String] {
        let list = (try? String(contentsOfFile: "/etc/shells", encoding: .utf8)) ?? ""
        let shells = list.split(whereSeparator: \.isNewline).map { $0.trimmingCharacters(in: .whitespaces) }
            .filter(FileManager.default.runs)
        return shells.reduce(into: []) { if !$0.contains($1) { $0.append($1) } }
    }

    /// Picks any shell that runs in the system's open panel, as a sheet on the key window, starting where Homebrew puts
    /// the shells it installs. It's AppKit's panel because SwiftUI's file importer has no way to keep a link's path, as
    /// `resolvesAliases` does below.
    @MainActor static func chooseShell() {
        let panel = NSOpenPanel()
        panel.message = "Choose the shell new terminals start."
        panel.prompt = "Choose"
        panel.showsHiddenFiles = true
        panel.treatsFilePackagesAsDirectories = true
        // A shell Homebrew links keeps its link's path, which an upgrade doesn't move.
        panel.resolvesAliases = false
        panel.delegate = ShellPanel.shared
        let folder = ["/opt/homebrew/bin", "/usr/local/bin"].first { FileManager.default.fileExists(atPath: $0) }
        panel.directoryURL = URL(filePath: folder ?? "/bin", directoryHint: .isDirectory)
        let chosen = { (response: NSApplication.ModalResponse) in
            if response == .OK, let url = panel.url { TerminalSettings().shell = url.path(percentEncoded: false) }
        }
        if let window = NSApp.keyWindow { panel.beginSheetModal(for: window, completionHandler: chosen) }
        else { panel.begin(completionHandler: chosen) }
    }
}

extension FileManager {
    /// Whether a path is absolute and names a file that runs, as the server needs of a shell.
    func runs(_ path: String) -> Bool {
        var isFolder: ObjCBool = false
        return path.hasPrefix("/") && fileExists(atPath: path, isDirectory: &isFolder) && !isFolder.boolValue
            && isExecutableFile(atPath: path)
    }
}

/// Lets the shell's open panel go into any folder and choose only a file that runs.
@MainActor private final class ShellPanel: NSObject, NSOpenSavePanelDelegate {
    static let shared = ShellPanel()

    func panel(_ sender: Any, shouldEnable url: URL) -> Bool {
        var isFolder: ObjCBool = false
        let path = url.path(percentEncoded: false)
        return FileManager.default.fileExists(atPath: path, isDirectory: &isFolder) && isFolder.boolValue
            || FileManager.default.runs(path)
    }
}
