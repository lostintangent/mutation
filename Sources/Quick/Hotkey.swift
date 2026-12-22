import AppKit
import Carbon.HIToolbox

/// A key and its modifiers that reach Mutation from any app, as the quick terminal's hotkey does. Settings saves it as
/// its key code and the way it reads, such as `50 ⌃``, so a launch argument can set one as well.
struct Hotkey: Equatable, RawRepresentable {
    /// The key's virtual key code, which names its place on the keyboard rather than what it types.
    var keyCode: UInt16
    var modifiers: NSEvent.ModifierFlags
    /// What the key reads as, such as ` or F5.
    var key: String

    /// The keys that type nothing a menu could show, by key code.
    private static let names: [Int: String] = [
        kVK_Return: "↩", kVK_Tab: "⇥", kVK_Space: "Space", kVK_LeftArrow: "←", kVK_RightArrow: "→",
        kVK_DownArrow: "↓", kVK_UpArrow: "↑", kVK_Home: "↖", kVK_End: "↘", kVK_PageUp: "⇞", kVK_PageDown: "⇟",
        kVK_F1: "F1", kVK_F2: "F2", kVK_F3: "F3", kVK_F4: "F4", kVK_F5: "F5", kVK_F6: "F6", kVK_F7: "F7",
        kVK_F8: "F8", kVK_F9: "F9", kVK_F10: "F10", kVK_F11: "F11", kVK_F12: "F12", kVK_F13: "F13", kVK_F14: "F14",
        kVK_F15: "F15", kVK_F16: "F16", kVK_F17: "F17", kVK_F18: "F18", kVK_F19: "F19", kVK_F20: "F20",
    ]

    init(keyCode: UInt16, modifiers: NSEvent.ModifierFlags, key: String) {
        self.keyCode = keyCode
        self.modifiers = modifiers.intersection([.control, .option, .shift, .command])
        self.key = key
    }

    /// The hotkey a key press makes. It needs a modifier other than Shift, or a function key, so typing alone never
    /// makes one.
    init?(_ event: NSEvent) {
        let modifiers = event.modifierFlags.intersection([.control, .option, .shift, .command])
        let name = Self.names[Int(event.keyCode)]
        guard let key = name ?? event.characters(byApplyingModifiers: [])?.uppercased(), !key.isEmpty,
              key.unicodeScalars.allSatisfy({ !CharacterSet.controlCharacters.contains($0) }),
              !modifiers.subtracting(.shift).isEmpty || name?.hasPrefix("F") == true else { return nil }
        self.init(keyCode: event.keyCode, modifiers: modifiers, key: key)
    }

    /// The hotkey as Settings and the menus show it, such as ⌃`.
    var description: String { modifiers.symbols + key }

    var rawValue: String { "\(keyCode) \(description)" }

    init?(rawValue: String) {
        let parts = rawValue.split(separator: " ", maxSplits: 1)
        guard parts.count == 2, let keyCode = UInt16(parts[0]) else { return nil }
        var key = parts[1], modifiers: NSEvent.ModifierFlags = []
        while key.count > 1,
              let (modifier, symbol) = NSEvent.ModifierFlags.symbols.first(where: { key.hasPrefix($0.1) }) {
            modifiers.insert(modifier)
            key = key.dropFirst(symbol.count)
        }
        self.init(keyCode: keyCode, modifiers: modifiers, key: String(key))
    }

    fileprivate var carbonModifiers: UInt32 {
        var flags = 0
        if modifiers.contains(.control) { flags |= controlKey }
        if modifiers.contains(.option) { flags |= optionKey }
        if modifiers.contains(.shift) { flags |= shiftKey }
        if modifiers.contains(.command) { flags |= cmdKey }
        return UInt32(flags)
    }
}

extension NSEvent.ModifierFlags {
    /// The modifiers a shortcut shows, in the order a Mac shows them.
    fileprivate static let symbols: [(NSEvent.ModifierFlags, String)] =
        [(.control, "⌃"), (.option, "⌥"), (.shift, "⇧"), (.command, "⌘")]

    /// How a shortcut shows these modifiers, such as ⌃⌘.
    var symbols: String { Self.symbols.filter { contains($0.0) }.map(\.1).joined() }
}

/// Listens from any app for the hotkey Settings keeps, which brings the quick terminal and sends it away, and records
/// a new one.
@MainActor @Observable package final class HotkeyListener {
    static let shared = HotkeyListener()

    /// The defaults key Settings keeps the hotkey under.
    package nonisolated static let key = "quickTerminalHotkey"

    /// Whether Settings is recording a new hotkey, while the old one types into it rather than calling the sheet.
    private(set) var isRecording = false { didSet { listen() } }
    /// The hotkey it listens for.
    @ObservationIgnored private(set) var hotkey: Hotkey?
    @ObservationIgnored private var registered: EventHotKeyRef?
    @ObservationIgnored private var handler: EventHandlerRef?
    @ObservationIgnored private var recorder: Any?

    /// Listens for the hotkey Settings holds now. It goes through the system's hotkeys, which need no Accessibility
    /// permission. The system keeps a key from Mutation that another app has.
    func listen() {
        let saved = isRecording ? nil : UserDefaults.standard.string(forKey: Self.key).flatMap(Hotkey.init(rawValue:))
        guard saved != hotkey else { return }
        hotkey = saved
        if handler == nil {
            var pressed = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
            InstallEventHandler(GetApplicationEventTarget(), { _, _, _ in
                // The system calls it on the main thread, from the app's event loop.
                MainActor.assumeIsolated { QuickTerminal.shared.toggle() }
                return noErr
            }, 1, &pressed, nil, &handler)
        }
        if let registered { UnregisterEventHotKey(registered) }
        registered = nil
        guard let hotkey else { return }
        // The signature is Mutation's own, "Mutn", and the app has only the one hotkey.
        let id = EventHotKeyID(signature: 0x4D75_746E, id: 1)
        RegisterEventHotKey(UInt32(hotkey.keyCode), hotkey.carbonModifiers, id, GetApplicationEventTarget(), 0,
                            &registered)
    }

    /// Records the next key typed in `window` with a modifier as the hotkey. Esc stops recording, and Delete clears the
    /// hotkey. Every other key typed in the window goes to the recording until it stops. It watches AppKit's key events
    /// because the system registers a hotkey by its key code, which SwiftUI's key presses don't carry.
    func record(in window: NSWindow?) {
        guard let window, recorder == nil else { return }
        isRecording = true
        recorder = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self, weak window] event in
            guard event.window === window else { return event }
            MainActor.assumeIsolated { self?.record(event) }
            return nil
        }
    }

    func stopRecording() {
        guard let recorder else { return }
        NSEvent.removeMonitor(recorder)
        self.recorder = nil
        isRecording = false
    }

    private func record(_ key: NSEvent) {
        let defaults = UserDefaults.standard
        switch Int(key.keyCode) {
        case kVK_Escape: break
        case kVK_Delete, kVK_ForwardDelete: defaults.removeObject(forKey: Self.key)
        default:
            guard let hotkey = Hotkey(key) else { return NSSound.beep() }
            defaults.set(hotkey.rawValue, forKey: Self.key)
        }
        stopRecording()
    }
}
