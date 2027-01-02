import Foundation
import IOKit.pwr_mgt
import notify

/// Keep Awake, which keeps this Mac from sleeping while it's idle, and its display on too, as `caffeinate` does. The app
/// saves the choice with the other settings and tells the server, which holds it, so it lasts after the app quits and
/// comes back whenever the server starts.
enum KeepAwake: String, CaseIterable {
    case off, mac, display

    /// The default the choice is saved in.
    static let key = "keepAwake"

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

    /// The choice saved.
    static var chosen: KeepAwake { UserDefaults.standard.string(forKey: key).flatMap(Self.init) ?? .off }

    /// Tells the server that the saved choice changed. It hears it as a notification, since defaults tell another
    /// process of a change only on its main run loop, and the server's main thread waits on its terminals.
    static func changed() { notify_post(notification) }

    private static var notification: String { (Bundle.main.bundleIdentifier ?? "mutation") + ".keepAwake" }

    // MARK: The server

    /// Holds what the saved choice asks for, and follows the choice as the app changes it, for as long as the server
    /// runs.
    static func hold() {
        let queue = DispatchQueue(label: "Keep Awake")
        let assertion = Assertion()
        var token: Int32 = 0
        notify_register_dispatch(notification, &token, queue) { _ in assertion.hold(chosen) }
        queue.sync { assertion.hold(chosen) }
    }

    /// The power assertion that keeps this Mac awake for a choice, named so `pmset -g assertions` says where it's from.
    final class Assertion {
        static let name = "Keep Awake in Mutation's Settings"
        private var held: (choice: KeepAwake, id: IOPMAssertionID)?

        /// Lets go of what this process held before it ran a new build in its place, as the server does for an update,
        /// since the system keeps a process's assertions through it and the new build can't name them.
        init() {
            for assertion in Self.held() { IOPMAssertionRelease(assertion.id) }
        }

        /// Holds the assertion `choice` asks for, or none when it's off. The new one comes before the old one goes, so
        /// the Mac can't sleep between them.
        func hold(_ choice: KeepAwake) {
            guard choice != held?.choice ?? .off else { return }
            let type = choice == .display ? kIOPMAssertionTypePreventUserIdleDisplaySleep
                : kIOPMAssertionTypePreventUserIdleSystemSleep
            var id = IOPMAssertionID(0)
            let taken = choice != .off && IOPMAssertionCreateWithName(
                type as CFString, IOPMAssertionLevel(kIOPMAssertionLevelOn), Self.name as CFString, &id) == kIOReturnSuccess
            if let held { IOPMAssertionRelease(held.id) }
            held = taken ? (choice, id) : nil
        }

        /// This process's assertions with Keep Awake's name, with their types. The system lists each one's ID under
        /// `AssertionId`, as `pmset -g assertions` shows it, though IOKit's header names no key for it.
        static func held() -> [(id: IOPMAssertionID, type: String)] {
            var byProcess: Unmanaged<CFDictionary>?
            guard IOPMCopyAssertionsByProcess(&byProcess) == kIOReturnSuccess,
                  let all = byProcess?.takeRetainedValue() as? [NSNumber: [[String: Any]]] else { return [] }
            return (all[NSNumber(value: getpid())] ?? []).compactMap { assertion in
                guard assertion["AssertName"] as? String == name, let id = assertion["AssertionId"] as? NSNumber,
                      let type = assertion["AssertType"] as? String else { return nil }
                return (IOPMAssertionID(truncatingIfNeeded: id.int64Value), type)
            }
        }
    }
}
