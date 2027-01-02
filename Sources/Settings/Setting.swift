import AppKit

/// One of Settings' rows, which the list under the gear shows and the palette finds: its name, its symbol, and its
/// control, which says the value it shows and what a click or Return changes. Each change is saved as it's made, and
/// every open terminal follows it at once.
@MainActor struct Setting: Identifiable, Equatable {
    let title: String
    let symbol: String
    /// Whether a hairline comes before the row, dividing how the terminals look, the keyboard, and the rest.
    var startsGroup = false
    /// What a choice's list says under its choices.
    var note: String?
    var tooltip: String?
    let control: Control

    enum Control {
        /// A choice: the title of the one in use, and the list a click opens.
        case choice(inUse: @MainActor (TerminalSettings) -> String, list: @MainActor () -> Palette.List)
        /// A size between two buttons.
        case size
        /// The hotkey, which a click records.
        case hotkey
        /// A switch, and where it's saved. Each is on until it's turned off.
        case toggle(ReferenceWritableKeyPath<TerminalSettings, Bool>)
    }

    nonisolated var id: String { title }
    nonisolated static func == (one: Setting, other: Setting) -> Bool { one.id == other.id }

    /// What the row shows at its trailing end, and VoiceOver reads after its name. A view passes the settings it holds,
    /// so it draws again as the value changes.
    func value(in settings: TerminalSettings) -> String {
        switch control {
        case .choice(let inUse, _): inUse(settings)
        case .size: settings.size.formatted()
        case .hotkey where HotkeyListener.shared.isRecording: "Type a hotkey"
        case .hotkey: settings.hotkey?.description ?? "Record Hotkey"
        case .toggle(let saved): settings[keyPath: saved] ? "On" : "Off"
        }
    }

    /// What a click or Return on the row does: a choice shows its list with `show`, under its own name, a switch flips,
    /// and the hotkey starts or stops recording what's typed in `window`. Any other row stops a recording.
    func act(in window: NSWindow?, show: (Palette.List) -> Void) {
        let listener = HotkeyListener.shared
        if case .hotkey = control, !listener.isRecording { return listener.record(in: window) }
        listener.stopRecording()
        switch control {
        case .choice(_, let choices):
            var list = choices()
            list.placeholder = title
            show(list)
        case .toggle(let saved): TerminalSettings()[keyPath: saved].toggle()
        case .size, .hotkey: break
        }
    }

    /// The keys that step Font Size while its row is selected, and how far: − and +, and = for + without Shift.
    static let steps: [Character: Double] = ["-": -1, "+": 1, "=": 1]

    /// Steps Font Size a number of points, within the sizes a terminal draws.
    static func stepFontSize(by points: Double) {
        let settings = TerminalSettings()
        settings.fontSize = (settings.size + points).clamped(to: TerminalSettings.sizes)
    }
}

// MARK: - The settings

extension Setting {
    static let all = [theme, font, fontSize, cursor, optionAsMeta, hotkey, shell, keepAwake, menuBarItem, showsSize,
                      asksBeforeClosing, asksBeforePasting]

    static let theme = Setting(title: "Theme", symbol: Symbol.theme,
                               control: .choice(inUse: { _ in Gallery.shared.chosen.name }) { Gallery.shared.list })

    /// SF Mono, then the other monospaced families this Mac has, each drawn in its own face.
    static let font = Setting(
        title: "Font", symbol: "textformat", control: .choice(inUse: { title(ofFamily: $0.fontFamily) }) {
            let settings = TerminalSettings(), families = [""] + TerminalSettings.monospacedFamilies()
            return list(families.map { ($0, title(ofFamily: $0), .sample(family: $0)) }, inUse: settings.fontFamily,
                        previews: true) { settings.fontFamily = $0 }
        })

    static let fontSize = Setting(title: "Font Size", symbol: "textformat.size", control: .size)

    static let cursor = Setting(
        title: "Cursor", symbol: "character.cursor.ibeam",
        note: "A program can still ask for its own, as Neovim does while you insert, and yours comes back when it exits.",
        control: .choice(inUse: { settings in
            TerminalSettings.cursorShapes.first { $0.shape == settings.cursorShape }?.title ?? "Block"
        }) {
            let settings = TerminalSettings()
            return list(TerminalSettings.cursorShapes.map { ($0.shape.rawValue, $0.title, .cursor($0.shape)) },
                        inUse: settings.cursorShape.rawValue, previews: true) {
                settings.cursorShape = .init(rawValue: $0) ?? .block
            }
        })

    static let optionAsMeta = Setting(
        title: "Option as Meta", symbol: "option", startsGroup: true,
        note: "A Meta key sends Escape and the key, for shortcuts such as ⌥B and ⌥F at the prompt and in Emacs. "
            + "An Option key that isn't Meta types characters such as é and ∂.",
        control: .choice(inUse: { settings in
            TerminalSettings.metaChoices.first { $0.name == settings.metaChoice }?.title ?? "Off"
        }) {
            let settings = TerminalSettings()
            return list(TerminalSettings.metaChoices.map { ($0.name, $0.title, nil) }, inUse: settings.metaChoice) {
                settings.metaChoice = $0
            }
        })

    static let hotkey = Setting(title: "Quick Terminal Hotkey", symbol: "keyboard",
                                tooltip: "Works from any app. ⌃` is the usual choice.", control: .hotkey)

    /// The login shell, which is the default, then the others `/etc/shells` lists, the one in use if it's none of
    /// those, and Other, which picks one in the system's open panel.
    static let shell = Setting(
        title: "Shell", symbol: "terminal", startsGroup: true,
        note: "The next terminal that opens starts it, and open ones keep theirs.",
        control: .choice(inUse: { $0.shell.isEmpty ? loginShellTitle : $0.shell }) {
            let settings = TerminalSettings(), other = "Other…"
            var shells = TerminalSettings.listedShells().filter { $0 != TerminalSettings.loginShell }
            if !settings.shell.isEmpty, !shells.contains(settings.shell) { shells.append(settings.shell) }
            return list([("", loginShellTitle, nil)] + (shells + [other]).map { ($0, $0, nil) }, inUse: settings.shell) {
                if $0 == other { TerminalSettings.chooseShell() } else { settings.shell = $0 }
            }
        })

    static let keepAwake = Setting(
        title: "Keep Awake", symbol: "cup.and.saucer",
        note: "Stays on after you quit Mutation. It uses more battery, and closing the lid still puts your Mac to sleep.",
        control: .choice(inUse: { $0.keepAwake.title }) {
            let settings = TerminalSettings()
            return list(KeepAwake.allCases.map { ($0.rawValue, $0.title, nil) }, inUse: settings.keepAwake.rawValue) {
                settings.keepAwake = KeepAwake(rawValue: $0) ?? .off
                KeepAwake.changed()
            }
        })

    static let menuBarItem = Setting(title: "Show Quick Terminal in Menu Bar", symbol: "menubar.rectangle",
                                     control: .toggle(\.showsMenuBarItem))
    static let showsSize = Setting(title: "Show size while resizing", symbol: "ruler",
                                   control: .toggle(\.showsSizeWhileResizing))
    static let asksBeforeClosing = Setting(title: "Ask before closing a running program", symbol: "xmark.circle",
                                           control: .toggle(\.asksBeforeClosing))
    static let asksBeforePasting = Setting(title: "Ask before pasting several lines", symbol: "doc.on.clipboard",
                                           control: .toggle(\.asksBeforePasting))

    /// A list that starts on the choice in use and saves the one chosen. One that `previews` saves each choice as the
    /// selection moves to it, and puts back the one in use if the list closes without choosing.
    private static func list(_ choices: [(id: String, title: String, detail: Palette.Row.Detail?)], inUse: String,
                             previews: Bool = false,
                             save: @escaping @MainActor (String) -> Void) -> Palette.List {
        let rows = choices.map { choice in
            Palette.Row(id: choice.id, title: choice.title, detail: choice.detail) { _ in save(choice.id) }
        }
        // A font that's no longer installed draws as the first choice does.
        let chosen = rows.first { $0.id == inUse } ?? rows.first
        var list = Palette.List(sections: { Palette.rank([.init(title: nil, rows: rows)], for: $0) }, chosen: chosen?.id)
        if previews {
            list.preview = { save($0.id) }
            list.cancel = { save(inUse) }
        }
        return list
    }

    /// The name of a family as the list shows it, with SF Mono for the system's font or one no longer installed.
    private static func title(ofFamily family: String) -> String {
        family.isEmpty || NSFontManager.shared.availableMembers(ofFontFamily: family) == nil ? "SF Mono" : family
    }

    private static var loginShellTitle: String {
        "Login Shell (\(URL(filePath: TerminalSettings.loginShell).lastPathComponent))"
    }
}
