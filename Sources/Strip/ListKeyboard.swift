import AppKit
import SwiftUI

/// Holds the keyboard while a list under the strip is open and hands the list its keys, and closes the list on a press
/// outside it or once something else takes the keyboard. A press on the button the list hangs from only closes it, so
/// the button opens and closes it.
///
/// It's an AppKit responder rather than SwiftUI focus state, though a focusable view gets every key a list takes on
/// macOS 27.2, ⌃P and ⌃N included. `FocusState` makes the window's whole hosting view the first responder, so the
/// palette, which gives the keyboard back to what had it, would give it to that view rather than the focused split.
/// It also hands over the keyboard a frame after the list appears, where `makeFirstResponder` does it in the same one.
struct ListKeyboard: NSViewRepresentable {
    let list: StripMotion.List
    let controller: WindowController
    /// Does what a key means, such as moving up, as the input method and the person's key bindings leave it.
    let command: (Selector) -> Void
    /// Takes text typed.
    var type: (String) -> Void = { _ in }

    func makeNSView(context: Context) -> Responder { Responder(self) }

    func updateNSView(_ view: Responder, context: Context) { view.keyboard = self }

    final class Responder: NSView {
        var keyboard: ListKeyboard
        private var monitor: Any?

        init(_ keyboard: ListKeyboard) {
            self.keyboard = keyboard
            super.init(frame: .zero)
        }

        @available(*, unavailable) required init?(coder: NSCoder) { fatalError() }

        override var isFlipped: Bool { true }
        override var acceptsFirstResponder: Bool { true }

        private var isOpen: Bool { keyboard.controller.strip.list == keyboard.list }

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            if let monitor { NSEvent.removeMonitor(monitor) }
            monitor = nil
            guard let window else { return }
            keyboard.controller.keyboard.cancel()
            window.makeFirstResponder(self)
            monitor = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown, .otherMouseDown]) {
                [weak self] event in
                let consumed = MainActor.assumeIsolated { self?.consumes(event) ?? false }
                return consumed ? nil : event
            }
        }

        /// Closes the list on a press outside it, and keeps the press when it's on the button the list hangs from.
        private func consumes(_ event: NSEvent) -> Bool {
            guard isOpen, event.window === window, let content = window?.contentView,
                  !bounds.contains(convert(event.locationInWindow, from: nil)) else { return false }
            let controller = keyboard.controller
            controller.closeList()
            let button = controller.strip.button(at: content.convert(event.locationInWindow, from: nil))
            return button?.list == keyboard.list
        }

        override func mouseDown(with event: NSEvent) {}

        override func keyDown(with event: NSEvent) { interpretKeyEvents([event]) }

        override func insertText(_ insertString: Any) {
            if let text = insertString as? String, !text.isEmpty { keyboard.type(text) }
        }

        override func doCommand(by selector: Selector) { keyboard.command(selector) }

        override func resignFirstResponder() -> Bool {
            if isOpen { keyboard.controller.closeList(refocus: false) }
            return super.resignFirstResponder()
        }
    }
}

extension Array where Element: Equatable {
    /// Where a step up or down moves a list's selection, which stops at the ends. With nothing selected, Down starts at
    /// the top and Up at the bottom.
    func step(from selection: Element?, by step: Int) -> Element? {
        guard let index = selection.flatMap(firstIndex) else { return step > 0 ? first : last }
        return self[Swift.min(Swift.max(index + step, 0), count - 1)]
    }
}
