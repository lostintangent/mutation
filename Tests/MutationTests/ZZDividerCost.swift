import AppKit
import Darwin
import SwiftUI
import Testing
import Thrush
@testable import Mutation

/// PALETTE scratch, from Pipeline's drop harness: the main thread's processor time for a split's drop and the frame
/// after it, and for each step of a divider drag, in a window off every screen.
@MainActor struct ZZDividerCost {
    @Test func cost() async throws {
        func terminal() -> Split {
            let id = UUID()
            return Split(id: id, content: .terminal(TerminalClient(url: URL(string: "ws://127.0.0.1:1")!, id: id.uuidString)))
        }
        let (a, b, c) = (terminal(), terminal(), terminal())
        let column = SplitTree.Node.stack(.vertical, [a, b].map { .init(node: .split($0.id), share: 0.5) })
        let tree = SplitTree(root: .stack(.horizontal, [.init(node: column, share: 0.5), .init(node: .split(c.id), share: 0.5)]))
        let tab = Tab(tree: tree, splits: [a, b, c], focus: a.id)
        let window = Window(tabs: [tab] + (0..<4).map { _ in Tab(terminal()) }, selection: tab.id)
        let controller = WindowController(window: window)
        let nsWindow = try #require(controller.window)
        nsWindow.setFrame(CGRect(x: -6000, y: -6000, width: 1200, height: 800), display: false)
        nsWindow.alphaValue = 0.01
        nsWindow.ignoresMouseEvents = true
        nsWindow.orderFrontRegardless()
        try await Task.sleep(for: .seconds(3))
        let content = try #require(nsWindow.contentView)
        let motion = controller.motion(of: tab)
        func cpu() -> Double { Double(clock_gettime_nsec_np(CLOCK_THREAD_CPUTIME_ID)) / 1e6 }
        func frame() { content.layoutSubtreeIfNeeded(); nsWindow.displayIfNeeded(); CATransaction.flush() }
        func bounds() -> CGRect { CGRect(origin: .zero, size: content.bounds.size) }
        func stack() -> (splits: [UUID], beside: UUID) {
            let frames = tab.tree.frames(in: bounds(), spacing: SplitsView.spacing)
            let splits = frames.splits.sorted { $0.value.minY < $1.value.minY }
            let beside = splits.max { $0.value.height < $1.value.height }!.key
            return (splits.map(\.key).filter { $0 != beside }, beside)
        }
        var drops: [String: [Double]] = [:]
        var steps: [Double] = []
        for round in 0..<6 {
            for across in [false, true] {
                let current = stack()
                let id = current.splits[1], target = across ? current.beside : current.splits[0]
                let edge: SplitTree.Direction = across ? .down : .up
                let frames = tab.tree.frames(in: bounds(), spacing: SplitsView.spacing)
                withAnimation(Motion.animation(Motion.lift)) { motion.held = id }
                motion.showSlab(tab.splits[id]!, over: frames.splits[target]!)
                try await Task.sleep(for: .seconds(0.6))
                let start = cpu()
                motion.landSlab()
                motion.held = nil
                tab.move(id, beside: [target], at: edge)
                frame()
                if round >= 1 { drops[across ? "across" : "within", default: []].append(cpu() - start) }
                try await Task.sleep(for: .seconds(1))
            }
            // A drag of the column's divider, 30 steps of 4 pt, out and back, with the divider lit as a drag lights it.
            let divider = try #require(tab.tree.frames(in: bounds(), spacing: SplitsView.spacing).dividers.keys
                .first { $0.axis == .horizontal })
            let from = tab.tree
            tab.isResizing = true
            motion.lit = [divider]
            for step in 0..<60 {
                let offset = CGFloat(step < 30 ? step + 1 : 60 - step) * 4
                let start = cpu()
                tab.resize([divider], from: from, by: CGSize(width: offset, height: offset), in: bounds(),
                           spacing: SplitsView.spacing, minimum: SplitsView.minimum, covered: 0, snap: 0)
                frame()
                if round >= 1 { steps.append(cpu() - start) }
                try await Task.sleep(for: .milliseconds(8))
            }
            tab.isResizing = false
            motion.lit = []
            try await Task.sleep(for: .seconds(0.5))
        }
        func median(_ v: [Double]) -> Double { v.sorted()[v.count / 2] }
        func p90(_ v: [Double]) -> Double { v.sorted()[v.count * 9 / 10] }
        for (name, list) in drops.sorted(by: { $0.key > $1.key }) {
            print("PAL drop \(name): frame 0 median \(String(format: "%.2f", median(list))) ms over \(list.count)")
        }
        print("PAL drag step: median \(String(format: "%.2f", median(steps))) ms, p90 \(String(format: "%.2f", p90(steps))) over \(steps.count)")
        nsWindow.orderOut(nil)
    }
}
