import AppKit
import SwiftUI
import Testing
import Thrush
@testable import Mutation

/// PALETTE scratch: the window's dividers and fills, drawn offscreen in each appearance, to compare two builds.
@MainActor struct ZZDividerPixels {
    @Test func capture() async throws {
        let out = ProcessInfo.processInfo.environment["PIX_OUT"] ?? "/tmp/palette-exp/pix/out"
        try FileManager.default.createDirectory(atPath: out, withIntermediateDirectories: true)
        func terminal() -> Split {
            let id = UUID()
            return Split(id: id, content: .terminal(TerminalClient(url: URL(string: "ws://127.0.0.1:1")!, id: id.uuidString)))
        }
        let (a, b, c) = (terminal(), terminal(), terminal())
        let column = SplitTree.Node.stack(.vertical, [a, b].map { .init(node: .split($0.id), share: 0.5) })
        let tree = SplitTree(root: .stack(.horizontal, [.init(node: column, share: 0.5), .init(node: .split(c.id), share: 0.5)]))
        let tab = Tab(tree: tree, splits: [a, b, c], focus: a.id)
        let window = Window(tabs: [tab], selection: tab.id)
        let controller = WindowController(window: window)
        let nsWindow = try #require(controller.window)
        nsWindow.setFrame(CGRect(x: -6000, y: -6000, width: 900, height: 600), display: false)
        nsWindow.ignoresMouseEvents = true
        nsWindow.orderFrontRegardless()
        try await Task.sleep(for: .seconds(2))
        let content = try #require(nsWindow.contentView)
        let motion = controller.motion(of: tab)
        func shot(_ name: String) async throws {
            try await Task.sleep(for: .seconds(1))
            content.layoutSubtreeIfNeeded()
            nsWindow.displayIfNeeded()
            let rep = try #require(content.bitmapImageRepForCachingDisplay(in: content.bounds))
            content.cacheDisplay(in: content.bounds, to: rep)
            try #require(rep.representation(using: .png, properties: [:])).write(to: URL(fileURLWithPath: "\(out)/\(name).png"))
        }
        let looks: [(String, NSAppearance.Name)] = [("light", .aqua), ("dark", .darkAqua),
                                                    ("ic-light", .accessibilityHighContrastAqua),
                                                    ("ic-dark", .accessibilityHighContrastDarkAqua)]
        for (look, name) in looks {
            nsWindow.appearance = NSAppearance(named: name)
            motion.lit = []
            try await shot("\(look)-rest")
            motion.lit = Set(motion.dividers.keys)
            try await shot("\(look)-lit")
            motion.lit = []
            tab.focus = c.id
            try await shot("\(look)-focus-c")
            tab.focus = a.id
        }
        nsWindow.orderOut(nil)
    }
}
