import SwiftUI

/// Which of a tab's splits shows its handle, and whether it shows as its grip or has grown into its buttons.
///
/// One shows for the split the pointer is in, for a moment as the chip flies back into it, and under its menu of both
/// kinds. It never comes in under a moving pointer, so a click meant for the terminal can't land on one of its buttons.
@MainActor @Observable final class Handles {
    /// The split whose handle a drag holds as the chip, which shows no handle until it's let go. Lifting it ends the
    /// handle's hover, since no hover comes while the pointer drags, so after the drop the handle shows only as the chip
    /// flies back into it, and the pointer's next reach for it starts afresh.
    var held: UUID? {
        didSet {
            guard held != nil else { return }
            resting?.cancel()
            resting = nil
            reaching = nil
            hovered = nil
            opened = nil
        }
    }
    /// The split whose handle shows because the pointer reaches for it.
    private(set) var hovered: UUID?
    /// The split whose grip has grown into its handle, until the pointer leaves the handle or the handle goes.
    private(set) var opened: UUID?
    /// The split the pointer has been reaching for since it came into its reach, whose handle shows once it has
    /// stayed a moment.
    @ObservationIgnored private var reaching: UUID?
    /// Whether the pointer is on the hovered split's handle, where a press acts on it rather than the terminal.
    @ObservationIgnored private(set) var isOnHandle = false
    /// What shows or hides the handle once the pointer rests, which a move of the pointer starts again.
    @ObservationIgnored private var resting: Task<Void, Never>?
    /// What hides the focused split's handle once the pointer rests in it, which a move of the pointer starts again.
    @ObservationIgnored private var idling: Task<Void, Never>?
    /// The split whose handle shows for a moment as the chip flies back into it.
    private(set) var flashed: UUID?
    @ObservationIgnored private var flashing: Task<Void, Never>?
    /// Whether a handle's menu of both kinds is open, which keeps the handle open under it, though the pointer has left
    /// its glass, until the menu closes.
    @ObservationIgnored var isShowingKinds = false

    /// How long the pointer stays in a split before its handle shows, so sweeping across splits on the way to a tab
    /// shows nothing, how long it rests where the handle would be before the handle comes in under it, and how long it
    /// rests in the focused split before the handle goes, out of the way of what you type.
    static let dwell = 0.1, rest = 0.15, idle = 0.5

    /// Follows the pointer as it moves over the tab: in `split`, which reaches for its handle, whether it's `onHandle`
    /// and whether the split `isFocused`, or nil elsewhere. The handle shows once the pointer has stayed in the split
    /// 0.1 s, and stays until the pointer leaves it, or in the focused split until the pointer rests off the handle
    /// 0.5 s. It never appears under the pointer, so a pointer on its place gets it only once it rests there 0.15 s,
    /// and a click meant for the terminal can't land on a button. The handle shows as its grip, which grows into the
    /// buttons as soon as the pointer reaches it and shrinks back as soon as the pointer leaves the handle.
    func pointer(reaching split: UUID?, onHandle: Bool, isFocused: Bool = false) {
        guard !isShowingKinds else { return }
        isOnHandle = split != nil && onHandle
        idling?.cancel()
        if split != nil, isFocused, !onHandle {
            idling = Task { [weak self] in
                try? await Task.sleep(for: .seconds(Self.idle))
                guard !Task.isCancelled else { return }
                self?.hide(pressing: false)
            }
        }
        if opened != nil, opened != split || !onHandle { open(nil) }
        guard let split else {
            resting?.cancel()
            reaching = nil
            return show(nil)
        }
        if hovered == split {
            resting?.cancel()
            if onHandle { open(split) }
            return
        }
        if hovered != nil { show(nil) }
        if onHandle {
            reaching = nil
            resting?.cancel()
            wait(Self.rest) { $0.show(split) }
        } else if reaching != split {
            reaching = split
            resting?.cancel()
            wait(Self.dwell) { handles in
                if !handles.isOnHandle { handles.show(split) }
            }
        }
    }

    /// Hides the handle as a person types or scrolls, or presses anywhere but on it to select, drag a divider or
    /// click, until the pointer moves again.
    func hide(pressing: Bool) {
        guard !isShowingKinds, hovered != nil || resting != nil, !(pressing && isOnHandle && hovered != nil) else { return }
        resting?.cancel()
        resting = nil
        reaching = nil
        show(nil)
    }

    /// Fades the handle of `split` in over 0.1 s with ease in, so a pointer crossing on its way shows nothing, or the
    /// shown one out over 0.15 s. It comes back as its grip.
    private func show(_ split: UUID?) {
        guard hovered != split else { return }
        withAnimation(split == nil ? .easeOut(duration: 0.15) : .easeIn(duration: 0.1)) {
            hovered = split
            opened = nil
        }
    }

    /// Grows the grip of `split` into its handle on Grow, or shrinks the grown one back for nil. With Reduce Motion
    /// one fades into the other.
    func open(_ split: UUID?) {
        guard opened != split else { return }
        withAnimation(Motion.reducesMotion ? .easeInOut(duration: 0.15) : .spring(Motion.grow)) { opened = split }
    }

    private func wait(_ seconds: Double, then act: @escaping @MainActor (Handles) -> Void) {
        resting = Task { [weak self] in
            try? await Task.sleep(for: .seconds(seconds))
            guard !Task.isCancelled, let self else { return }
            act(self)
        }
    }

    /// Shows a split's handle for 1 s as the chip flies back into it, then fades it over 0.25 s.
    func flash(_ id: UUID) {
        flashing?.cancel()
        withAnimation(.easeIn(duration: 0.1)) { flashed = id }
        flashing = Task { [weak self] in
            try? await Task.sleep(for: .seconds(1))
            guard !Task.isCancelled else { return }
            withAnimation(.easeOut(duration: 0.25)) { self?.flashed = nil }
        }
    }

    /// Lets the handle go with its menu of both kinds once the menu closes, unless nothing was `picked` and the pointer
    /// is back `onHandle`, since the pointer may not move again to let it go.
    func kindsClosed(picked: Bool, onHandle: Bool) {
        isShowingKinds = false
        if picked || !onHandle { hide(pressing: false) }
    }
}
