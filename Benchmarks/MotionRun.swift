import AppKit
import Carbon.HIToolbox
import QuartzCore
import Thrush
import Mutation
import os

/// The app's benchmark. Launched with `--motion-run` and a file, the app plays every motion in the design at real speed,
/// with a half-second rest after each, times the main thread's work in every display frame, writes what it measured to
/// the file and quits. `--each` and a number of seconds repeats each round of motions for that long.
///
/// `--build` and a folder holding `build.log` and `stream.py` then fills the window with 20 tabs of that build's
/// output, and measures the memory they take, what the app spends while nothing changes, and a build streaming in a tab
/// shown and then hidden. Launched next with `--launch-run` and a file, the app times how long it takes to restore
/// those tabs.
///
/// The run plays in process. It presses, drags and clicks the strip with events sent to the window, types into the
/// terminal that has the keyboard, presses the quick terminal's hotkey with the event the system sends for it, and
/// calls the actions the menus and keys call for the rest, so it needs no permission and never moves the pointer.
/// `scripts/bench-app.sh` plays it on a copy of the app.
@MainActor enum MotionRun {
    /// Starts the run once the app has opened its windows, when the app was launched for one.
    static func installIfRequested() {
        let arguments = CommandLine.arguments
        func value(after name: String) -> String? {
            arguments.firstIndex(of: name).flatMap { arguments.indices.contains($0 + 1) ? arguments[$0 + 1] : nil }
        }
        if let output = value(after: "--launch-run") {
            return measure(writingTo: URL(filePath: output)) { await Launch.measure() }
        }
        guard let output = value(after: "--motion-run") else { return }
        // A hotkey for the quick terminal, for this launch alone, of a key few keyboards have.
        UserDefaults.standard.register(defaults: [QuickTerminal.hotkeyKey: Player.hotkey])
        let each = value(after: "--each").flatMap(Double.init) ?? 0
        let build = value(after: "--build").map { URL(filePath: $0, directoryHint: .isDirectory) }
        measure(writingTo: URL(filePath: output)) { await Player(each: each, build: build).play() }
    }

    /// Once the app has opened its windows, writes what `run` measures to `output` and quits.
    private static func measure(writingTo output: URL, _ run: @escaping @MainActor () async -> some Encodable) {
        NotificationCenter.default.addObserver(forName: NSApplication.didFinishLaunchingNotification, object: nil,
                                               queue: .main) { _ in
            Task { @MainActor in
                let report = await run()
                do {
                    let encoder = JSONEncoder()
                    encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
                    try encoder.encode(report).write(to: output, options: .atomic)
                } catch {
                    FileHandle.standardError.write(Data("The run couldn't write its report: \(error)\n".utf8))
                }
                // Off the main queue, since the app's quit finishes on it while terminate waits.
                RunLoop.main.perform { MainActor.assumeIsolated { NSApp.terminate(nil) } }
            }
        }
    }

    /// How long the app took to restore the last run's windows, from the moment its process started. Each step is the
    /// display frame that showed it.
    struct Launch: Encodable {
        var tabs: Int
        /// Until the display showed the window in front.
        var window: Step?
        /// Until its selected tab's terminal was attached, so it takes keys.
        var keys: Step?
        /// Until every tab's terminal was attached with its history replayed.
        var restored: Step?

        /// A wall time, which counts time other processes held the app's cores, and the processor time every thread
        /// of the app used by then, which doesn't. Both are in ms.
        struct Step: Encodable {
            var wall: Double
            var work: Double
        }

        @MainActor static func measure() async -> Launch {
            let workspace = Workspace.shared
            let tabs = workspace.windows.flatMap { $0.tabs }
            let clients = tabs.flatMap { $0.splits.values }.compactMap { split -> TerminalClient? in
                if case .terminal(let client) = split.content { client } else { nil }
            }
            var launch = Launch(tabs: tabs.count)
            guard let window = workspace.front ?? workspace.windows.first,
                  let nsWindow = workspace.controller(of: window)?.window,
                  case .terminal(let selected) = window.selectedTab.focused.content else { return launch }
            let started = processStart()
            let stopwatch = Stopwatch()
            Prof.install()
            stopwatch.start(on: nsWindow)
            while launch.restored == nil, Date.now.timeIntervalSince1970 - started < 10 {
                await stopwatch.nextFrame()
                let step = Step(wall: (Date.now.timeIntervalSince1970 - started) * 1e3,
                                work: Stopwatch.processUsed() * 1e3)
                if launch.window == nil { launch.window = step }
                if launch.keys == nil, selected.status == .connected { launch.keys = step }
                if clients.allSatisfy({ $0.status == .connected }) { launch.restored = step }
            }
            stopwatch.stop()
            return launch
        }

        /// When the app's process started, in seconds since 1970.
        private static func processStart() -> Double {
            var info = kinfo_proc()
            var size = MemoryLayout<kinfo_proc>.size
            var name = [CTL_KERN, KERN_PROC, KERN_PROC_PID, getpid()]
            sysctl(&name, 4, &info, &size, nil, 0)
            let start = info.kp_proc.p_starttime
            return Double(start.tv_sec) + Double(start.tv_usec) / 1e6
        }
    }

    struct Report: Encodable {
        /// The display's frame interval while the run played, in milliseconds.
        var frameInterval: Double
        var moments: [Moment]
        /// What 20 tabs of a build's output cost, when the run was given one.
        var build: Build?
        /// The moments that didn't do what they play, whose frames measured something else.
        var failures: [String]
    }

    /// What the app and its server spend on 20 tabs of a build's output, each holding its full history.
    struct Build: Encodable {
        var tabs: Int
        var columns: Int
        /// The memory the app and its server take, as Activity Monitor counts it, in MiB.
        var appMemory: Double
        var serverMemory: Double
        /// Over five seconds with nothing changing, the app's processor time each second in milliseconds, and the
        /// times its main thread woke. The app rests first as the last tab left it, which blinks its cursor while the
        /// app is active, then with nothing taking typing.
        var idleWork: Double
        var idleWakes: Int
        var idleBlinks: Bool
        var steadyWork: Double
        var steadyWakes: Int
        /// The app's processor time each second, in milliseconds, while a tab streams the build, then while another
        /// tab is shown over it.
        var shownStream: Double
        var hiddenStream: Double
    }

    /// Every time one of the design's moments played, measured together.
    struct Moment: Encodable {
        var name: String
        /// The wall-clock time each play started, to find its frames in a recording.
        var starts: [String]
        /// Display frames from each start until its rest.
        var frames: Int
        /// Frames the display showed without a new one from the app, because its main thread was still busy.
        var missedFrames: Int
        /// The main thread's work in each frame, as the processor time it used. Processor time leaves out the time
        /// other processes took the core, which wall time would count.
        var work: Spread
        /// The median over plays of the first frame's work, in milliseconds. The first frame carries the change, such
        /// as a new tab's views, so it judges a change to what a moment builds better than every frame together.
        var firstFrame: Double
        /// The time the main thread was awake in each frame, which counts the time other processes took its core.
        var awake: Spread
        /// The processor time the app's other threads used in each frame, such as its clients' readers.
        var otherThreads: Spread
    }

    /// The most and the 95th percentile of a time per frame, in milliseconds.
    struct Spread: Encodable {
        var p95: Double
        var maximum: Double

        init(_ seconds: [Double]) {
            let sorted = seconds.sorted()
            maximum = (sorted.last ?? 0) * 1e3
            p95 = sorted.isEmpty ? 0 : sorted[min(sorted.count - 1, Int(Double(sorted.count) * 0.95))] * 1e3
        }
    }

    /// Plays the design's moments in rounds that each end where they began, and times each frame.
    @MainActor private final class Player {
        private let each: Double
        private let build: URL?
        private let stopwatch = Stopwatch()
        private var moments: [(name: String, start: String, frames: [Stopwatch.Frame])] = []
        /// The moments that didn't do what they play, by start and name.
        private var failures: [String] = []
        private let workspace = Workspace.shared
        /// Marks each moment for a profiler, such as Instruments' Points of Interest.
        private let signposter = OSSignposter(subsystem: "dev.thrush.mutation", category: .pointsOfInterest)
        private var window: Window!
        private var nsWindow: NSWindow!
        private var strip: StripMotion!
        private let clockFormat = {
            let format = ISO8601DateFormatter()
            format.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
            format.timeZone = .current
            return format
        }()

        init(each: Double, build: URL?) {
            self.each = each
            self.build = build
        }

        func play() async -> Report {
            // The app settles first, and makes its palette ahead of time once it has been quiet for a second.
            await rest(2)
            guard let window = workspace.front ?? workspace.windows.first,
                  let controller = workspace.controller(of: window), let nsWindow = controller.window else {
                return Report(frameInterval: 0, moments: [], failures: ["The run found no window to play in"])
            }
            self.window = window
            self.nsWindow = nsWindow
            // The menus act on the window in front, which is this one even while the app isn't.
            workspace.front = window
            strip = controller.strip
            Prof.install()
            stopwatch.start(on: nsWindow)
            await rest(0.5)
            while window.tabs.count < 5 { await play("New Tab") { self.newTab() } }
            // PROF scratch: Resize alone, at 5 tabs and then 20.
            if true {
                _ = split(.horizontal); await rest(0.6); _ = split(.vertical); await rest(3)
                for _ in 0..<6 { await play("Resize window", for: 1.6) { await self.resize(by: -320, over: 1.6) } }
                while window.tabs.count < 20 { _ = newTab(); await rest(0.2) }
                window.selection = window.tabs[4].id
                await rest(2)
                for _ in 0..<6 { await play("Resize at 20", for: 1.6) { await self.resize(by: -320, over: 1.6) } }
                return finish()
            }

            await round {
                await self.play("New Tab") { self.newTab() }
                await self.play("Close") { await self.closeLast() }
                // A click's close keeps the tabs' width until the pointer leaves the row, so the next moment waits for
                // them to take the room back.
                self.strip.pointerMoved(to: nil)
                await self.rest(1)
            }
            await round {
                // The second ⌘T comes within the menu's flash of the first, as a person opening two tabs presses it.
                await self.play("New Tab twice", for: 0.8) {
                    let count = window.tabs.count
                    self.pressMenuKey(17, .maskCommand)
                    await self.rest(0.08)
                    self.pressMenuKey(17, .maskCommand)
                    for _ in 0..<50 where window.tabs.count < count + 2 { await self.rest(0.02) }
                    return window.tabs.count == count + 2
                }
                for _ in 0..<2 { await self.play("Close") { await self.closeLast() } }
                self.strip.pointerMoved(to: nil)
                await self.rest(1)
                // ⌘⇧] held steps through the tabs at the Mac's key repeat rate.
                await self.play("Next Tab held", for: 1.6) {
                    let start = window.tabs.firstIndex { $0.id == window.selection } ?? 0
                    self.pressMenuKey(30, [.maskCommand, .maskShift])
                    await self.rest(NSEvent.keyRepeatDelay)
                    for _ in 0..<12 {
                        self.pressMenuKey(30, [.maskCommand, .maskShift], repeating: true)
                        await self.rest(NSEvent.keyRepeatInterval)
                    }
                    return window.selection == window.tabs[(start + 13) % window.tabs.count].id
                }
            }
            await round {
                // Two tabs apart among those clear of the row's faded ends, since selecting a tab under a fade
                // scrolls the row to show it, which Select doesn't play.
                let clear = self.strip.capsuleFrame.insetBy(dx: StripMotion.fade, dy: 0)
                let shown = self.strip.slots.indices.filter {
                    clear.contains(self.strip.frame(of: self.strip.slots[$0]))
                }
                let first = shown.first ?? 0
                for index in [first, min(first + 3, shown.last ?? 0)] {
                    await self.play("Select") {
                        await self.click(self.strip.frame(of: self.strip.slots[index]))
                        return window.selection == window.tabs[index].id
                    }
                }
            }
            await round {
                // The pointer rests on a tab until its card shows, moves to the next, which the card glides to, then
                // leaves the strip, which the card waits out before it fades.
                let tabs = [1, 2].map { self.center(of: self.strip.frame(of: self.strip.slots[$0])) }
                // A loaded Mac fires the rest's timer late, so the run waits a little past it.
                await self.play("Title card", for: 1.1) {
                    self.strip.pointerMoved(to: tabs[0])
                    await self.rest(StripMotion.cardRest + 0.4)
                    return self.strip.card == window.tabs[1].id
                }
                await self.play("Title card glides") {
                    self.strip.pointerMoved(to: tabs[1])
                    return self.strip.card == window.tabs[2].id
                }
                await self.play("Title card goes", for: 1) {
                    self.strip.pointerMoved(to: nil)
                    await self.rest(StripMotion.cardGrace + 0.4)
                    return self.strip.card == nil
                }
            }
            await round {
                await self.play("Type", for: 5) { await self.typeLine() }
            }
            await round {
                await self.play("Palette") {
                    self.palette.toggle()
                    await self.rest(0.2)
                    return self.paletteField != nil
                }
                await self.play("Palette typing") {
                    guard let field = self.paletteField else { return false }
                    for (character, code) in [("s", UInt16(1)), ("p", 35)] {
                        self.press(field, character, code: code)
                        await self.rest(0.1)
                    }
                    return field.string == "sp"
                }
                await self.play("Palette closes") { await self.closePalette() }
                // Open again, warm, and time each letter on its own, since the first changes every row and the second
                // only narrows them.
                await self.play("Palette reopens") {
                    self.palette.toggle()
                    await self.rest(0.2)
                    return self.paletteField != nil
                }
                let letters = [("Palette first letter", "s", UInt16(1)), ("Palette second letter", "p", 35)]
                for (name, character, code) in letters {
                    await self.play(name) {
                        guard let field = self.paletteField else { return false }
                        let typed = field.string + character
                        self.press(field, character, code: code)
                        await self.rest(0.1)
                        return field.string == typed
                    }
                }
                await self.play("Palette closes") { await self.closePalette() }
            }
            await round {
                for (source, destination) in [(3, 0), (0, 3)] {
                    await self.play("Reorder", for: 1.2) {
                        let tab = window.tabs[source]
                        await self.drag(from: source, to: destination, over: 1)
                        return window.tabs[destination] === tab
                    }
                }
            }
            await round {
                await self.play("Close several", for: 1.2) {
                    let count = window.tabs.count
                    // The rest close up at once, so each click goes to the close button of the second tab wherever it
                    // is then.
                    for _ in 0..<3 {
                        guard let slot = self.strip.slots.first(where: { $0.id == window.tabs[1].id }) else { return false }
                        await self.click(self.strip.closeFrame(of: slot))
                        await self.rest(0.3)
                    }
                    return window.tabs.count == count - 3
                }
                self.strip.pointerMoved(to: nil)
                await self.rest(1)
                for _ in 0..<3 {
                    await self.play("Reopen") {
                        let count = window.tabs.count
                        self.workspace.reopen(in: window)
                        return window.tabs.count == count + 1
                    }
                }
            }
            await round {
                await self.play("Pin") {
                    self.workspace.pin(window.tabs[2], in: window)
                    return window.tabs[0].isPinned
                }
                await self.play("Unpin") {
                    self.workspace.pin(window.tabs[0], in: window)
                    return !window.tabs[0].isPinned
                }
            }
            await round {
                await self.play("Split") { self.split(.horizontal) }
                await self.play("Drag divider", for: 1.2) {
                    let tree = window.selectedTab.tree
                    await self.dragDivider(by: -240, over: 1.2)
                    return window.selectedTab.tree != tree
                }
                await self.play("Even") {
                    let tree = window.selectedTab.tree
                    if let divider = self.dividers.first { window.selectedTab.even(divider) }
                    return window.selectedTab.tree != tree
                }
                await self.play("Split") { self.split(.vertical) }
                await self.play("Drag corner", for: 1.2) {
                    let tree = window.selectedTab.tree
                    await self.dragCorner(by: CGSize(width: 160, height: -120), over: 1.2)
                    return window.selectedTab.tree != tree
                }
                // Each move twice, so the tab ends as it began: the bottom of the stack onto its top, then onto the
                // bottom of the split beside the stack.
                for _ in 0..<2 {
                    let stack = self.stack
                    await self.move(stack.splits[1], onto: stack.splits[0], at: .up, as: "Move within column")
                }
                for _ in 0..<2 {
                    let stack = self.stack
                    await self.move(stack.splits[1], onto: stack.beside, at: .down, as: "Move across columns")
                }
                for _ in 0..<2 {
                    await self.play("Maximize") {
                        let maximized = window.selectedTab.isMaximized
                        window.selectedTab.isMaximized.toggle()
                        return window.selectedTab.isMaximized != maximized
                    }
                }
                for _ in 0..<2 {
                    await self.play("Close split") {
                        let count = window.selectedTab.splits.count
                        self.workspace.close(in: window)
                        return window.selectedTab.splits.count == count - 1
                    }
                }
            }
            await round {
                await self.play("Resize window", for: 1.6) { await self.resize(by: -320, over: 1.6) }
            }
            await round { await self.tearOffAndDropBack() }
            // At 20 tabs, as many as the build opens, the row scrolls and every motion passes tabs that stay hidden.
            // The build goes on from these 20.
            while window.tabs.count < 20 {
                _ = newTab()
                await rest(0.2)
            }
            await rest(1.5)
            await round {
                // New Tab and Reopen go first, since each close keeps its terminal for ⇧⌘T for 30 s, and the build
                // reads the app's memory once those have gone.
                for _ in 0..<4 {
                    await self.play("New Tab at 20") { self.newTab() }
                    self.workspace.close(in: window)
                    await self.rest(0.5)
                    await self.play("Reopen at 20") {
                        let count = window.tabs.count
                        self.workspace.reopen(in: window)
                        return window.tabs.count == count + 1
                    }
                    self.workspace.close(in: window)
                    await self.rest(0.5)
                }
                // The first and last of the tabs clear of the row's faded ends, as Select picks.
                for _ in 0..<3 {
                    let clear = self.strip.capsuleFrame.insetBy(dx: StripMotion.fade, dy: 0)
                    let shown = self.strip.slots.indices.filter {
                        clear.contains(self.strip.frame(of: self.strip.slots[$0]))
                    }
                    guard let first = shown.first, let last = shown.last, first != last else { break }
                    for index in [first, last] {
                        await self.play("Select at 20") {
                            await self.click(self.strip.frame(of: self.strip.slots[index]))
                            return window.selection == window.tabs[index].id
                        }
                    }
                }
                // The first tab and the last, which the row scrolls to, selected as ⌘1 and ⌘9 select them.
                for _ in 0..<4 {
                    for index in [0, window.tabs.count - 1] {
                        await self.play("Select far") {
                            window.selection = window.tabs[index].id
                            return window.selection == window.tabs[index].id
                        }
                    }
                }
                for _ in 0..<2 {
                    await self.play("Resize at 20", for: 1.6) { await self.resize(by: -320, over: 1.6) }
                }
            }
            // The quick terminal comes last, since its sheet has the keyboard while it shows. The launch made the sheet
            // and started its terminal, so the first summon orders the sheet in for the first time.
            await play("First summon", for: 0.8) { await self.pressHotkey(summoning: true) }
            await play("Dismiss") { await self.pressHotkey(summoning: false) }
            await round {
                await self.play("Summon", for: 0.8) { await self.pressHotkey(summoning: true) }
                await self.play("Dismiss") { await self.pressHotkey(summoning: false) }
            }

            return finish()
        }

        private func finish() -> Report {
            stopwatch.stop()
            MotionCheck.finish()
            var names: [String] = []
            for moment in moments where !names.contains(moment.name) { names.append(moment.name) }
            // PROF scratch: each play's frames.
            var dump = ""
            for moment in moments {
                dump += moment.name + "\t" + moment.frames.map { String(format: "%.2f/%d/%.3f", $0.work * 1e3, $0.missed, $0.instr / 1e6) }.joined(separator: " ") + "\n"
            }
            try? dump.write(toFile: "/tmp/app-lres-frames.txt", atomically: true, encoding: .utf8)
            var partsDump = Prof.names.joined(separator: ",") + "\n"
            for moment in moments {
                var cells: [String] = []
                for frame in moment.frames {
                    var cell = String(format: "%.3f", frame.instr / 1e6)
                    for (index, value) in frame.parts.enumerated() {
                        cell += ":" + (index == 7 ? String(format: "%.0f", value) : String(format: "%.3f", value / 1e6))
                    }
                    cells.append(cell)
                }
                partsDump += moment.name + "\t" + cells.joined(separator: " ") + "\n"
            }
            try? partsDump.write(toFile: "/tmp/app-lres-parts.txt", atomically: true, encoding: .utf8)
            let merged = names.map { name in
                let plays = moments.filter { $0.name == name }
                let frames = plays.flatMap(\.frames)
                let firsts = plays.compactMap { $0.frames.first?.work }.sorted()
                return Moment(name: name, starts: plays.map(\.start), frames: frames.count + plays.count,
                              missedFrames: frames.map(\.missed).reduce(0, +), work: Spread(frames.map(\.work)),
                              firstFrame: firsts.isEmpty ? 0 : firsts[firsts.count / 2] * 1e3,
                              awake: Spread(frames.map(\.awake)), otherThreads: Spread(frames.map(\.otherThreads)))
            }
            return Report(frameInterval: stopwatch.interval * 1e3, moments: merged, build: nil, failures: failures)
        }

        /// Plays a round of moments that ends where it began, once or for as long as the run was asked to repeat it.
        private func round(_ moments: () async -> Void) async {
            let start = CACurrentMediaTime()
            repeat { await moments() } while CACurrentMediaTime() - start < each
        }

        /// Starts a moment, keeps timing frames until it has had `duration` to play, then rests. The action returns
        /// whether the moment did what it plays, so a run never measures a motion that didn't happen.
        private func play(_ name: String, for duration: Double = 0.6, _ action: () async -> Bool) async {
            let clockTime = clockFormat.string(from: .now)
            FileHandle.standardOutput.write(Data("\(clockTime) \(name)\n".utf8))
            let interval = signposter.beginInterval("Moment", id: signposter.makeSignpostID(), "\(name)")
            let start = CACurrentMediaTime()
            MotionCheck.begin(name, in: nsWindow, strip: strip) {
                self.workspace.controller(of: self.window)?.motion(of: self.window.selectedTab)
            }
            MotionCheck.input()
            if !(await action()) { failures.append("\(clockTime) \(name)") }
            let elapsed = CACurrentMediaTime() - start
            if elapsed < duration { await rest(duration - elapsed) }
            moments.append((name, clockTime, stopwatch.frames(from: start, to: CACurrentMediaTime())))
            signposter.endInterval("Moment", interval)
            await rest(0.5)
            MotionCheck.end()
        }

        private func rest(_ seconds: Double) async {
            try? await Task.sleep(for: .seconds(seconds))
        }

        private func play(_ name: String, for duration: Double = 0.6, _ action: () async -> Void) async {
            await play(name, for: duration) { await action(); return true }
        }

        private func newTab() -> Bool {
            let count = window.tabs.count
            workspace.newTab(in: window)
            return window.tabs.count == count + 1
        }

        private func closeLast() async -> Bool {
            let count = window.tabs.count
            await click(strip.closeFrame(of: strip.slots[count - 1]))
            return window.tabs.count == count - 1
        }

        private func split(_ axis: SplitTree.Axis) -> Bool {
            let count = window.selectedTab.splits.count
            workspace.split(window, on: axis)
            return window.selectedTab.splits.count == count + 1
        }

        /// The quick terminal's hotkey for the run, as Settings saves one: F20 with every modifier.
        static let hotkey = "90 ⌃⌥⇧⌘F20"

        /// Whether the app took the hotkey's event since the run last posted one.
        private static var tookHotkey = false

        /// Notes the input when the app takes the hotkey's event, not when the run posts it, so a frame the app commits
        /// before it has the event doesn't count against it. The system calls the handler installed last first, so this
        /// one runs before the app's and passes the event on.
        private static let notesHotkey: Void = {
            var pressed = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
            InstallEventHandler(GetApplicationEventTarget(), { _, _, _ in
                MainActor.assumeIsolated {
                    Player.tookHotkey = true
                    MotionCheck.input()
                }
                return OSStatus(eventNotHandledErr)
            }, 1, &pressed, nil, nil)
        }()

        /// Presses the quick terminal's hotkey, with the event the system puts on the app's queue when someone presses
        /// it in any app, and returns whether the app took it and the sheet came and took the keyboard in the next
        /// frame, or was gone once it had its time.
        private func pressHotkey(summoning: Bool) async -> Bool {
            Self.notesHotkey
            Self.tookHotkey = false
            var event: EventRef?
            CreateEvent(nil, OSType(kEventClassKeyboard), UInt32(kEventHotKeyPressed), GetCurrentEventTime(),
                        EventAttributes(kEventAttributeNone), &event)
            guard let event else { return false }
            // The app's one hotkey, which it registers as "Mutn" 1.
            var id = EventHotKeyID(signature: 0x4D75_746E, id: 1)
            SetEventParameter(event, EventParamName(kEventParamDirectObject), EventParamType(typeEventHotKeyID),
                              MemoryLayout<EventHotKeyID>.size, &id)
            PostEventToQueue(GetMainEventQueue(), event, EventPriority(kEventPriorityStandard))
            ReleaseEvent(event)
            guard summoning else {
                await rest(0.55)
                return Self.tookHotkey && QuickTerminal.shared.window?.isVisible == false
            }
            await stopwatch.nextFrame()
            await stopwatch.nextFrame()
            return Self.tookHotkey && QuickTerminal.shared.window.map { $0.isVisible && $0.isKeyWindow } ?? false
        }

        // MARK: A build's output

        /// Opens tabs until there are 20, sizes the window to 80 columns and has each tab's terminal print the build's
        /// log, which fills its history. Once the app is quiet it measures their memory, five seconds of nothing
        /// changing, and the build streaming in a tab while it's shown and then hidden.
        private func play(build folder: URL) async -> Build? {
            func fail(_ reason: String) -> Build? {
                failures.append("\(clockFormat.string(from: .now)) \(reason)")
                return nil
            }
            func path(_ name: String) -> String { folder.appending(path: name).path(percentEncoded: false) }
            while window.tabs.count < 20 {
                _ = newTab()
                await rest(0.2)
            }
            guard await fit(columns: 80) else { return fail("The window didn't fit 80 columns") }
            for (index, tab) in window.tabs.enumerated() {
                guard await type("cat '\(path("build.log"))'; touch '\(path("\(index).done"))'", in: tab) else {
                    return fail("Tab \(index + 1) didn't take the build's command: \(keyboardMiss)")
                }
            }
            let deadline = CACurrentMediaTime() + 60
            while window.tabs.indices.contains(where: { !FileManager.default.fileExists(atPath: path("\($0).done")) }) {
                guard CACurrentMediaTime() < deadline else { return fail("The tabs didn't finish printing the build") }
                await rest(0.25)
            }
            // The app is quiet once its clients have taken the last of the output.
            while CACurrentMediaTime() < deadline, await processorTime(over: 0.5) > 50 {}

            let server = (try? Data(contentsOf: Server.file)).flatMap { try? JSONDecoder().decode(Server.Address.self, from: $0) }
            guard let appMemory = Self.footprint(of: getpid()),
                  let serverMemory = server.flatMap({ Self.footprint(of: $0.process) }) else {
                return fail("The run couldn't read the memory the app and its server take")
            }
            // A cursor that takes typing blinks while the app is active, so the app rests as the last tab left it,
            // then with nothing taking typing.
            let idleBlinks = NSApp.isActive && nsWindow.isKeyWindow && nsWindow.firstResponder is NSTextInputClient
            let (idleWork, idleWakes) = await measureRest()
            nsWindow.makeFirstResponder(nil)
            let (steadyWork, steadyWakes) = await measureRest()

            let streaming = window.tabs[0]
            guard case .terminal(let client) = streaming.focused.content,
                  await type("python3 '\(path("stream.py"))' '\(path("build.log"))'", in: streaming) else {
                return fail("The first tab didn't take the stream's command")
            }
            await rest(1)
            let shownStream = await processorTime(over: 5)
            window.selection = window.tabs[1].id
            await rest(1)
            let hiddenStream = await processorTime(over: 5)
            guard client.program != nil else { return fail("The build didn't stream for the whole measure") }
            guard let input = await keyboard(of: streaming) else { return fail("The stream's tab didn't take Control-C") }
            press(input, "\u{3}", ignoringModifiers: "c", code: 8, flags: .control)
            for _ in 0..<50 where client.program != nil { await rest(0.1) }
            guard client.program == nil else { return fail("The stream didn't end at Control-C") }
            return Build(tabs: window.tabs.count, columns: client.size?.columns ?? 0, appMemory: appMemory,
                         serverMemory: serverMemory, idleWork: idleWork, idleWakes: idleWakes, idleBlinks: idleBlinks,
                         steadyWork: steadyWork, steadyWakes: steadyWakes,
                         shownStream: shownStream, hiddenStream: hiddenStream)
        }

        /// Sizes the window so its terminals are `columns` wide, from the width of a column it measures.
        private func fit(columns: Int) async -> Bool {
            guard case .terminal(let client) = window.selectedTab.focused.content else { return false }
            func measure(at width: CGFloat) async -> Int? {
                var frame = nsWindow.frame
                frame.size.width = width
                nsWindow.setFrame(frame, display: true)
                await rest(0.5)
                return client.size?.columns
            }
            let start = nsWindow.frame.width
            guard let wide = await measure(at: start), let narrow = await measure(at: start - 200), wide > narrow else {
                return false
            }
            let column = 200 / CGFloat(wide - narrow)
            var width = start - 200 + (CGFloat(columns - narrow) + 0.5) * column
            for _ in 0..<4 {
                guard let measured = await measure(at: width) else { return false }
                if measured == columns { return true }
                width += CGFloat(columns - measured) * column
            }
            return false
        }

        /// Types a command into a tab's terminal and presses Return, as a person would.
        private func type(_ command: String, in tab: Tab) async -> Bool {
            guard let input = await keyboard(of: tab) else { return false }
            input.insertText(command, replacementRange: NSRange(location: NSNotFound, length: 0))
            press(input, "\r", code: 36)
            return true
        }

        /// Types a line at the selected terminal's prompt a key at a time, at a quick typist's pace, then clears it
        /// with Control-U. It plays only if the terminal shows the line.
        private func typeLine() async -> Bool {
            let line = "the quick brown fox jumps over the lazy dog"
            guard let input = await keyboard(of: window.selectedTab) else { return false }
            for character in line {
                press(input, String(character), code: Self.keyCodes[character] ?? 0)
                await rest(.random(in: 0.06...0.14))
            }
            let shown = (input as? NSView)?.accessibilityValue() as? String
            press(input, "\u{15}", ignoringModifiers: "u", code: 32, flags: .control)
            return shown?.contains(line) == true
        }

        /// The keys on a U.S. keyboard that type the line.
        private static let keyCodes: [Character: UInt16] = [
            "a": 0, "b": 11, "c": 8, "d": 2, "e": 14, "f": 3, "g": 5, "h": 4, "i": 34, "j": 38, "k": 40, "l": 37,
            "m": 46, "n": 45, "o": 31, "p": 35, "q": 12, "r": 15, "s": 1, "t": 17, "u": 32, "v": 9, "w": 13, "x": 7,
            "y": 16, "z": 6, " ": 49,
        ]

        /// Shows a tab, and returns its terminal once that has the keyboard and is attached.
        private func keyboard(of tab: Tab) async -> (NSResponder & NSTextInputClient)? {
            guard case .terminal(let client) = tab.focused.content else { return nil }
            let previous = window.selection == tab.id ? nil : nsWindow.firstResponder
            window.selection = tab.id
            for _ in 0..<100 {
                if let input = nsWindow.firstResponder as? NSResponder & NSTextInputClient, input !== previous,
                   client.status == .connected {
                    return input
                }
                await rest(0.05)
            }
            let responder = nsWindow.firstResponder
            keyboardMiss = responder === previous ? "the keyboard stayed where it was"
                : responder is NSTextInputClient ? "its terminal took the keyboard, but its client was \(client.status)"
                : "the keyboard went to \(responder.map { "\(Swift.type(of: $0))" } ?? "nothing")"
            return nil
        }

        /// Why the last wait for a terminal's keyboard gave up, for the failure that reports it.
        private var keyboardMiss = ""

        /// Hands a key press to the terminal directly, as the pointer's events go to their view.
        private var palette: Palette { workspace.controller(of: window)!.palette }

        /// Closes the palette with Esc, and returns whether it closed.
        private func closePalette() async -> Bool {
            guard let field = paletteField else { return false }
            press(field, "\u{1B}", code: 53)
            await rest(0.2)
            return paletteField == nil
        }

        /// The command palette's field, while it has the keyboard.
        private var paletteField: NSTextView? {
            guard palette.isOpen, palette.hasKeyboard else { return nil }
            return nsWindow.firstResponder as? NSTextView
        }

        /// Presses a key a menu item takes with the event the system puts on the app's queue for it, so it goes through
        /// the window's key monitor and the menus as a person's does, at the time it's pressed.
        private func pressMenuKey(_ code: CGKeyCode, _ flags: CGEventFlags, repeating: Bool = false) {
            guard let key = CGEvent(keyboardEventSource: nil, virtualKey: code, keyDown: true) else { return }
            key.flags = flags
            key.timestamp = clock_gettime_nsec_np(CLOCK_UPTIME_RAW)
            key.setIntegerValueField(.keyboardEventAutorepeat, value: repeating ? 1 : 0)
            // The window the system sends a key to.
            key.setIntegerValueField(.mouseEventWindowUnderMousePointer, value: Int64(nsWindow.windowNumber))
            guard let event = NSEvent(cgEvent: key) else { return }
            MotionCheck.input()
            NSApp.postEvent(event, atStart: false)
        }

        private func press(_ input: NSResponder, _ characters: String, ignoringModifiers: String? = nil, code: UInt16,
                           flags: NSEvent.ModifierFlags = []) {
            guard let event = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: flags,
                                               timestamp: ProcessInfo.processInfo.systemUptime,
                                               windowNumber: nsWindow.windowNumber, context: nil,
                                               characters: characters,
                                               charactersIgnoringModifiers: ignoringModifiers ?? characters,
                                               isARepeat: false, keyCode: code) else { return }
            MotionCheck.input()
            input.keyDown(with: event)
        }

        /// Five seconds at rest, from once the main thread sleeps through a quarter second, so the last frames have
        /// drawn: the processor time the whole app uses each second, in milliseconds, and how often its main thread
        /// woke.
        private func measureRest() async -> (work: Double, wakes: Int) {
            let deadline = CACurrentMediaTime() + 5
            var start = CACurrentMediaTime()
            repeat {
                start = CACurrentMediaTime()
                await rest(0.25)
            } while CACurrentMediaTime() < deadline && stopwatch.wakes(from: start, to: CACurrentMediaTime()) > 0
            start = CACurrentMediaTime()
            let work = await processorTime(over: 5)
            return (work, stopwatch.wakes(from: start, to: CACurrentMediaTime()))
        }

        /// The processor time the whole app uses each second over `seconds`, in milliseconds.
        private func processorTime(over seconds: Double) async -> Double {
            let used = Stopwatch.processUsed()
            await rest(seconds)
            return (Stopwatch.processUsed() - used) * 1e3 / seconds
        }

        /// A process's memory as Activity Monitor counts it, its physical footprint, in MiB.
        private static func footprint(of process: pid_t) -> Double? {
            var usage = rusage_info_v4()
            let result = withUnsafeMutablePointer(to: &usage) {
                $0.withMemoryRebound(to: rusage_info_t?.self, capacity: 1) { proc_pid_rusage(process, RUSAGE_INFO_V4, $0) }
            }
            return result == 0 ? Double(usage.ri_phys_footprint) / 1_048_576 : nil
        }

        // MARK: The pointer

        private func center(of frame: CGRect) -> CGPoint { CGPoint(x: frame.midX, y: frame.midY) }

        private func click(_ frame: CGRect) async { await click(at: center(of: frame)) }

        private func click(at point: CGPoint) async {
            send(.leftMouseDown, at: point)
            await stopwatch.nextFrame()
            send(.leftMouseUp, at: point)
        }

        /// Presses a tab and drags it to another's place, a step on each frame.
        private func drag(from source: Int, to destination: Int, over duration: Double) async {
            let start = center(of: strip.frame(of: strip.slots[source]))
            let end = center(of: strip.frame(of: strip.slots[destination]))
            send(.leftMouseDown, at: start)
            await follow(over: duration) { progress in
                self.send(.leftMouseDragged, at: CGPoint(x: start.x + (end.x - start.x) * progress, y: start.y))
            }
            send(.leftMouseUp, at: end)
        }

        private var eventNumber = 0
        /// The view a press went to, which takes the drags and release that follow it, as the window would send them.
        private var pressed: NSView?

        /// Hands a pointer event to the view under it, at a point in the strip's coordinates, which run down from the
        /// window's top-left. The run starts from a terminal and never takes focus from the person at the Mac, so its
        /// window isn't key, and a window that isn't key keeps some presses for itself. The view gets them directly
        /// instead.
        private func send(_ type: NSEvent.EventType, at point: CGPoint) {
            eventNumber += 1
            let location = CGPoint(x: point.x, y: nsWindow.frame.height - point.y)
            guard let event = NSEvent.mouseEvent(with: type, location: location, modifierFlags: [],
                                                 timestamp: ProcessInfo.processInfo.systemUptime,
                                                 windowNumber: nsWindow.windowNumber, context: nil,
                                                 eventNumber: eventNumber, clickCount: 1,
                                                 pressure: type == .leftMouseUp ? 0 : 1) else { return }
            MotionCheck.input()
            switch type {
            case .leftMouseDown:
                pressed = nsWindow.contentView?.superview?.hitTest(location)
                pressed?.mouseDown(with: event)
            case .leftMouseDragged:
                pressed?.mouseDragged(with: event)
            default:
                pressed?.mouseUp(with: event)
                pressed = nil
            }
        }

        // MARK: Dividers and the window

        private var frames: SplitTree.Frames {
            let bounds = nsWindow.contentView?.bounds ?? .zero
            return window.selectedTab.tree.frames(in: bounds, spacing: SplitsView.spacing)
        }

        private var dividers: [SplitTree.Divider] { Array(frames.dividers.keys) }

        /// The tab's two stacked splits, top first, and the split the height of the tab beside them, which is how the
        /// split round leaves its three.
        private var stack: (splits: [UUID], beside: UUID) {
            let splits = frames.splits.sorted { $0.value.minY < $1.value.minY }
            let beside = splits.max { $0.value.height < $1.value.height }!.key
            return (splits.map(\.key).filter { $0 != beside }, beside)
        }

        /// Moves a split onto a target's edge by its handle, as a person does. Pick up split lifts it and carries the
        /// chip, a step on each frame, into the target's third nearest the edge until the slab shows there, and the
        /// moment named `name` lets go, which lands the slab and the split together. SwiftUI's gestures don't follow
        /// events sent to the window, so the run drives the move the way the handle's drag does.
        private func move(_ id: UUID, onto target: UUID, at edge: SplitTree.Direction, as name: String) async {
            let tab = window.selectedTab
            guard let controller = workspace.controller(of: window), let split = tab.splits[id],
                  let from = frames.splits[id]
            else { return failures.append("\(clockFormat.string(from: .now)) \(name)") }
            var landed = tab.tree
            landed.move(id, beside: [target], at: edge)
            let start = screen(center(of: from)), end = screen(point(nearest: edge, of: target))
            await play("Pick up split") {
                let move = Move(split, of: tab, from: controller)
                controller.move = move
                await self.follow(over: 0.3) { progress in
                    move.drag(to: CGPoint(x: start.x + (end.x - start.x) * progress,
                                          y: start.y + (end.y - start.y) * progress))
                }
                return controller.motion(of: tab).slab?.isLanding == false
            }
            await play(name) {
                guard let move = controller.move else { return false }
                controller.move = nil
                move.end()
                return tab.tree == landed
            }
        }

        /// Tears the first tab off into a window of its own, opens a web tab beside the window's others, as the strip
        /// test's window has, and drops the torn off tab back where it was, which closes its window. Then it closes the
        /// web tab, so the window ends with the tabs it began with, selected as they were.
        private func tearOffAndDropBack() async {
            guard let controller = workspace.controller(of: window), let screen = nsWindow.screen?.visibleFrame else {
                return failures.append("\(clockFormat.string(from: .now)) Drop off every window")
            }
            let (tab, selection, tabs) = (window.tabs[0], window.selection, window.tabs.map(\.id))
            // Beside the window, or under it, where a drop opens a window.
            let frame = nsWindow.frame
            let off = screen.maxX - frame.maxX > 200 ? CGPoint(x: frame.maxX + 120, y: frame.midY)
                : screen.minX - frame.minX < -200 ? CGPoint(x: frame.minX - 120, y: frame.midY)
                : CGPoint(x: frame.midX, y: frame.minY - 80)
            let lifted = Move(lifting: tab, from: controller)
            controller.move = lifted
            guard let first = strip.slots.first(where: { $0.id == tab.id }) else { return }
            let from = self.screen(center(of: strip.frame(of: first)))
            await follow(over: 0.3) { progress in
                lifted.drag(to: CGPoint(x: from.x + (off.x - from.x) * progress, y: from.y + (off.y - from.y) * progress))
            }
            await play("Drop off every window", for: 1) {
                controller.move = nil
                lifted.end()
                for _ in 0..<60 where self.workspace.windows.count < 2 { await self.rest(0.05) }
                return self.workspace.windows.count == 2
            }
            guard let torn = workspace.windows.first(where: { $0 !== window }),
                  let tornController = workspace.controller(of: torn), let tornWindow = tornController.window else {
                return failures.append("\(clockFormat.string(from: .now)) Drop in another window")
            }
            // The page waits unselected, as the hosted strip test's does, with the row at its leading end.
            workspace.newPage(in: window)
            window.selection = window.tabs[0].id
            await rest(1)
            // Back into the strip before the first tab, from the torn off window's.
            let dropped = Move(lifting: tab, from: tornController)
            tornController.move = dropped
            let start = tornWindow.convertPoint(toScreen: CGPoint(x: strip.capsuleFrame.minX + 40,
                                                                  y: tornWindow.frame.height - StripMotion.height / 2))
            let end = self.screen(CGPoint(x: strip.capsuleFrame.minX + 10, y: StripMotion.height / 2))
            await follow(over: 0.3) { progress in
                dropped.drag(to: CGPoint(x: start.x + (end.x - start.x) * progress,
                                         y: start.y + (end.y - start.y) * progress))
            }
            await play("Drop in another window", for: 1.2) {
                tornController.move = nil
                dropped.end()
                for _ in 0..<60 where self.workspace.windows.count > 1 { await self.rest(0.05) }
                return self.workspace.windows.count == 1 && window.tabs.first === tab
            }
            strip.pointerMoved(to: nil)
            if let page = window.tabs.first(where: { !tabs.contains($0.id) }) {
                window.selection = page.id
                workspace.close(in: window)
            }
            window.selection = selection
            await rest(0.5)
        }

        /// The point in a split's third nearest its edge, below the strip, where a drop lands beside the split alone,
        /// since each third holds its edge's levels with the largest nearest the line. A drop measures the splits with
        /// no gap between them, so the run does too.
        private func point(nearest edge: SplitTree.Direction, of id: UUID) -> CGPoint {
            let bounds = nsWindow.contentView?.bounds ?? .zero
            let frame = window.selectedTab.tree.frames(in: bounds, spacing: 0).splits[id] ?? .zero
            let tile = frame.divided(atDistance: max(0, StripMotion.height - frame.minY), from: .minYEdge).remainder
            let depth = 0.3
            switch edge {
            case .left: return CGPoint(x: tile.minX + tile.width * depth, y: tile.midY)
            case .right: return CGPoint(x: tile.maxX - tile.width * depth, y: tile.midY)
            case .up: return CGPoint(x: tile.midX, y: tile.minY + tile.height * depth)
            case .down: return CGPoint(x: tile.midX, y: tile.maxY - tile.height * depth)
            }
        }

        /// A point in the strip's coordinates, which run down from the window's top-left, on the screen.
        private func screen(_ point: CGPoint) -> CGPoint {
            nsWindow.convertPoint(toScreen: CGPoint(x: point.x, y: nsWindow.frame.height - point.y))
        }

        /// Drags the tab's divider by `distance`, a step on each frame, as its drag does. SwiftUI's gestures don't follow
        /// events sent to the window, so the run moves the divider the way the gesture does.
        private func dragDivider(by distance: CGFloat, over duration: Double) async {
            guard let divider = dividers.first else { return }
            await drag([divider], by: CGSize(width: distance, height: distance), over: duration)
        }

        /// Drags where the tab's dividers meet by `translation`, as the corner's drag does.
        private func dragCorner(by translation: CGSize, over duration: Double) async {
            guard let corner = frames.corners.keys.first else { return }
            await drag(corner.dividers, by: translation, over: duration)
        }

        private func drag(_ dividers: [SplitTree.Divider], by translation: CGSize, over duration: Double) async {
            let tab = window.selectedTab
            guard let bounds = nsWindow.contentView?.bounds else { return }
            let start = tab.tree
            tab.isResizing = true
            defer { tab.isResizing = false }
            await follow(over: duration) { progress in
                tab.resize(dividers, from: start,
                           by: CGSize(width: translation.width * progress, height: translation.height * progress),
                           in: bounds, spacing: SplitsView.spacing, minimum: SplitsView.minimum,
                           covered: StripMotion.height, snap: SplitsView.snap)
            }
        }

        /// Narrows the window by `distance` and widens it back, a step on each frame, inside a live resize as dragging its
        /// edge makes one.
        private func resize(by distance: CGFloat, over duration: Double) async {
            let frame = nsWindow.frame
            // Only the window server starts a live resize, from a drag on the window's edge, so the run asks the window
            // directly. The window and every view in it then hear it start and end as they do for a drag.
            let start = Selector(("_startLiveResize")), end = Selector(("_endLiveResize"))
            if nsWindow.responds(to: start) { nsWindow.perform(start) }
            await follow(over: duration) { progress in
                var next = frame
                next.size.width += distance * (1 - abs(1 - 2 * progress))
                Prof.span(setFrame: { self.nsWindow.setFrame(next, display: true) })
            }
            nsWindow.setFrame(frame, display: true)
            if nsWindow.responds(to: end) { nsWindow.perform(end) }
        }

        /// Calls `step` once a display frame with how far through `duration` it is.
        private func follow(over duration: Double, _ step: (Double) -> Void) async {
            let start = CACurrentMediaTime()
            while true {
                let progress = min(1, (CACurrentMediaTime() - start) / duration)
                MotionCheck.input()
                step(progress)
                if progress >= 1 { return }
                await stopwatch.nextFrame()
            }
        }
    }

    /// The display's frames, from a display link on the window, and the work the main thread does between its sleeps.
    @MainActor private final class Stopwatch: NSObject {
        private var link: CADisplayLink?
        /// Each frame's display time, with the processor time the whole app had used when the display link fired.
        private var ticks: [(time: Double, process: Double)] = []
        /// Each time the main thread woke, until it slept again, with the processor time it used meanwhile.
        private var work: [(start: Double, end: Double, used: Double, instr: Double)] = []
        private var awake: (time: Double, used: Double, instr: Double)?
        /// When the frame AppKit is about to draw began, until it draws it, and when the display shows it.
        private var drawing: (time: Double, shown: Double)?
        private var marker: Marker?

        /// One display frame: how many the display showed twice before the next, the main thread's processor and
        /// awake time, and the processor time of the app's other threads, all in seconds.
        struct Frame {
            var missed: Int
            var work: Double
            var awake: Double
            var otherThreads: Double
            var instr: Double = 0
            var parts: [Double] = []
        }
        private var waiters: [CheckedContinuation<Void, Never>] = []
        private(set) var interval: Double = 0

        func start(on window: NSWindow) {
            let observer = CFRunLoopObserverCreateWithHandler(
                nil, CFRunLoopActivity.afterWaiting.rawValue | CFRunLoopActivity.beforeWaiting.rawValue, true, 0
            ) { [weak self] _, activity in
                MainActor.assumeIsolated { self?.observe(activity) }
            }
            CFRunLoopAddObserver(CFRunLoopGetMain(), observer, .commonModes)
            // A frame is noted as AppKit draws it, once it has laid out what the frame's tick changed and before it
            // commits. An input later in the tick's pass shows only in a later commit, however soon the pass rests.
            let marker = Marker(frame: CGRect(x: 0, y: 0, width: 1, height: 1))
            marker.wantsLayer = true
            marker.drawn = { [weak self] in
                guard let drawing = self?.drawing else { return }
                self?.drawing = nil
                MotionCheck.sample(at: drawing.time, shown: drawing.shown)
            }
            window.contentView!.addSubview(marker)
            self.marker = marker
            awake = (CACurrentMediaTime(), Self.used(), Self.instructions())
            let link = window.contentView!.displayLink(target: self, selector: #selector(tick(_:)))
            link.add(to: .main, forMode: .common)
            self.link = link
        }

        /// Stops the display frames. The main thread's wakes are still counted.
        func stop() {
            link?.invalidate()
            link = nil
            marker?.removeFromSuperview()
            marker = nil
        }

        func nextFrame() async {
            await withCheckedContinuation { waiters.append($0) }
        }

        /// How many times the main thread woke between two times.
        func wakes(from start: Double, to end: Double) -> Int {
            work.count(where: { $0.start >= start && $0.start < end })
        }

        private func observe(_ activity: CFRunLoopActivity) {
            let now = CACurrentMediaTime(), used = Self.used(), instr = Self.instructions()
            if activity == .afterWaiting {
                awake = (now, used, instr)
            } else if let start = awake {
                work.append((start.time, now, used - start.used, instr - start.instr))
                awake = nil
            }
        }

        /// The processor time the calling thread has used, in seconds.
        private static func used() -> Double {
            Double(clock_gettime_nsec_np(CLOCK_THREAD_CPUTIME_ID)) / 1e9
        }

        nonisolated(unsafe) private static var tid: UInt64 = 0
        nonisolated(unsafe) private static var counts = [UInt8](repeating: 0, count: 88)
        /// The main thread's retired instructions on both perf levels, from proc_pidinfo's PROC_PIDTHREADCOUNTS.
        private static func instructions() -> Double {
            if tid == 0 { pthread_threadid_np(nil, &tid) }
            let read = counts.withUnsafeMutableBytes { proc_pidinfo(getpid(), 34, tid, $0.baseAddress, 88) }
            guard read == 88 else { return 0 }
            return counts.withUnsafeBytes {
                Double($0.load(fromByteOffset: 8, as: UInt64.self) &+ $0.load(fromByteOffset: 48, as: UInt64.self))
            }
        }

        /// The processor time every thread of the app has used, in seconds.
        static func processUsed() -> Double {
            Double(clock_gettime_nsec_np(CLOCK_PROCESS_CPUTIME_ID)) / 1e9
        }

        private var snapshots: [[Double]] = []
        @objc private func tick(_ link: CADisplayLink) {
            ticks.append((link.timestamp, Self.processUsed()))
            snapshots.append(Prof.parts)
            interval = link.duration
            // A frame AppKit never drew showed the one before it again, so it isn't noted.
            drawing = (CACurrentMediaTime(), link.targetTimestamp)
            marker?.needsDisplay = true
            let waiting = waiters
            waiters = []
            for waiter in waiting { waiter.resume() }
        }

        /// A point of the window that each tick marks for display, so AppKit tells the stopwatch when it draws the
        /// frame. Clicks and VoiceOver pass over it.
        private final class Marker: NSView {
            var drawn: () -> Void = {}
            override var wantsUpdateLayer: Bool { true }
            override func updateLayer() { drawn() }
            override func hitTest(_ point: NSPoint) -> NSView? { nil }
            override func isAccessibilityElement() -> Bool { false }
        }

        /// The frames between two times, starting with the frame that holds the start, since a moment's first change
        /// lands before the next tick. A wake that spans a frame boundary counts toward each frame by the share of it
        /// that frame holds. The other threads' time runs from one tick to the next, since the display link fires on
        /// the main thread, when it's free.
        func frames(from start: Double, to end: Double) -> [Frame] {
            let ticks = ticks[(ticks.lastIndex { $0.time <= start } ?? 0)...].prefix { $0.time <= end }
            guard let begin = ticks.first?.time else { return [] }
            // The wakes are in order, so each frame's search starts from the first wake that ends after it begins.
            var first = 0, last = work.count
            while first < last {
                let middle = (first + last) / 2
                if work[middle].end <= begin { first = middle + 1 } else { last = middle }
            }
            var frames: [Frame] = []
            for (index, (from, to)) in zip(ticks.indices, zip(ticks, ticks.dropFirst())) {
                let missed = interval > 0 ? max(0, Int(((to.time - from.time) / interval).rounded()) - 1) : 0
                while first < work.count, work[first].end <= from.time { first += 1 }
                var used = 0.0, awake = 0.0, instr = 0.0
                for span in work[first...] {
                    if span.start >= to.time { break }
                    let overlap = min(span.end, to.time) - max(span.start, from.time)
                    if overlap > 0 {
                        used += span.used * overlap / max(span.end - span.start, overlap)
                        instr += span.instr * overlap / max(span.end - span.start, overlap)
                        awake += overlap
                    }
                }
                let parts = zip(snapshots[index + 1], snapshots[index]).map { $0 - $1 }
                frames.append(Frame(missed: missed, work: used, awake: awake,
                                    otherThreads: max(0, to.process - from.process - used), instr: instr, parts: parts))
            }
            return frames
        }
    }
}
