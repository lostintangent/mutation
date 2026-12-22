import AppKit

/// Runs an action on the display's frame after the one that first shows a window's selected tab, the window in
/// front unless another is given, so work a launch can put off holds back neither that frame nor the terminals that
/// connect as it lays them out. A window no one can see draws no frames, so the action waits a second at most, and
/// with no window it runs at once.
@MainActor func afterFirstFrame(in window: NSWindow? = nil, _ action: @escaping @MainActor () -> Void) {
    let workspace = Workspace.shared
    let window = window ?? workspace.lastUsed.flatMap { workspace.controller(of: $0)?.window }
    let controller = window?.windowController as? WindowController
    var frames = 0
    var clock: FrameClock?
    let run = {
        guard let waiting = clock else { return }
        waiting.attach(to: nil)
        clock = nil
        action()
    }
    clock = FrameClock { _ in
        // The display ticks before the window's first frame too, so the count starts once its tab is laid out.
        if frames > 0 || controller?.hasLaidOutSelection != false { frames += 1 }
        if frames == 2 { run() }
        return frames < 2
    }
    clock?.attach(to: window?.contentView)
    guard clock?.isAttached == true else {
        clock = nil
        return action()
    }
    clock?.start()
    Task { try? await Task.sleep(for: .seconds(1)); run() }
}

/// Runs an action once the app has gone a second since a time with no key, click or scroll, no mouse button held and
/// no frame of a motion, so its work lands on no one's typing, drag or motion, or at a `deadline` that comes first.
/// It looks a moment from now at the soonest, so what the last step changed has been drawn, and again whenever
/// something has happened since.
@MainActor func whenQuiet(since start: TimeInterval = 0, by deadline: TimeInterval = .infinity,
                          _ action: @escaping @MainActor () -> Void) {
    func wait() -> TimeInterval {
        let now = ProcessInfo.processInfo.systemUptime
        let held = NSEvent.pressedMouseButtons == 0 ? 0 : now
        return min(max(start, WindowController.lastInput, FrameClock.lastFrame, held) + 1, deadline) - now
    }
    after(max(wait(), 0.3)) { wait() > 0 ? whenQuiet(since: start, by: deadline, action) : action() }
}

/// Runs an action once no motion has stepped for a few frames, so work a motion's change needs, but not in its
/// frames, lands once it settles.
@MainActor func whenStill(_ action: @escaping @MainActor () -> Void) {
    after(0.1) {
        ProcessInfo.processInfo.systemUptime - FrameClock.lastFrame < 0.05 ? whenStill(action) : action()
    }
}

/// Runs an action after a time in the run loop's default mode, which a drag holds off.
@MainActor func after(_ seconds: Double, _ action: @escaping @MainActor () -> Void) {
    RunLoop.main.add(Timer(timeInterval: seconds, repeats: false) { _ in MainActor.assumeIsolated(action) },
                     forMode: .default)
}
