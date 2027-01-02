import AppKit
import Testing
import Thrush
@testable import Mutation
@testable import MutationBench

@MainActor @Suite(.disabled(if: Motion.reducesMotion)) struct SplitsMotionTests {
    private let bounds = CGRect(x: 0, y: 0, width: 800, height: 500)
    private let window = NSWindow(contentRect: CGRect(x: 0, y: 0, width: 800, height: 500), styleMask: .borderless,
                                  backing: .buffered, defer: true)

    @Test func aNewSplitsDividerUncoversItsTerminalAtItsFinalSize() throws {
        let first = Split.terminal()
        let tab = Tab(first)
        let motion = motion(of: tab)
        let second = Split.terminal()
        tab.insert(second, beside: first.id, on: .horizontal)
        motion.follow(tab, in: bounds, animated: true)

        let final = tab.tree.frames(in: bounds, spacing: SplitsView.spacing)
        // The new canvas grows from the trailing edge, and moves in the frame of the change rather than a frame later.
        let entering = motion.canvases[1].frame.value
        #expect(abs(entering.maxX - bounds.maxX) < 0.01 && entering.minX < bounds.maxX)
        repeat {
            let old = motion.canvases[0].frame.value, new = motion.canvases[1].frame.value
            let divider = try #require(motion.dividers.values.first).value
            #expect(new.minX >= old.maxX && new.minX <= old.maxX + SplitsView.spacing)
            #expect(abs(divider.maxX - new.minX) < 0.01)
            if new != final.splits[second.id] { #expect(motion.canvases[1].grid == final.splits[second.id]) }
        } while motion.step(1.0 / 120)
        #expect(motion.canvases.map(\.frame.value) == [final.splits[first.id], final.splits[second.id]])
        #expect(motion.canvases[1].grid == nil)
    }

    @Test func aClosingSplitsCanvasStaysUntilItsNeighborHasCrossedIt() {
        let first = Split.terminal(), second = Split.terminal()
        let tab = Tab(first)
        tab.insert(second, beside: first.id, on: .vertical)
        let motion = motion(of: tab)
        _ = tab.remove(second.id)
        motion.follow(tab, in: bounds, animated: true)

        #expect(motion.canvases.map(\.id) == [first.id, second.id])
        #expect(motion.dividers.isEmpty)
        repeat {
            let neighbor = motion.canvases[0].frame.value
            if let closing = motion.canvases.first(where: \.isClosing) {
                let empty = motion.uncovered(closing)
                #expect(empty.minY >= neighbor.maxY && empty.minY <= neighbor.maxY + SplitsView.spacing)
                #expect(empty.maxY == bounds.maxY)
            } else {
                #expect(neighbor == bounds)
            }
        } while motion.step(1.0 / 120)
        #expect(motion.canvases.map(\.id) == [first.id])
    }

    /// The divider between a closing split and the neighbor taking its room rides that neighbor's edge in full, then
    /// dissolves short of the window's edge, or lands on the divider it reaches and merges with it, as the middle of
    /// three columns does, and goes once the neighbor settles.
    @Test(arguments: [0, 1, 2]) func aClosingSplitsDividerRidesItsNeighborsEdge(closing index: Int) throws {
        let splits = [Split.terminal(), Split.terminal(), Split.terminal()]
        let tab = Tab(splits[0])
        tab.insert(splits[1], beside: splits[0].id, on: .horizontal)
        tab.insert(splits[2], beside: splits[1].id, on: .horizontal)
        let motion = motion(of: tab)
        _ = tab.remove(splits[index].id)
        motion.follow(tab, in: bounds, animated: true)

        #expect(motion.closingDividers.count == 1)
        let riding = try #require(motion.closingDividers.first)
        #expect(riding.neighbor == splits[index == 0 ? 1 : index - 1].id)
        #expect(motion.strength(of: riding) == 1)
        var strength = 1.0
        repeat {
            let edge = try #require(motion.canvases.first { $0.id == riding.neighbor }).frame.value
            let line = motion.frame(of: riding)
            #expect(abs(index == 0 ? line.maxX - edge.minX : line.minX - edge.maxX) < 0.001)
            #expect(line.height == bounds.height)
            #expect(motion.strength(of: riding) <= strength)
            strength = motion.strength(of: riding)
        } while motion.step(1.0 / 120)
        #expect(motion.closingDividers.isEmpty)
        #expect(motion.strength(of: riding) == 0)
        if index == 1 { #expect(motion.frame(of: riding) == motion.dividers.values.first?.value) }
    }

    @Test(arguments: [false, true]) func aColumnGrowingAcrossTwoClosingSplitsLeavesNoGap(aFrameApart: Bool) {
        let left = Split.terminal(), top = Split.terminal(), bottom = Split.terminal(), right = Split.terminal()
        let tab = Tab(left)
        tab.insert(top, beside: left.id, on: .horizontal)
        tab.insert(right, beside: top.id, on: .horizontal)
        tab.insert(bottom, beside: top.id, on: .vertical)
        let motion = motion(of: tab)
        _ = tab.remove(top.id)
        // Following the first close takes its first step, so a second close after it lands a frame later.
        if aFrameApart { motion.follow(tab, in: bounds, animated: true) }
        _ = tab.remove(bottom.id)
        motion.follow(tab, in: bounds, animated: true)

        expectTiled(motion)
        #expect(motion.canvases.map(\.id) == [left.id, right.id])
    }

    /// A column of rows growing over a closing split trims it as one neighbor would, so none of it stays under them.
    @Test func aStackGrowingAcrossAClosingSplitLeavesNothingUnderIt() {
        let top = Split.terminal(), bottom = Split.terminal(), right = Split.terminal()
        let tab = Tab(top)
        tab.insert(right, beside: top.id, on: .horizontal)
        tab.insert(bottom, beside: top.id, on: .vertical)
        let motion = motion(of: tab)
        _ = tab.remove(right.id)
        motion.follow(tab, in: bounds, animated: true)

        expectTiled(motion)
        #expect(motion.canvases.map(\.id) == [top.id, bottom.id])
    }

    @Test func closingAMaximizedSplitShowsOnlyWhatItsNeighborHasntCrossed() {
        let first = Split.terminal(), second = Split.terminal()
        let tab = Tab(first)
        tab.insert(second, beside: first.id, on: .horizontal)
        tab.isMaximized = true
        let motion = motion(of: tab)
        _ = tab.remove(second.id)
        motion.follow(tab, in: bounds, animated: true)

        expectTiled(motion)
        #expect(motion.canvases.map(\.id) == [first.id])
    }

    @Test(arguments: [false, true]) func aMovedSplitLandsAtItsFinalSizeAndLeavesAnEmptyCanvas(acrossColumns: Bool) throws {
        let left = Split.terminal(), top = Split.terminal(), bottom = Split.terminal()
        let tab = Tab(left)
        tab.insert(top, beside: left.id, on: .horizontal)
        tab.insert(bottom, beside: top.id, on: .vertical)
        // The split that moves is the taller, so the neighbor that takes its place slides through where it was.
        let stack = try #require(tab.tree.frames(in: bounds, spacing: SplitsView.spacing).dividers.keys.first {
            $0.axis == .vertical
        })
        tab.resize([stack], from: tab.tree, by: CGSize(width: 0, height: -150), in: bounds)
        let motion = motion(of: tab)
        tab.move(bottom.id, beside: [acrossColumns ? left.id : top.id], at: acrossColumns ? .down : .up)
        motion.follow(tab, in: bounds, animated: true)

        let final = tab.tree.frames(in: bounds, spacing: SplitsView.spacing).splits
        #expect(motion.canvases.count == 4)
        #expect(motion.canvases.first { $0.id == bottom.id }?.grid == final[bottom.id])
        expectTiled(motion)
        #expect(Set(motion.canvases.map(\.id)) == [left.id, top.id, bottom.id])
        #expect(motion.canvases.allSatisfy { $0.frame.value == final[$0.id] && $0.grid == nil })
    }

    /// A split opened maximized, as a local address opens, comes in from the trailing edge at its full size. The splits it
    /// covers keep their grids until they stop, even one still opening, so their text never reflows in sight.
    @Test(arguments: [false, true]) func aSplitOpenedMaximizedCoversSplitsThatStayStill(midMotion: Bool) throws {
        let first = Split.terminal(), maximized = Split.terminal()
        let tab = Tab(first)
        let motion = motion(of: tab)
        if midMotion {
            tab.insert(.terminal(), beside: first.id, on: .horizontal)
            motion.follow(tab, in: bounds, animated: true)
        }
        let grids = motion.canvases.map { $0.grid ?? $0.frame.value }
        tab.insert(maximized, beside: tab.focus, on: .horizontal)
        tab.isMaximized = true
        motion.follow(tab, in: bounds, animated: true)

        let entering = try #require(motion.canvases.last)
        #expect(motion.covering == maximized.id && entering.id == maximized.id && entering.frame.value.minX > bounds.midX)
        repeat {
            for (canvas, grid) in zip(motion.canvases, grids + [bounds]) where canvas.frame.isMoving {
                #expect(canvas.grid == grid)
            }
            #expect(MotionCheck.cover(motion.canvases.map(\.frame.value), in: bounds).apart <= SplitsView.spacing)
        } while motion.step(1.0 / 120)
        var final = tab.tree.frames(in: bounds, spacing: SplitsView.spacing).splits
        final[maximized.id] = bounds
        #expect(motion.canvases.allSatisfy { $0.frame.value == final[$0.id] && $0.grid == nil })
    }

    /// A split put back flies over its neighbors, and what their dividers open ahead of it is an empty canvas, whether
    /// it floated long ago or its canvas is still closing.
    @Test(arguments: [false, true]) func aSplitPutBackOpensItsPlaceOntoAnEmptyCanvas(justFloated: Bool) {
        let first = Split.terminal(), second = Split.terminal()
        let tab = Tab(first)
        if justFloated { tab.insert(second, beside: first.id, on: .horizontal) }
        let motion = motion(of: tab)
        if justFloated {
            _ = tab.remove(second.id)
            motion.follow(tab, in: bounds, animated: true)
            for _ in 0..<6 { _ = motion.step(1.0 / 120) }
        }
        motion.arrive(second.id, from: CGRect(x: 392, y: 232, width: 400, height: 260))
        tab.insert(second, beside: first.id, on: .horizontal)
        motion.follow(tab, in: bounds, animated: true)

        repeat {
            let shown = motion.canvases.map { $0.isClosing ? motion.uncovered($0) : $0.frame.value }
            let under = zip(motion.canvases, shown).filter { !$0.0.flies }.map(\.1)
            #expect(MotionCheck.cover(shown, in: bounds).apart <= SplitsView.spacing)
            #expect(MotionCheck.cover(under, in: bounds).overlap == 0)
        } while motion.step(1.0 / 120)
        #expect(motion.canvases.map(\.id) == [first.id, second.id])
    }

    @Test(arguments: [SplitTree.Direction.left, .right, .up, .down])
    func aSplitMovedAcrossTheAxisLeavesNoOverlap(edge: SplitTree.Direction) {
        let first = Split.terminal(), second = Split.terminal()
        let tab = Tab(first)
        tab.insert(second, beside: first.id, on: edge == .left || edge == .right ? .vertical : .horizontal)
        let motion = motion(of: tab)
        tab.move(second.id, beside: [first.id], at: edge)
        motion.follow(tab, in: bounds, animated: true)

        expectTiled(motion)
        #expect(Set(motion.canvases.map(\.id)) == [first.id, second.id])
    }

    /// A landing slab goes once it has faded, and one shown again as it lands, as another drag's would be, stays.
    @Test func aLandedSlabGoesOnceItHasFaded() async throws {
        let split = Split.terminal(), frame = CGRect(x: 0, y: 0, width: 400, height: 300)
        let motion = SplitsMotion()
        motion.showSlab(split, over: frame)
        motion.landSlab()
        #expect(motion.slab?.isLanding == true)
        #expect(await settles { motion.slab == nil })

        motion.showSlab(split, over: frame)
        motion.landSlab()
        motion.showSlab(split, over: frame.insetBy(dx: 100, dy: 100))
        try await Task.sleep(for: .seconds(SplitsMotion.slabLanding * 2))
        #expect(motion.slab?.isLanding == false)
    }

    /// A tab's motion on the window's display, once it has laid the tab out.
    private func motion(of tab: Tab) -> SplitsMotion {
        let motion = SplitsMotion()
        motion.clock.attach(to: window.contentView)
        motion.follow(tab, in: bounds, animated: true)
        return motion
    }

    /// Plays the motion out, checking that on every frame the canvases, each where it shows, cover the tab with no gap
    /// wider than a divider and no overlap, and that every divider lies along a canvas's edge.
    private func expectTiled(_ motion: SplitsMotion) {
        repeat {
            let shown = motion.canvases.map { $0.isClosing ? motion.uncovered($0) : $0.frame.value }
            let cover = MotionCheck.cover(shown, in: bounds)
            #expect(cover.apart <= SplitsView.spacing && cover.overlap == 0)
            for (divider, rect) in motion.dividers {
                let line = rect.value
                #expect(motion.canvases.contains { canvas in
                    let frame = canvas.frame.value
                    return !canvas.isClosing && (divider.axis == .horizontal
                        ? abs(frame.maxX - line.minX) < 0.01 || abs(frame.minX - line.maxX) < 0.01
                        : abs(frame.maxY - line.minY) < 0.01 || abs(frame.minY - line.maxY) < 0.01)
                })
            }
        } while motion.step(1.0 / 120)
    }
}

/// A split's handle shows once the pointer has stayed in the split, goes from the focused split once the pointer rests
/// there, and never appears under the pointer, so a click meant for the terminal can't land on one of its buttons. Its
/// grip grows into its buttons only while the pointer is on it.
@MainActor struct SplitHandleTests {
    @Test func aHandleShowsAfterAMomentInItsReachAndNeverAppearsUnderThePointer() async throws {
        let handles = Handles(), split = UUID(), other = UUID()
        handles.pointer(reaching: split, onHandle: false)
        #expect(handles.hovered == nil, "A pointer passing through a split shouldn't show its handle.")
        try await Task.sleep(for: .seconds(Handles.dwell / 2))
        handles.pointer(reaching: split, onHandle: false)
        #expect(await settles { handles.hovered == split }, "A pointer that stays in the reach should show the handle.")
        try await Task.sleep(for: .seconds(2))
        #expect(handles.hovered == split, "The handle should stay while the pointer is in its reach.")
        handles.pointer(reaching: other, onHandle: false)
        #expect(handles.hovered == nil, "Moving into another split should hide the first one's handle.")
        handles.pointer(reaching: nil, onHandle: false)
        try await Task.sleep(for: .seconds(Handles.dwell * 2))
        #expect(handles.hovered == nil, "Leaving every reach should leave no handle.")

        handles.pointer(reaching: split, onHandle: true)
        #expect(handles.hovered == nil, "A pointer that comes right onto the handle shouldn't show it at once.")
        #expect(await settles { handles.hovered == split }, "A pointer that rests on the handle's place should show it.")
        handles.hide(pressing: true)
        #expect(handles.hovered == split, "A press on the handle is a click on it, so it stays.")
        handles.hide(pressing: false)
        #expect(handles.hovered == nil, "A keystroke or a scroll should hide the handle.")
        handles.pointer(reaching: split, onHandle: false)
        #expect(handles.hovered == nil)
        #expect(await settles { handles.hovered == split }, "The handle should come back once the pointer moves.")
        handles.hide(pressing: true)
        #expect(handles.hovered == nil, "A press off the handle should hide it.")
    }

    /// A handle stays open under its menu of both kinds wherever the pointer goes, and goes with the menu unless the
    /// pointer is back on it with nothing picked, since the pointer may not move again to let it go.
    @Test func aHandleStaysUnderItsMenuOfBothKindsAndGoesWithIt() async throws {
        let handles = Handles(), split = UUID()
        func open() async -> Bool {
            handles.pointer(reaching: split, onHandle: true)
            guard await settles({ handles.hovered == split }) else { return false }
            handles.pointer(reaching: split, onHandle: true)
            handles.isShowingKinds = true
            return handles.opened == split
        }
        #expect(await open())
        handles.pointer(reaching: nil, onHandle: false)
        handles.hide(pressing: false)
        #expect(handles.opened == split, "The handle should stay open while its menu is.")
        handles.kindsClosed(picked: false, onHandle: true)
        #expect(handles.opened == split, "A menu closed with nothing picked and the pointer on the handle should keep it.")

        handles.isShowingKinds = true
        handles.kindsClosed(picked: true, onHandle: true)
        #expect(handles.hovered == nil, "Picking a kind should let the handle go.")
        #expect(await open())
        handles.kindsClosed(picked: false, onHandle: false)
        #expect(handles.hovered == nil, "A menu closed away from the handle should let it go.")
    }

    @Test func theFocusedSplitsHandleGoesOnceThePointerRestsOffIt() async throws {
        let handles = Handles(), split = UUID()
        // Moves the pointer in the split every 0.1 s, well inside the rest that hides its handle, until `condition`.
        func moves(until condition: () -> Bool) async -> Bool {
            for _ in 0..<50 {
                if condition() { return true }
                handles.pointer(reaching: split, onHandle: false, isFocused: true)
                try? await Task.sleep(for: .seconds(Handles.idle / 5))
            }
            return condition()
        }
        #expect(await moves { handles.hovered == split }, "A pointer moving in the focused split should show its handle.")
        for _ in 0..<10 {
            handles.pointer(reaching: split, onHandle: false, isFocused: true)
            try await Task.sleep(for: .seconds(Handles.idle / 5))
        }
        #expect(handles.hovered == split, "The handle should stay while the pointer keeps moving.")
        #expect(await settles { handles.hovered == nil }, "The handle should go once the pointer rests.")
        #expect(await moves { handles.hovered == split }, "The handle should come back once the pointer moves.")

        handles.pointer(reaching: split, onHandle: true, isFocused: true)
        try await Task.sleep(for: .seconds(Handles.idle * 2))
        #expect(handles.hovered == split, "A pointer resting on the handle should keep it.")
    }

    @Test func theGripGrowsAsThePointerReachesItAndShrinksAsItLeaves() async throws {
        let handles = Handles(), split = UUID()
        handles.pointer(reaching: split, onHandle: false)
        #expect(await settles { handles.hovered == split }, "The grip should show as the pointer moves in the split.")
        handles.pointer(reaching: split, onHandle: true)
        #expect(handles.opened == split, "The pointer reaching the grip should grow it at once.")
        handles.pointer(reaching: split, onHandle: false)
        #expect(handles.opened == nil, "Leaving the handle should shrink it back into the grip at once.")
        #expect(handles.hovered == split, "The grip should stay while the pointer is in the split.")
        handles.open(split)
        handles.hide(pressing: false)
        #expect(handles.opened == nil, "A hidden handle should come back as the grip.")
    }
}
