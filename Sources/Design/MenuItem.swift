import AppKit

/// A menu item that runs a closure, with its action's symbol. A contextual menu shows no shortcuts.
final class MenuItem: NSMenuItem, NSMenuItemValidation {
    private let handler: () -> Void

    init(_ title: String, _ symbol: String? = nil, _ handler: @escaping () -> Void) {
        self.handler = handler
        super.init(title: title, action: #selector(run), keyEquivalent: "")
        image = symbol.flatMap(Symbol.image)
        target = self
    }

    required init(coder: NSCoder) { fatalError() }

    @objc private func run() { handler() }

    /// A menu enables its items itself, so each keeps the state it was given.
    func validateMenuItem(_ item: NSMenuItem) -> Bool { item.isEnabled }
}
