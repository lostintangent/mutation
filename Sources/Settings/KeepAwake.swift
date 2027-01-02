import Foundation
import IOKit.pwr_mgt
import notify

/// Keep Awake, which keeps this Mac from sleeping while it's idle, and its display on too, as `caffeinate` does. The app
/// saves the choice with the other settings and tells the server, which holds it, so it lasts after the app quits and
/// comes back whenever the server starts.
enum KeepAwake: String, CaseIterable {
    case off, mac, display

    var title: String {
        switch self {
        case .off: "Off"
        case .mac: "Mac"
        case .display: "Mac and Display"
        }
    }

    /// What the gear says it's doing while Keep Awake is on, after its name.
    var state: String? {
        switch self {
        case .off: nil
        case .mac: "keeping your Mac awake"
        case .display: "keeping your Mac and display awake"
        }
    }

    /// Tells the server that the saved choice changed. It hears it as a notification, since defaults tell another
    /// process of a change only on its main run loop, and the server's main thread waits on its terminals.
    static func changed() { notify_post(notification) }

    private static let notification = (Bundle.main.bundleIdentifier ?? "mutation") + ".keepAwake"

    // MARK: The server

    /// Holds the saved choice, and each one the app changes it to, for as long as the server runs.
    static func followSettings() {
        let queue = DispatchQueue(label: "Keep Awake")
        var token: Int32 = 0
        notify_register_dispatch(notification, &token, queue) { _ in TerminalSettings().keepAwake.hold() }
        queue.async { TerminalSettings().keepAwake.hold() }
    }

    /// What `pmset -g assertions` says keeps the Mac awake.
    private static let name = "Keep Awake in Mutation's Settings"

    /// Takes the power assertion the choice asks for, or none when it's off, before it lets go of the last one, so the
    /// Mac can't sleep between them.
    private func hold() {
        let last = Self.held()
        if self != .off {
            let type = self == .mac ? kIOPMAssertionTypePreventUserIdleSystemSleep
                : kIOPMAssertionTypePreventUserIdleDisplaySleep
            var id = IOPMAssertionID(0)
            IOPMAssertionCreateWithName(type as CFString, IOPMAssertionLevel(kIOPMAssertionLevelOn),
                                        Self.name as CFString, &id)
        }
        for id in last { IOPMAssertionRelease(id) }
    }

    /// The assertions this process holds for Keep Awake. It asks the system, because an update runs a new build as the
    /// same process, which keeps its assertions. The system lists each one's ID under `AssertionId`, though IOKit's
    /// header names no key for it.
    static func held() -> [IOPMAssertionID] {
        var all: Unmanaged<CFDictionary>?
        IOPMCopyAssertionsByProcess(&all)
        let byProcess = all?.takeRetainedValue() as? [pid_t: [[String: Any]]]
        return (byProcess?[getpid()] ?? []).filter { $0[kIOPMAssertionNameKey] as? String == name }
            .compactMap { $0["AssertionId"] as? IOPMAssertionID }
    }
}
