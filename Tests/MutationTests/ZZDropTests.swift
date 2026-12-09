import AppKit
import Darwin
import SwiftUI
import Testing
import Thrush
@testable import Mutation

/// QUICK scratch, after Pipeline's drop harness: main-thread instructions for a split's drop at 20 tabs, frame 0 and the
/// frames after, in a window off every screen.
@MainActor struct ZZDropTests {
    @Test func drop() async throws {
        guard ProcessInfo.processInfo.environment["QUICK_DROP"] != nil else { return }
        func terminal() -> Split {
            let id = UUID()
            return Split(id: id, content: .terminal(TerminalClient(url: URL(string: "ws://127.0.0.1:1")!, id: id.uuidString)))
        }
        let (a, b, c) = (terminal(), terminal(), terminal())
        let column = SplitTree.Node.stack(.vertical, [a, b].map { .init(node: .split($0.id), share: 0.5) })
        let tree = SplitTree(root: .stack(.horizontal, [.init(node: column, share: 0.5), .init(node: .split(c.id), share: 0.5)]))
        let tab = Tab(tree: tree, splits: [a, b, c], focus: a.id)
        let window = Window(tabs: [tab] + (0..<19).map { _ in Tab(terminal()) }, selection: tab.id)
        let controller = WindowController(window: window)
        let nsWindow = try #require(controller.window)
        nsWindow.setFrame(CGRect(x: -6000, y: -6000, width: 900, height: 600), display: false)
        nsWindow.alphaValue = 0.01
        nsWindow.ignoresMouseEvents = true
        nsWindow.orderFrontRegardless()
        try await Task.sleep(for: .seconds(3))
        let content = try #require(nsWindow.contentView)
        let motion = controller.motion(of: tab)
        func stack() -> (splits: [UUID], beside: UUID) {
            let frames = tab.tree.frames(in: CGRect(origin: .zero, size: content.bounds.size), spacing: SplitsView.spacing)
            let splits = frames.splits.sorted { $0.value.minY < $1.value.minY }
            let beside = splits.max { $0.value.height < $1.value.height }!.key
            return (splits.map(\.key).filter { $0 != beside }, beside)
        }
        func total() -> Double { let i = quickInstructions(); return (i.p + i.e) / 1e6 }
        var f0: [String: [Double]] = [:], f1: [String: [Double]] = [:], f2: [String: [Double]] = [:]
        for round in 0..<18 {
            for across in [false, true] {
                let name = across ? "across" : "within"
                let current = stack()
                let id = current.splits[1], target = across ? current.beside : current.splits[0]
                let edge: SplitTree.Direction = across ? .down : .up
                let frames = tab.tree.frames(in: CGRect(origin: .zero, size: content.bounds.size), spacing: SplitsView.spacing)
                withAnimation(Motion.animation(Motion.lift)) { motion.held = id }
                motion.showSlab(tab.splits[id]!, over: frames.splits[target]!)
                try await Task.sleep(for: .seconds(0.6))
                let start = total()
                motion.landSlab()
                motion.held = nil
                tab.move(id, beside: [target], at: edge)
                content.layoutSubtreeIfNeeded()
                nsWindow.displayIfNeeded()
                CATransaction.flush()
                let frame = total()
                let deltas = await quickTicks(on: content, for: 0.3, from: frame)
                if round >= 2 {
                    f0[name, default: []].append(frame - start)
                    if deltas.count > 1 { f1[name, default: []].append(deltas[1]) }
                    if deltas.count > 2 { f2[name, default: []].append(deltas[2]) }
                }
                try await Task.sleep(for: .seconds(0.7))
            }
        }
        func median(_ v: [Double]) -> String { v.isEmpty ? "-" : String(format: "%.2f", v.sorted()[v.count / 2]) }
        for name in ["within", "across"] {
            print("DROP 20 \(name): frame 0 \(median(f0[name] ?? [])) M, frame 1 \(median(f1[name] ?? [])) M, frame 2 \(median(f2[name] ?? [])) M, frame 1 all \((f1[name] ?? []).map { String(format: "%.0f", $0) }.joined(separator: " "))")
        }
        nsWindow.orderOut(nil)
    }
}
