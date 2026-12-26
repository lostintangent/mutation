import AppKit
import SwiftUI

/// A close the window asks about first, since a terminal in it runs a program: the sheet's title, what's running and
/// what closing it does, and the close itself.
struct Closing {
    let title: String
    let message: String
    let close: () -> Void
}

extension WindowController {
    /// Closes something in the window, such as a split, a tab or several, at once when every terminal in it is at its
    /// prompt. When one is running a program, it asks first in the system's alert as a sheet on the window, unless the
    /// person said not to ask again. Close is the default, since ⇧⌘T brings a closed terminal back for a while.
    func close(_ splits: [Split], titled title: String, _ close: @escaping () -> Void) {
        guard let window, let message = Self.message(closing: splits) else { return close() }
        // A sheet that's up already answers for the window.
        if window.attachedSheet == nil, model.closing == nil {
            model.closing = Closing(title: title, message: message, close: close)
        }
    }

    /// Closes a split of the selected tab as ⌘W does, with its tab when it's the tab's last split and the window with the
    /// window's last tab, or the window's float.
    func close(_ split: Split) {
        if let float = model.float, float.split === split {
            return close([split], titled: Self.closing(split.title)) { [weak self] in
                // The float may have closed on its own while the sheet asked, or gone back to its tab.
                guard let self, self.model.float?.split === split else { return }
                self.closeFloat()
            }
        }
        guard model.selectedTab.splits[split.id] != nil else { return }
        model.selectedTab.focus = split.id
        close([split], titled: Self.closing(split.title)) { [model] in
            // The split may have closed on its own while the sheet asked, and focus moved on.
            if model.selectedTab.focused === split { Workspace.shared.close(in: model) }
        }
    }

    /// Asks before the window's close button or ⇧⌘W closes a window that's running a program.
    package func windowShouldClose(_ sender: NSWindow) -> Bool {
        guard sender.attachedSheet == nil, model.closing == nil else { return false }
        let splits = model.tabs.flatMap(\.orderedSplits) + (model.float.map { [$0.split] } ?? [])
        guard let message = Self.message(closing: splits) else { return true }
        model.closing = Closing(title: "Close this window?", message: message) { sender.close() }
        return false
    }

    /// Asks before Quit and Close All Terminals ends every program that's running, with Close All drawn as
    /// destructive and Cancel as the default, because nothing brings those back. It's AppKit's alert rather than
    /// SwiftUI's, because it asks with no window open too, when only the quick terminal runs a program, where SwiftUI's
    /// alert needs a view in a window to hang from.
    static func closeAll(in window: NSWindow?, _ close: @escaping () -> Void) {
        let workspace = Workspace.shared
        // The quick terminal's program ends with the rest.
        var splits = workspace.windows.flatMap { $0.tabs.flatMap(\.orderedSplits) + ($0.float.map { [$0.split] } ?? []) }
        if let quick = workspace.quick { splits.append(quick) }
        let programs = splits.compactMap(\.program)
        guard !programs.isEmpty else { return close() }
        // A sheet that's up already answers for the window, this one included when ⌥⌘Q is pressed again.
        guard window?.attachedSheet == nil else { return }
        let alert = NSAlert()
        alert.messageText = "Quit and close every terminal?"
        alert.informativeText = running(programs) + " Closing ends them, and nothing brings them back."
        alert.ask("Close All", on: window) { $0.hasDestructiveAction = true } answer: { if $0 { close() } }
    }

    /// What the sheet says before closing splits whose terminals run a program, or nil when none does or the person
    /// said not to ask.
    private static func message(closing splits: [Split]) -> String? {
        let programs = splits.compactMap(\.program)
        guard !programs.isEmpty, TerminalSettings().asksBeforeClosing else { return nil }
        let seconds = Workspace.closedTerminalLifetime.components.seconds
        return running(programs) + (programs.count == 1
            ? " It keeps running for \(seconds) seconds, and ⇧⌘T brings it back until then."
            : " They keep running for \(seconds) seconds, and ⇧⌘T brings them back until then.")
    }

    /// What's still running, by name up to three, such as "vim is still running." or "vim, npm and 2 other programs
    /// are still running."
    static func running(_ programs: [String]) -> String {
        switch programs.count {
        case 1: "\(programs[0]) is still running."
        case 2: "\(programs[0]) and \(programs[1]) are still running."
        case 3: "\(programs[0]), \(programs[1]) and \(programs[2]) are still running."
        default: "\(programs[0]), \(programs[1]) and \(programs.count - 2) other programs are still running."
        }
    }

    /// The title that asks before closing a tab or split, by the title it shows.
    static func closing(_ title: String) -> String { "Close “\(title)”?" }
}

extension NSAlert {
    /// Asks on a window, or on its own without one, with Cancel as the default, and answers whether the person chose
    /// `title` instead. An alert gives Return to its first button unless it's Cancel, which takes Esc instead. Here
    /// Cancel takes Return, and Esc presses it too while the alert is up.
    func ask(_ title: String, on window: NSWindow?, dressing: (NSButton) -> Void, answer: @escaping (Bool) -> Void) {
        let cancel = addButton(withTitle: "Cancel")
        cancel.keyEquivalent = "\r"
        dressing(addButton(withTitle: title))
        let escape = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
            guard event.keyCode == 53, event.window === self.window else { return event }
            cancel.performClick(nil)
            return nil
        }
        let end = { (response: NSApplication.ModalResponse) in
            escape.map(NSEvent.removeMonitor)
            answer(response == .alertSecondButtonReturn)
        }
        if let window { beginSheetModal(for: window, completionHandler: end) } else { end(runModal()) }
    }
}

extension View {
    /// Asks before the window closes what it's asked to, with Close as the default. Don’t ask again turns off the
    /// setting that asks, as SwiftUI's suppression toggle does, whichever button closes the sheet.
    func asksBeforeClosing(in window: Window) -> some View {
        modifier(AsksBeforeClosing(window: window))
    }
}

/// The alert that asks before closing. It's a modifier of its own, so its bindings are made only when the window's
/// closing changes. Made in the body of the view it wraps, they'd be new each time that body runs, as it does for every
/// new tab, and the suppression toggle's would change the environment of every view in every tab.
private struct AsksBeforeClosing: ViewModifier {
    let window: Window

    func body(content: Content) -> some View {
        let window = window
        let isPresented = Binding { window.closing != nil } set: { if !$0 { window.closing = nil } }
        let stopsAsking = Binding { !TerminalSettings().asksBeforeClosing } set: {
            TerminalSettings().asksBeforeClosing = !$0
        }
        content.alert(window.closing?.title ?? "", isPresented: isPresented, presenting: window.closing) { closing in
            Button("Close", action: closing.close)
            Button("Cancel", role: .cancel) {}
        } message: { Text($0.message) }
        .dialogSuppressionToggle("Don’t ask again", isSuppressed: stopsAsking)
    }
}
