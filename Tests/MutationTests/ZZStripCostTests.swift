import AppKit
import Darwin
import ObjectiveC
import Testing
import Thrush
@testable import Mutation

/// QUICK scratch: the main thread's processor time for a tab switch at 20 tabs, in a window off every screen.
@MainActor struct ZZStripCostTests {
    @Test(.serialized, arguments: [5, 20]) func cost(count: Int) async throws {
        QuickAB.old = nil
        let built = ProcessInfo.processInfo.environment["QUICK_BUILT"] != nil
        let tabs = (0..<(built ? 1 : count)).map { _ in
            let id = UUID()
            return Tab(Split(id: id, content: .terminal(TerminalClient(url: URL(string: "ws://127.0.0.1:1")!, id: id.uuidString))))
        }
        let window = Window(tabs: tabs)
        let controller = WindowController(window: window)
        let nsWindow = try #require(controller.window)
        nsWindow.setFrame(CGRect(x: -6000, y: -6000, width: 900, height: 600), display: false)
        nsWindow.alphaValue = 0.01
        nsWindow.ignoresMouseEvents = true
        nsWindow.orderFrontRegardless()
        try await Task.sleep(for: .seconds(2))
        if built {
            while window.tabs.count < count {
                let id = UUID()
                window.insert(Tab(Split(id: id, content: .terminal(TerminalClient(url: URL(string: "ws://127.0.0.1:1")!, id: id.uuidString)))), at: window.tabs.count)
                quickFirstPass(nsWindow.contentView!, nsWindow)
                try await Task.sleep(for: .seconds(0.25))
            }
        }
        let content = try #require(nsWindow.contentView)
        func cpu() -> Double { Double(clock_gettime_nsec_np(CLOCK_THREAD_CPUTIME_ID)) / 1e6 }
        func run(_ name: String, _ indices: [Int]) async throws {
            var first: [Double] = [], total: [Double] = [], layout: [Double] = [], display: [Double] = []
            for index in indices {
                let start = cpu()
                window.selection = tabs[index].id
                content.layoutSubtreeIfNeeded()
                let laid = cpu()
                nsWindow.displayIfNeeded()
                let shown = cpu()
                CATransaction.flush()
                layout.append(laid - start)
                display.append(shown - laid)
                first.append(cpu() - start)
                try await Task.sleep(for: .seconds(0.5))
                total.append(cpu() - start)
            }
            func median(_ v: [Double]) -> Double { let s = v.dropFirst(2).sorted(); return s[s.count / 2] }
            QuickCount.on = true
            QuickCount.counts = [:]
            window.selection = tabs[indices[0]].id
            content.layoutSubtreeIfNeeded()
            nsWindow.displayIfNeeded()
            CATransaction.flush()
            QuickCount.on = false
            print("BODIES \(count) \(name): " + QuickCount.counts.sorted { $0.value > $1.value }.map { "\($0.key)=\($0.value)" }.joined(separator: " "))
            QuickCount.counts = [:]
            QuickCount.on = true
            let after = cpu()
            try await Task.sleep(for: .seconds(0.5))
            QuickCount.on = false
            print("AFTER \(count) \(name): \(String(format: "%.1f", cpu() - after)) ms " + QuickCount.counts.sorted { $0.value > $1.value }.map { "\($0.key)=\($0.value)" }.joined(separator: " "))
            try await Task.sleep(for: .seconds(0.3))
            print("STRIP \(count) tabs \(name): first pass \(String(format: "%.2f", median(first))) ms (layout \(String(format: "%.2f", median(layout))), display \(String(format: "%.2f", median(display)))), whole switch \(String(format: "%.2f", median(total))) ms")
        }
        let shown = count > 5 ? (3...5) : (1...3)
        if ProcessInfo.processInfo.environment["QUICK_HELD"] != nil {
            let hidden = tabs.filter { $0.id != window.selection }
            let before = hidden.map { controller.motion(of: $0).size }
            let shownBefore = controller.motion(of: window.selectedTab).size
            nsWindow.setFrame(CGRect(x: -6000, y: -6000, width: 1200, height: 800), display: false)
            content.layoutSubtreeIfNeeded()
            try await Task.sleep(for: .seconds(0.5))
            content.layoutSubtreeIfNeeded()
            let after = hidden.map { controller.motion(of: $0).size }
            print("HELD \(count): shown \(String(describing: shownBefore)) -> \(String(describing: controller.motion(of: window.selectedTab).size)); hidden same \(zip(before, after).filter { $0 == $1 }.count)/\(hidden.count), first \(String(describing: before.first ?? nil)) -> \(String(describing: after.first ?? nil))")
            nsWindow.orderOut(nil)
            return
        }
        if let passes = ProcessInfo.processInfo.environment["QUICK_FOCUS"].flatMap(Int.init) {
            guard count == 20 else { nsWindow.orderOut(nil); return }
            func describe(_ responder: NSResponder?) -> String {
                guard let view = responder as? NSView else { return String(describing: responder.map { type(of: $0) }) }
                let frame = view.convert(view.bounds, to: nil)
                return "\(type(of: view)) frame \(frame) hidden \(view.isHiddenOrHasHiddenAncestor) inWindow \(view.window != nil)"
            }
            var misses = 0, waits: [Double] = []
            for pass in 0..<passes {
                for (index, tab) in tabs.enumerated() {
                    let previous = nsWindow.firstResponder
                    window.selection = tab.id
                    let start = CACurrentMediaTime()
                    var took = false
                    while CACurrentMediaTime() - start < 3 {
                        if let input = nsWindow.firstResponder as? NSResponder & NSTextInputClient, input !== previous {
                            took = true
                            break
                        }
                        try await Task.sleep(for: .milliseconds(10))
                    }
                    waits.append(CACurrentMediaTime() - start)
                    if !took {
                        misses += 1
                        print("MISS pass \(pass) tab \(index): selected \(window.selection == tab.id) isSelected \(tab.isSelected) focus \(tab.focus) splits \(tab.splits.count)")
                        print("MISS   first responder now: \(describe(nsWindow.firstResponder)), same as before \(nsWindow.firstResponder === previous)")
                        print("MISS   motion size \(String(describing: controller.motion(of: tab).size)) content \(content.frame.size)")
                        try await Task.sleep(for: .seconds(2))
                        print("MISS   2 s later: \(describe(nsWindow.firstResponder)), took \((nsWindow.firstResponder as? NSResponder & NSTextInputClient) != nil && nsWindow.firstResponder !== previous)")
                    }
                }
            }
            let sorted = waits.sorted()
            print("FOCUS \(passes * tabs.count) switches: misses \(misses), median \(String(format: "%.0f", sorted[sorted.count / 2] * 1000)) ms, max \(String(format: "%.0f", (sorted.last ?? 0) * 1000)) ms")
            nsWindow.orderOut(nil)
            return
        }
        if let rounds = ProcessInfo.processInfo.environment["QUICK_BUILDFOCUS"].flatMap(Int.init) {
            guard count == 5 else { nsWindow.orderOut(nil); return }
            var misses = 0, waits: [Double] = []
            for round in 0..<rounds {
                var added: [Tab] = []
                while window.tabs.count < 20 {
                    let id = UUID()
                    let tab = Tab(Split(id: id, content: .terminal(TerminalClient(url: URL(string: "ws://127.0.0.1:1")!, id: id.uuidString))))
                    window.insert(tab)
                    added.append(tab)
                    try await Task.sleep(for: .seconds(0.2))
                }
                if ProcessInfo.processInfo.environment["QUICK_SHRINK"] != nil {
                    // As the build step's fit to 80 columns does, the window narrows while the new tabs are hidden.
                    let frame = nsWindow.frame
                    nsWindow.setFrame(CGRect(x: frame.minX, y: frame.minY, width: round % 2 == 0 ? 700 : 900,
                                             height: frame.height), display: true)
                    try await Task.sleep(for: .seconds(0.5))
                }
                for (index, tab) in window.tabs.enumerated() {
                    let previous = window.selection == tab.id ? nil : nsWindow.firstResponder
                    window.selection = tab.id
                    let start = CACurrentMediaTime()
                    var took = false
                    while CACurrentMediaTime() - start < 5 {
                        if let input = nsWindow.firstResponder as? NSResponder & NSTextInputClient, input !== previous {
                            took = true
                            break
                        }
                        try await Task.sleep(for: .milliseconds(10))
                    }
                    waits.append(CACurrentMediaTime() - start)
                    if !took {
                        misses += 1
                        let responder = nsWindow.firstResponder
                        print("BMISS round \(round) tab \(index): isSelected \(tab.isSelected) responder \(String(describing: responder.map { type(of: $0) })) same \(responder === previous) size \(String(describing: controller.motion(of: tab).size))")
                    }
                }
                for tab in added { _ = window.remove(tab) }
                try await Task.sleep(for: .seconds(0.5))
            }
            let sorted = waits.sorted()
            print("BUILDFOCUS \(waits.count) switches: misses \(misses), median \(String(format: "%.0f", sorted[sorted.count / 2] * 1000)) ms, max \(String(format: "%.0f", (sorted.last ?? 0) * 1000)) ms")
            nsWindow.orderOut(nil)
            return
        }
        if let cycles = ProcessInfo.processInfo.environment["QUICK_LEAK"].flatMap(Int.init) {
            guard count == 20 else { nsWindow.orderOut(nil); return }
            func footprint() -> Double {
                var info = task_vm_info_data_t()
                var size = mach_msg_type_number_t(MemoryLayout<task_vm_info_data_t>.size / MemoryLayout<natural_t>.size)
                _ = withUnsafeMutablePointer(to: &info) {
                    $0.withMemoryRebound(to: integer_t.self, capacity: Int(size)) { task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), $0, &size) }
                }
                return Double(info.phys_footprint) / 1_048_576
            }
            try await Task.sleep(for: .seconds(1))
            let before = footprint()
            weak var lastTab: Tab?
            for _ in 0..<cycles {
                let id = UUID()
                let tab = Tab(Split(id: id, content: .terminal(TerminalClient(url: URL(string: "ws://127.0.0.1:1")!, id: id.uuidString))))
                window.insert(tab)
                try await Task.sleep(for: .seconds(0.4))
                _ = window.remove(tab)
                lastTab = tab
                try await Task.sleep(for: .seconds(0.4))
            }
            try await Task.sleep(for: .seconds(2))
            let after = footprint()
            print("LEAK \(cycles) tabs added and closed: footprint \(String(format: "%.1f", before)) -> \(String(format: "%.1f", after)) MiB, last tab freed \(lastTab == nil)")
            nsWindow.orderOut(nil)
            return
        }
        if let rounds = ProcessInfo.processInfo.environment["QUICK_NEWPROF"].flatMap(Int.init) {
            try await Task.sleep(for: .seconds(1))
            QuickAB.old = Set(window.tabs.map(\.id))
            let sampler = ConnSampler()
            sampler.start(for: Double(rounds) * 0.9 + 1)
            for round in 0..<rounds {
                let id = UUID()
                let tab = Tab(Split(id: id, content: .terminal(TerminalClient(url: URL(string: "ws://127.0.0.1:1")!, id: id.uuidString))))
                ConnSampler.phase = round == 0 ? 9 : 1
                quickNewTabFrame(window, tab, content, nsWindow)
                ConnSampler.phase = round == 0 ? 9 : 2
                try await Task.sleep(for: .seconds(0.4))
                ConnSampler.phase = 3
                _ = window.remove(tab)
                quickFirstPass(content, nsWindow)
                ConnSampler.phase = 0
                try await Task.sleep(for: .seconds(0.4))
            }
            let samples = sampler.finish()
            var names: [UInt: String] = [:]
            var text = ""
            for sample in samples {
                let symbols = sample.pcs.map { pc in
                    if let name = names[pc] { return name }
                    let name = ConnSampler.name(pc)
                    names[pc] = name
                    return name
                }
                text += String(format: "%.5f\t%d\t", sample.time, sample.cpu) + symbols.joined(separator: ";") + "\n"
            }
            let tag = ProcessInfo.processInfo.environment["QUICK_TAG"] ?? "x"
            try? FileManager.default.createDirectory(atPath: "/tmp/quick-samples", withIntermediateDirectories: true)
            try? text.write(toFile: "/tmp/quick-samples/nb/new-\(tag)-\(count).txt", atomically: true, encoding: .utf8)
            print("NEWPROF \(rounds) rounds, \(samples.count) samples")
            nsWindow.orderOut(nil)
            return
        }
        if let rounds = ProcessInfo.processInfo.environment["QUICK_SELCOUNT"].flatMap(Int.init) {
            guard count == 20 else { nsWindow.orderOut(nil); return }
            try await Task.sleep(for: .seconds(1))
            var f0: [Double] = [], f0far: [Double] = []
            for round in 0..<rounds {
                for (index, far) in [(3, false), (5, false), (0, true), (count - 1, true)] {
                    let i0 = quickInstructions()
                    window.selection = window.tabs[index].id
                    quickFirstPass(content, nsWindow)
                    let i1 = quickInstructions()
                    if round > 0 { (far ? { f0far.append((i1.p + i1.e - i0.p - i0.e) / 1e6) } : { f0.append((i1.p + i1.e - i0.p - i0.e) / 1e6) })() }
                    try await Task.sleep(for: .seconds(0.45))
                }
            }
            func med(_ v: [Double]) -> String { let s = v.sorted(); return String(format: "%.2f", s[s.count / 2]) }
            print("SELCOUNT \(count): near frame 0 \(med(f0)) M, far \(med(f0far)) M")
            nsWindow.orderOut(nil)
            return
        }
        if ProcessInfo.processInfo.environment["QUICK_REOPENSHOT"] != nil {
            guard count == 5 else { nsWindow.orderOut(nil); return }
            nsWindow.alphaValue = 1
            let tag = ProcessInfo.processInfo.environment["QUICK_TAG"] ?? "x"
            try? FileManager.default.createDirectory(atPath: "/tmp/quick-shots", withIntermediateDirectories: true)
            func shot(_ name: String) {
                guard let layer = nsWindow.contentView?.superview?.layer ?? content.layer else { return }
                let scale = 1, width = Int(layer.bounds.width), height = Int(layer.bounds.height)
                guard let context = CGContext(data: nil, width: width * scale, height: height * scale, bitsPerComponent: 8, bytesPerRow: 0,
                                              space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return }
                context.setFillColor(CGColor(red: 1, green: 0, blue: 1, alpha: 1))
                context.fill(CGRect(x: 0, y: 0, width: width, height: height))
                layer.render(in: context)
                guard let image = context.makeImage() else { return }
                try? NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:])?
                    .write(to: URL(fileURLWithPath: "/tmp/quick-shots/\(tag)-\(name).png"))
            }
            // The shown tab has two splits, so its divider tells it from the reopened tab, which has one.
            let shownTab = window.selectedTab
            let second = UUID()
            shownTab.insert(Split(id: second, content: .terminal(TerminalClient(url: URL(string: "ws://127.0.0.1:1")!, id: second.uuidString))),
                            beside: shownTab.focus, on: .horizontal)
            let id = UUID()
            let reopened = Tab(Split(id: id, content: .terminal(TerminalClient(url: URL(string: "ws://127.0.0.1:1")!, id: id.uuidString))))
            window.insert(reopened, at: window.tabs.count)
            try await Task.sleep(for: .seconds(1))
            _ = window.remove(reopened)
            window.selection = shownTab.id
            try await Task.sleep(for: .seconds(1.5))
            final class Ticks: NSObject {
                var count = 0
                var onTick: (Int) -> Void = { _ in }
                @objc func tick(_ link: CADisplayLink) { count += 1; onTick(count) }
            }
            let ticks = Ticks()
            var shots = 0
            ticks.onTick = { n in MainActor.assumeIsolated { if shots < 5 { shot("frame\(n)"); shots += 1 } } }
            shot("before")
            window.insert(reopened, at: window.tabs.count)
            let link = content.displayLink(target: ticks, selector: #selector(Ticks.tick))
            link.add(to: .main, forMode: .common)
            quickFirstPass(content, nsWindow)
            shot("frame0")
            try await Task.sleep(for: .seconds(0.5))
            link.invalidate()
            print("REOPENSHOT \(tag) took \(shots) frame shots")
            nsWindow.orderOut(nil)
            return
        }
        if ProcessInfo.processInfo.environment["QUICK_SHOT"] != nil {
            guard count == 20 else { nsWindow.orderOut(nil); return }
            nsWindow.alphaValue = 1
            try await Task.sleep(for: .seconds(1))
            let tag = ProcessInfo.processInfo.environment["QUICK_TAG"] ?? "x"
            func shot(_ name: String) {
                guard let layer = nsWindow.contentView?.superview?.layer ?? content.layer else { print("SHOT no layer"); return }
                let scale = 2, width = Int(layer.bounds.width), height = 60
                guard let context = CGContext(data: nil, width: width * scale, height: height * scale, bitsPerComponent: 8, bytesPerRow: 0,
                                              space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return }
                context.scaleBy(x: CGFloat(scale), y: CGFloat(scale))
                // The strip runs along the top, which is the layer's top in a flipped or unflipped root alike once translated.
                if !layer.isGeometryFlipped { context.translateBy(x: 0, y: -(layer.bounds.height - CGFloat(height))) }
                CATransaction.flush()
                layer.presentation()?.render(in: context) ?? layer.render(in: context)
                guard let image = context.makeImage() else { return }
                let rep = NSBitmapImageRep(cgImage: image)
                try? rep.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: "/tmp/quick-shots/\(tag)-\(name).png"))
            }
            try? FileManager.default.createDirectory(atPath: "/tmp/quick-shots", withIntermediateDirectories: true)
            shot("rest0")
            let id = UUID()
            window.insert(Tab(Split(id: id, content: .terminal(TerminalClient(url: URL(string: "ws://127.0.0.1:1")!, id: id.uuidString)))), at: window.tabs.count)
            for step in 1...6 {
                try await Task.sleep(for: .seconds(0.05))
                shot("slide\(step)")
            }
            try await Task.sleep(for: .seconds(1))
            shot("rest1")
            window.selection = window.tabs[2].id
            try await Task.sleep(for: .seconds(1))
            shot("rest2")
            print("SHOT done \(tag)")
            nsWindow.orderOut(nil)
            return
        }
        if ProcessInfo.processInfo.environment["QUICK_NEWCOUNT"] != nil {
            try await Task.sleep(for: .seconds(1))
            var first: [String: Int] = [:], later: [String: Int] = [:]
            let rounds = Int(ProcessInfo.processInfo.environment["QUICK_NEWCOUNT"] ?? "") ?? 4
            QuickAB.old = Set(window.tabs.map(\.id))
            print("SIZED \(count) before: nil at \(window.tabs.enumerated().filter { controller.motion(of: $0.element).size == nil }.map(\.offset)), selected \(window.tabs.firstIndex { $0.id == window.selection } ?? -1)")
            var f0: [Double] = [], f0i: [Double] = [], restI: [Double] = [], restPasses: [Double] = []
            var frames: [[Double]] = [[], [], [], []]
            let reopens = ProcessInfo.processInfo.environment["QUICK_REOPEN"] != nil
            let reopened: Tab = {
                let id = UUID()
                return Tab(Split(id: id, content: .terminal(TerminalClient(url: URL(string: "ws://127.0.0.1:1")!, id: id.uuidString))))
            }()
            if reopens {
                window.insert(reopened, at: window.tabs.count)
                try await Task.sleep(for: .seconds(0.6))
                _ = window.remove(reopened)
                try await Task.sleep(for: .seconds(0.6))
            }
            for _ in 0..<rounds {
                let id = UUID()
                let tab = reopens ? reopened : Tab(Split(id: id, content: .terminal(TerminalClient(url: URL(string: "ws://127.0.0.1:1")!, id: id.uuidString))))
                QuickCount.counts = [:]
                QuickCount.on = true
                QuickAppearance.install()
                QuickAppearance.on = true
                let c0 = cpu(), i0 = quickInstructions()
                window.insert(tab, at: window.tabs.count)
                quickFirstPass(content, nsWindow)
                f0.append(cpu() - c0)
                let i1 = quickInstructions()
                f0i.append((i1.p + i1.e - i0.p - i0.e) / 1e6)
                QuickCount.on = false
                QuickAppearance.on = false
                first.merge(QuickCount.counts, uniquingKeysWith: +)
                QuickCount.counts = [:]
                QuickCount.on = true
                let passes = QuickCount.passes
                let deltas = await quickTicks(on: content, for: 0.4, from: (i1.p + i1.e) / 1e6)
                // The first delta runs from frame 0's end to the next tick, and each after it is a frame's.
                for k in 0..<min(4, deltas.count) { frames[k].append(deltas[k]) }
                let i2 = quickInstructions()
                restI.append((i2.p + i2.e - i1.p - i1.e) / 1e6 / Double(max(1, QuickCount.passes - passes)))
                restPasses.append(Double(QuickCount.passes - passes))
                QuickCount.on = false
                later.merge(QuickCount.counts, uniquingKeysWith: +)
                _ = window.remove(tab)
                quickFirstPass(content, nsWindow)
                try await Task.sleep(for: .seconds(0.4))
            }
            func line(_ counts: [String: Int]) -> String {
                counts.sorted { $0.value > $1.value }.map { "\($0.key)=\(Double($0.value) / Double(rounds))" }.joined(separator: " ")
            }
            func med(_ v: [Double]) -> String { let s = v.sorted(); return String(format: "%.2f", s[s.count / 2]) }
            print("NEWCOUNT \(count) frame 0 median: \(med(f0)) ms cpu, \(med(f0i)) M instructions; next 0.4 s \(med(restI)) M instructions a pass over \(med(restPasses)) passes; f0 all \(f0i.map { String(format: "%.1f", $0) }.joined(separator: " "))")
            print("FRAMES \(count): f0 \(med(f0i)) then " + frames.map { $0.isEmpty ? "-" : med($0) }.joined(separator: " ") + " (first is frame 0's end to the next tick)")
            print("APPEARANCE \(count): " + QuickAppearance.counts.sorted { $0.value > $1.value }.map { "\($0.key)=\(Double($0.value) / Double(rounds))" }.joined(separator: ", "))
            print("NEWCOUNT first pass: \(first.values.reduce(0, +) / rounds) bodies: \(line(first))")
            print("NEWCOUNT next 0.4 s: \(later.values.reduce(0, +) / rounds) bodies: \(line(later))")
            nsWindow.orderOut(nil)
            return
        }
        if let loop = ProcessInfo.processInfo.environment["QUICK_NEW"] {
            guard Int(loop) == count else { nsWindow.orderOut(nil); return }
            print("NEW start \(count)")
            let sampler = ConnSampler()
            sampler.start(for: 15)
            var after: [Double] = []
            for _ in 0..<20 {
                let id = UUID()
                let tab = Tab(Split(id: id, content: .terminal(TerminalClient(url: URL(string: "ws://127.0.0.1:1")!, id: id.uuidString))))
                window.insert(tab)
                quickFirstPass(content, nsWindow)
                let start = cpu()
                try await Task.sleep(for: .seconds(0.35))
                after.append(cpu() - start)
                _ = window.remove(tab)
                quickFirstPass(content, nsWindow)
                try await Task.sleep(for: .seconds(0.35))
            }
            let samples = sampler.finish()
            var names: [UInt: String] = [:]
            var text = ""
            for sample in samples {
                let symbols = sample.pcs.map { pc in
                    if let name = names[pc] { return name }
                    let name = ConnSampler.name(pc)
                    names[pc] = name
                    return name
                }
                text += String(format: "%.5f\t%d\t", sample.time, sample.cpu) + symbols.joined(separator: ";") + "\n"
            }
            let tag = ProcessInfo.processInfo.environment["QUICK_TAG"] ?? "x"
            try? FileManager.default.createDirectory(atPath: "/tmp/quick-samples", withIntermediateDirectories: true)
            try? text.write(toFile: "/tmp/quick-samples/\(tag)-\(count).txt", atomically: true, encoding: .utf8)
            let sorted = after.sorted()
            print("NEW end \(count) after-median \(String(format: "%.1f", sorted[sorted.count / 2])) ms")
            nsWindow.orderOut(nil)
            return
        }
        if let loop = ProcessInfo.processInfo.environment["QUICK_LOOP"] {
            guard Int(loop) == count else { nsWindow.orderOut(nil); return }
            print("LOOP start \(count)")
            let sampler = ConnSampler()
            sampler.start(for: 13)
            for index in Array(repeating: [shown.lowerBound, shown.upperBound], count: 20).joined() {
                window.selection = tabs[index].id
                quickFirstPass(content, nsWindow)
                try await Task.sleep(for: .seconds(0.3))
            }
            let samples = sampler.finish()
            var names: [UInt: String] = [:]
            var text = ""
            for sample in samples {
                let symbols = sample.pcs.map { pc in
                    if let name = names[pc] { return name }
                    let name = ConnSampler.name(pc)
                    names[pc] = name
                    return name
                }
                text += String(format: "%.5f\t%d\t", sample.time, sample.cpu) + symbols.joined(separator: ";") + "\n"
            }
            let tag = ProcessInfo.processInfo.environment["QUICK_TAG"] ?? "x"
            try? FileManager.default.createDirectory(atPath: "/tmp/quick-samples", withIntermediateDirectories: true)
            try? text.write(toFile: "/tmp/quick-samples/\(tag)-\(count).txt", atomically: true, encoding: .utf8)
            print("LOOP end \(count) samples \(samples.count)")
            nsWindow.orderOut(nil)
            return
        }
        for _ in 0..<2 {
            try await run("near", Array(repeating: [shown.lowerBound, shown.upperBound], count: 6).flatMap { $0 })
            try await run("far", Array(repeating: [0, count - 1], count: 6).flatMap { $0 })
        }
        nsWindow.orderOut(nil)
    }
}

@MainActor @inline(never) func quickNewTabFrame(_ window: Window, _ tab: Tab, _ content: NSView, _ nsWindow: NSWindow) {
    window.insert(tab, at: window.tabs.count)
    quickFirstPass(content, nsWindow)
}

@MainActor @inline(never) func quickFirstPass(_ content: NSView, _ window: NSWindow) {
    content.layoutSubtreeIfNeeded()
    window.displayIfNeeded()
    CATransaction.flush()
}


/// QUICK scratch: the main thread's instructions on performance and efficiency cores, from proc_pidinfo's per-thread counts.
@MainActor func quickInstructions() -> (p: Double, e: Double) {
    var tid: UInt64 = 0
    pthread_threadid_np(nil, &tid)
    let size = 8 + 2 * 40
    var buffer = [UInt8](repeating: 0, count: size)
    let read = buffer.withUnsafeMutableBytes { proc_pidinfo(getpid(), 34, tid, $0.baseAddress, Int32(size)) }
    guard read == size else { return (0, 0) }
    func value(_ offset: Int) -> UInt64 { buffer.withUnsafeBytes { $0.loadUnaligned(fromByteOffset: offset, as: UInt64.self) } }
    return (Double(value(8)), Double(value(48)))
}


/// QUICK scratch: counts NSView.setAppearance: calls by the view's class while on.
@MainActor enum QuickAppearance {
    static var on = false
    static var counts: [String: Int] = [:]
    static var installed = false
    static func install() {
        guard !installed else { return }
        installed = true
        let selector = #selector(setter: NSView.appearance)
        guard let method = class_getInstanceMethod(NSView.self, selector) else { return }
        typealias Setter = @convention(c) (NSView, Selector, NSAppearance?) -> Void
        let original = unsafeBitCast(method_getImplementation(method), to: Setter.self)
        let block: @convention(block) (NSView, NSAppearance?) -> Void = { view, appearance in
            if QuickAppearance.on {
                let name = String(describing: type(of: view)).prefix(60) + (view.superview.map { " in " + String(describing: type(of: $0)).prefix(40) } ?? "")
                QuickAppearance.counts[String(name), default: 0] += 1
            }
            original(view, selector, appearance)
        }
        method_setImplementation(method, imp_implementationWithBlock(block))
    }
}


/// QUICK scratch: the main thread's instructions, in millions, at each display tick of a view's screen for a while.
@MainActor final class QuickTicks: NSObject {
    private(set) var marks: [Double] = []
    @objc func tick(_ link: CADisplayLink) { let i = quickInstructions(); marks.append((i.p + i.e) / 1e6) }
}

@MainActor func quickTicks(on view: NSView, for seconds: Double, from start: Double) async -> [Double] {
    let ticks = QuickTicks()
    let link = view.displayLink(target: ticks, selector: #selector(QuickTicks.tick))
    link.add(to: .main, forMode: .common)
    try? await Task.sleep(for: .seconds(seconds))
    link.invalidate()
    // Each frame's work runs between one tick and the next, the first from the end of frame 0.
    let marks = [start] + ticks.marks
    return zip(marks.dropFirst(), marks).map { $0 - $1 }
}
