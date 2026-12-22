import AppKit

/// One of Settings' rows, which the list under the gear shows and the palette finds: its name, its symbol, the value
/// it shows and what a click or Return does with it. Each change is saved as it's made, and every open terminal
/// follows it at once.
enum Setting: String, CaseIterable {
    case theme = "Theme"
    case font = "Font"
    case fontSize = "Font Size"
    case cursor = "Cursor"
    case optionAsMeta = "Option as Meta"
    case hotkey = "Quick Terminal Hotkey"
    case shell = "Shell"
    case menuBarItem = "Show Quick Terminal in Menu Bar"
    case showsSize = "Show size while resizing"
    case asksBeforeClosing = "Ask before closing a running program"
    case asksBeforePasting = "Ask before pasting several lines"

    var title: String { rawValue }

    /// What the row holds: a choice that opens a list of choices, a size between two buttons, the hotkey, which
    /// records, or a switch.
    enum Kind { case choice, size, hotkey, toggle }

    var kind: Kind {
        switch self {
        case .theme, .font, .cursor, .optionAsMeta, .shell: .choice
        case .fontSize: .size
        case .hotkey: .hotkey
        case .menuBarItem, .showsSize, .asksBeforeClosing, .asksBeforePasting: .toggle
        }
    }

    var symbol: String {
        switch self {
        case .theme: Symbol.theme
        case .font: "textformat"
        case .fontSize: "textformat.size"
        case .cursor: "character.cursor.ibeam"
        case .optionAsMeta: "option"
        case .hotkey: "keyboard"
        case .shell: "terminal"
        case .menuBarItem: "menubar.rectangle"
        case .showsSize: "ruler"
        case .asksBeforeClosing: "xmark.circle"
        case .asksBeforePasting: "doc.on.clipboard"
        }
    }

    /// Whether a hairline comes before the row, dividing how the terminals look, the keyboard, and the rest.
    var startsGroup: Bool { self == .optionAsMeta || self == .shell }

    /// What a choice's list says under its choices.
    var note: String? {
        switch self {
        case .optionAsMeta:
            "A Meta key sends Escape and the key, for shortcuts such as ⌥B and ⌥F at the prompt and in Emacs. "
                + "An Option key that isn't Meta types characters such as é and ∂."
        case .cursor:
            "A program can still ask for its own, as Neovim does while you insert, and yours comes back when it exits."
        case .shell: "The next terminal that opens starts it, and open ones keep theirs."
        default: nil
        }
    }

    var tooltip: String? { self == .hotkey ? "Works from any app. ⌃` is the usual choice." : nil }

    /// What the row shows at its trailing end, and VoiceOver reads after its name. A view passes the settings it holds,
    /// so it draws again as the value changes.
    @MainActor func value(in settings: TerminalSettings) -> String {
        switch self {
        case .theme: return Gallery.shared.chosen.name
        case .font: return Self.title(ofFamily: settings.fontFamily)
        case .fontSize: return settings.size.formatted()
        case .cursor:
            return TerminalSettings.cursorShapes.first { $0.shape == settings.cursorShape }?.title ?? "Block"
        case .optionAsMeta:
            return TerminalSettings.metaChoices.first { $0.name == settings.metaChoice }?.title ?? "Off"
        case .hotkey:
            if HotkeyListener.shared.isRecording { return "Type a hotkey" }
            return settings.hotkey.flatMap(Hotkey.init(rawValue:))?.description ?? "Record Hotkey"
        case .shell: return settings.shell.isEmpty ? Self.loginShellTitle : settings.shell
        case .menuBarItem, .showsSize, .asksBeforeClosing, .asksBeforePasting:
            return isOn(in: settings) ? "On" : "Off"
        }
    }

    /// What a click or Return on the row does: a choice shows its list with `show`, a switch flips, and the hotkey
    /// starts or stops recording what's typed in `window`. Any other row stops a recording.
    @MainActor func act(in window: NSWindow?, show: (Palette.List) -> Void) {
        let listener = HotkeyListener.shared
        if self != .hotkey { listener.stopRecording() }
        switch kind {
        case .choice: if let choices { show(choices) }
        case .toggle: flip()
        case .hotkey: listener.isRecording ? listener.stopRecording() : listener.record(in: window)
        case .size: break
        }
    }

    // MARK: Switches

    /// Where a switch is saved. Each is on until it's turned off.
    private var saved: ReferenceWritableKeyPath<TerminalSettings, Bool>? {
        switch self {
        case .menuBarItem: \.showsMenuBarItem
        case .showsSize: \.showsSizeWhileResizing
        case .asksBeforeClosing: \.asksBeforeClosing
        case .asksBeforePasting: \.asksBeforePasting
        case .theme, .font, .fontSize, .cursor, .optionAsMeta, .hotkey, .shell: nil
        }
    }

    func isOn(in settings: TerminalSettings) -> Bool { saved.map { settings[keyPath: $0] } ?? false }

    func flip() {
        if let saved { TerminalSettings()[keyPath: saved].toggle() }
    }

    // MARK: Font Size

    /// The keys that step Font Size while its row is selected, and how far: − and +, and = for + without Shift.
    static let steps: [Character: Double] = ["-": -1, "+": 1, "=": 1]

    /// Steps the size a number of points, within the sizes a terminal draws.
    func step(by points: Double) {
        let settings = TerminalSettings()
        settings.fontSize = (settings.size + points).clamped(to: TerminalSettings.sizes)
    }

    // MARK: Choices

    /// A choice's list. Theme's, Font's and Cursor's show the selected choice on every terminal as the selection moves.
    @MainActor var choices: Palette.List? {
        let settings = TerminalSettings()
        switch self {
        case .theme: return Gallery.shared.list
        case .font:
            // SF Mono, then the other monospaced families this Mac has, each drawn in its own face.
            let families = [""] + TerminalSettings.monospacedFamilies()
            return list(families.map { ($0, Self.title(ofFamily: $0), .sample(family: $0)) },
                        inUse: settings.fontFamily, previews: true) { settings.fontFamily = $0 }
        case .cursor:
            return list(TerminalSettings.cursorShapes.map { ($0.shape.rawValue, $0.title, .cursor($0.shape)) },
                        inUse: settings.cursorShape.rawValue, previews: true) {
                settings.cursorShape = .init(rawValue: $0) ?? .block
            }
        case .optionAsMeta:
            return list(TerminalSettings.metaChoices.map { ($0.name, $0.title, nil) }, inUse: settings.metaChoice) {
                settings.metaChoice = $0
            }
        case .shell:
            // The login shell, which is the default, then the others `/etc/shells` lists, the one in use if it's none
            // of those, and Other, which picks one in the system's open panel.
            var shells = TerminalSettings.listedShells().filter { $0 != TerminalSettings.loginShell }
            if !settings.shell.isEmpty, !shells.contains(settings.shell) { shells.append(settings.shell) }
            let other = "Other…"
            let choices: [Choice] = [("", Self.loginShellTitle, nil)] + (shells + [other]).map { ($0, $0, nil) }
            return list(choices, inUse: settings.shell) {
                if $0 == other { Self.chooseShell() } else { settings.shell = $0 }
            }
        case .fontSize, .hotkey, .menuBarItem, .showsSize, .asksBeforeClosing, .asksBeforePasting: return nil
        }
    }

    private typealias Choice = (id: String, title: String, detail: Palette.Row.Detail?)

    /// A list that starts on the choice in use and saves the one chosen. One that `previews` saves each choice as the
    /// selection moves to it, and puts back the one in use if the list closes without choosing.
    private func list(_ choices: [Choice], inUse: String, previews: Bool = false,
                      save: @escaping @MainActor (String) -> Void) -> Palette.List {
        let rows = choices.map { choice in
            Palette.Row(id: choice.id, title: choice.title, detail: choice.detail) { _ in save(choice.id) }
        }
        // A font that's no longer installed draws as the first choice does.
        let chosen = rows.first { $0.id == inUse } ?? rows.first
        var list = Palette.List(placeholder: title,
                                sections: { Palette.rank([.init(title: nil, rows: rows)], for: $0) },
                                chosen: chosen?.id)
        if previews {
            list.preview = { save($0.id) }
            list.cancel = { save(inUse) }
        }
        return list
    }

    /// The name of a family as the list shows it, with SF Mono for the system's font or one no longer installed.
    @MainActor private static func title(ofFamily family: String) -> String {
        family.isEmpty || NSFontManager.shared.availableMembers(ofFontFamily: family) == nil ? "SF Mono" : family
    }

    private static var loginShellTitle: String {
        "Login Shell (\(URL(filePath: TerminalSettings.loginShell).lastPathComponent))"
    }

    /// Picks any shell that runs in the system's open panel, as a sheet on the key window, starting where Homebrew puts
    /// the shells it installs. It's AppKit's panel because SwiftUI's file importer has no way to keep a link's path, as
    /// `resolvesAliases` does below.
    @MainActor private static func chooseShell() {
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

/// Lets the shell's open panel go into any folder and choose only a file that runs.
@MainActor private final class ShellPanel: NSObject, NSOpenSavePanelDelegate {
    static let shared = ShellPanel()

    func panel(_ sender: Any, shouldEnable url: URL) -> Bool {
        var isFolder: ObjCBool = false
        let path = url.path(percentEncoded: false)
        return FileManager.default.fileExists(atPath: path, isDirectory: &isFolder) && isFolder.boolValue
            || TerminalSettings.runs(path)
    }
}
