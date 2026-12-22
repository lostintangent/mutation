import AppKit
import SwiftUI

/// The panel's window: a child of the front window that covers it, so the panel sits where the palette's does and a
/// click anywhere else in the window closes it. With no window open it covers the screen, with the panel in the
/// middle. It takes the keyboard, so Esc, Return, ⌘W and the keys that scroll reach it.
///
/// It's an AppKit panel rather than a SwiftUI view in the front window, as the palette is, because the notes show with
/// no window open too, from What's New or an update's notification, and SwiftUI draws only inside a window.
final class ReleaseNotesPanel: NSPanel {
    private unowned let notes: ReleaseNotes
    private var observers: [NSObjectProtocol] = []

    init(notes: ReleaseNotes, over window: NSWindow?) {
        self.notes = notes
        let frame = window?.frame ?? NSScreen.main?.visibleFrame ?? .zero
        super.init(contentRect: frame, styleMask: [.borderless], backing: .buffered, defer: false)
        isOpaque = false
        backgroundColor = .clear
        hasShadow = false
        isReleasedWhenClosed = false
        animationBehavior = .none
        setAccessibilitySubrole(.dialog)
        let hosting = NSHostingView(rootView: ReleaseNotesView(notes: notes, centered: window == nil))
        hosting.sizingOptions = []
        contentView = hosting
        let center = NotificationCenter.default
        // An app made active, as a notification's click makes it, gives the keyboard back to the window it had last,
        // so the open panel takes it again.
        observers.append(center.addObserver(forName: NSApplication.didBecomeActiveNotification, object: nil,
                                            queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { if let self, self.notes.isOpen { self.makeKeyAndOrderFront(nil) } }
        })
        if let window {
            window.addChildWindow(self, ordered: .above)
            observers.append(center.addObserver(forName: NSWindow.didResizeNotification, object: window,
                                                queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.setFrame(window.frame, display: true) }
            })
        }
    }

    isolated deinit {
        observers.forEach(NotificationCenter.default.removeObserver)
    }

    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }

    func show() {
        title = notes.title
        makeKeyAndOrderFront(nil)
    }

    /// ⌘W closes the notes rather than the window under them.
    override func performClose(_ sender: Any?) {
        notes.close()
    }

    override func cancelOperation(_ sender: Any?) {
        notes.close()
    }

    /// A click in another of Mutation's windows is a click outside the panel. Another app coming in front leaves it,
    /// and so does the app coming in front, which gives the keyboard to the window it had last before the panel
    /// takes it back.
    override func resignKey() {
        super.resignKey()
        DispatchQueue.main.async { [weak self] in
            guard let self, NSApp.isActive, let key = NSApp.keyWindow, key !== self, !key.isSheet else { return }
            notes.close()
        }
    }
}
