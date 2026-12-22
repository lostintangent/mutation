import Foundation
import SwiftUI
import Testing
import Thrush
@testable import Mutation

struct SplitTreeTests {
    let a = UUID(), b = UUID(), c = UUID(), d = UUID()
    let bounds = CGRect(x: 0, y: 0, width: 801, height: 600)

    @Test func splittingBesideASplitOnItsOwnAxisHalvesItsShare() {
        var tree = SplitTree(a)
        tree.insert(b, beside: a, on: .horizontal)
        tree.insert(c, beside: b, on: .horizontal)
        #expect(tree.root == .stack(.horizontal, [
            .init(node: .split(a), share: 0.5), .init(node: .split(b), share: 0.25), .init(node: .split(c), share: 0.25),
        ]))
        tree.insert(d, beside: a, on: .horizontal, after: false)
        #expect(tree.splits == [d, a, b, c])
    }

    @Test func splittingAcrossAStackNestsTheSplit() {
        var tree = SplitTree(a)
        tree.insert(b, beside: a, on: .horizontal)
        tree.insert(c, beside: b, on: .vertical)
        #expect(tree.root == .stack(.horizontal, [
            .init(node: .split(a), share: 0.5),
            .init(node: .stack(.vertical, [.init(node: .split(b), share: 0.5), .init(node: .split(c), share: 0.5)]),
                  share: 0.5),
        ]))
    }

    @Test func closingASplitSharesItsSpaceAndKeepsStacksAlternating() {
        var tree = SplitTree(a)
        tree.insert(b, beside: a, on: .horizontal)
        tree.insert(c, beside: b, on: .vertical)
        tree.insert(d, beside: c, on: .horizontal)
        // a | (b / (c | d)): closing b leaves c | d inside the row, which joins it.
        let removedB = tree.remove(b)
        #expect(removedB)
        #expect(tree.root == .stack(.horizontal, [
            .init(node: .split(a), share: 0.5), .init(node: .split(c), share: 0.25), .init(node: .split(d), share: 0.25),
        ]))
        let removedA = tree.remove(a)
        #expect(removedA)
        #expect(tree.root == .stack(.horizontal, [.init(node: .split(c), share: 0.5), .init(node: .split(d), share: 0.5)]))
        let removedC = tree.remove(c)
        #expect(removedC)
        #expect(tree.root == .split(d))
        let removedD = tree.remove(d)
        #expect(!removedD)
        #expect(tree.root == .split(d))
    }

    @Test func framesFallOnWholePointsAndFillTheBounds() {
        var tree = SplitTree(a)
        tree.insert(b, beside: a, on: .horizontal)
        tree.insert(c, beside: b, on: .horizontal)
        tree.insert(d, beside: c, on: .vertical)
        let frames = tree.frames(in: bounds, spacing: 1)
        #expect(frames.splits[a] == CGRect(x: 0, y: 0, width: 400, height: 600))
        #expect(frames.splits[b] == CGRect(x: 401, y: 0, width: 199, height: 600))
        #expect(frames.splits[c] == CGRect(x: 601, y: 0, width: 200, height: 300))
        #expect(frames.splits[d] == CGRect(x: 601, y: 300 + 1, width: 200, height: 299))
        #expect(frames.dividers == [
            .init(axis: .horizontal, next: b): CGRect(x: 400, y: 0, width: 1, height: 600),
            .init(axis: .horizontal, next: c): CGRect(x: 600, y: 0, width: 1, height: 600),
            .init(axis: .vertical, next: d): CGRect(x: 601, y: 300, width: 200, height: 1),
        ])
    }

    @Test func aDividerKeepsItsNameWhenSplitsOpenAndCloseAroundIt() {
        var tree = SplitTree(a)
        tree.insert(b, beside: a, on: .horizontal)
        let divider = SplitTree.Divider(axis: .horizontal, next: b)
        tree.insert(c, beside: a, on: .vertical)
        tree.insert(d, beside: b, on: .horizontal)
        #expect(tree.frames(in: bounds, spacing: 1).dividers[divider] != nil)
        tree.remove(c)
        #expect(tree.frames(in: bounds, spacing: 1).dividers[divider] != nil)
    }

    @Test func draggingADividerStopsAtTheLeastSizeOfEachSide() {
        var tree = SplitTree(a)
        tree.insert(b, beside: a, on: .horizontal)
        tree.insert(c, beside: b, on: .vertical)
        tree.insert(d, beside: c, on: .horizontal)
        let divider = SplitTree.Divider(axis: .horizontal, next: b)
        tree.move(divider, by: 100, in: bounds, spacing: 1, minimum: 50)
        #expect(tree.frames(in: bounds, spacing: 1).splits[a]?.width == 500)
        // b's side holds c | d, so it needs two splits and a divider.
        tree.move(divider, by: 1000, in: bounds, spacing: 1, minimum: 50)
        #expect(tree.frames(in: bounds, spacing: 1).splits[a]?.width == 699)
        tree.move(divider, by: -1000, in: bounds, spacing: 1, minimum: 50)
        #expect(tree.frames(in: bounds, spacing: 1).splits[a]?.width == 50)
    }

    @Test func aDividerNearAnEvenDivisionHoldsThere() {
        var tree = SplitTree(a)
        tree.insert(b, beside: a, on: .horizontal)
        let divider = SplitTree.Divider(axis: .horizontal, next: b)
        tree.move(divider, by: 100, in: bounds, spacing: 1, minimum: 50)
        #expect(!tree.halves(divider))
        let start = tree
        tree.move(divider, by: -94, in: bounds, spacing: 1, minimum: 50, snap: 8)
        #expect(tree.halves(divider))
        #expect(tree.frames(in: bounds, spacing: 1).splits[a]?.width == 400)
        tree = start
        tree.move(divider, by: -94, in: bounds, spacing: 1, minimum: 50)
        #expect(!tree.halves(divider))
        tree.move(divider, by: -50, in: bounds, spacing: 1, minimum: 50, snap: 8)
        #expect(!tree.halves(divider))
    }

    @MainActor @Test func reopeningASplitBringsBackTheTreeItClosedFromUnlessTheTabChanged() {
        let splits = [a, b, c, d].map { id in
            Split(id: id, content: .terminal(TerminalClient(url: URL(string: "ws://127.0.0.1:1")!, id: id.uuidString)))
        }
        let tab = Tab(splits[0])
        tab.insert(splits[1], beside: a, on: .horizontal)
        tab.insert(splits[2], beside: b, on: .vertical)
        let tree = tab.tree
        #expect(tab.remove(a) === splits[0])
        #expect(tab.reopen(splits[0], from: tree))
        #expect(tab.tree == tree)
        #expect(tab.focus == a)

        // Once the tab changes, the split opens beside the one that took its space.
        _ = tab.remove(a)
        tab.insert(splits[3], beside: c, on: .horizontal)
        #expect(tab.reopen(splits[0], from: tree))
        #expect(tab.tree.root == .stack(.vertical, [
            .init(node: .stack(.horizontal, [.init(node: .split(a), share: 0.5), .init(node: .split(b), share: 0.5)]),
                  share: 0.5),
            .init(node: .stack(.horizontal, [.init(node: .split(c), share: 0.5), .init(node: .split(d), share: 0.5)]),
                  share: 0.5),
        ]))

        // With that one gone too, it has nowhere to go back to.
        _ = tab.remove(a)
        _ = tab.remove(b)
        #expect(!tab.reopen(splits[0], from: tree))
        #expect(tab.splits[a] == nil)
    }

    /// A pointer within a divider's reach lights it, one just past it lights nothing, and one on the square where
    /// dividers meet lights them all.
    @MainActor @Test func aPointerLightsTheDividersItCouldDrag() throws {
        var tree = SplitTree(a)
        tree.insert(b, beside: a, on: .horizontal)
        tree.insert(c, beside: b, on: .vertical)
        let frames = tree.frames(in: bounds, spacing: 1)
        let column = try #require(frames.dividers.first { $0.key.axis == .horizontal })
        let row = try #require(frames.dividers.first { $0.key.axis == .vertical })
        let y = (row.value.maxY + bounds.maxY) / 2
        #expect(SplitsView.dividers(at: CGPoint(x: column.value.midX + 4, y: y), in: frames) == [column.key])
        #expect(SplitsView.dividers(at: CGPoint(x: column.value.midX + 6, y: y), in: frames).isEmpty)
        #expect(SplitsView.dividers(at: CGPoint(x: row.value.midX, y: row.value.midY - 4), in: frames) == [row.key])
        #expect(SplitsView.dividers(at: CGPoint(x: column.value.midX + 5, y: row.value.midY), in: frames)
            == [column.key, row.key])
    }

    /// A divider's end at the window's edge stops short, and one that meets another divider joins it.
    @Test func aDividerJoinsOnlyTheDividersItMeets() throws {
        var tree = SplitTree(a)
        tree.insert(b, beside: a, on: .horizontal)
        tree.insert(c, beside: b, on: .vertical)
        let frames = tree.frames(in: bounds, spacing: 1)
        let column = try #require(frames.dividers.keys.first { $0.axis == .horizontal })
        let row = try #require(frames.dividers.keys.first { $0.axis == .vertical })
        #expect(frames.joins(column) == (false, false))
        #expect(frames.joins(row) == (true, false))
        tree.insert(d, beside: a, on: .vertical)
        let four = tree.frames(in: bounds, spacing: 1)
        #expect(four.dividers.keys.filter { $0.axis == .vertical }.allSatisfy { four.joins($0) != (false, false) })
    }

    /// Toward an end that stops short, the line and the glass under it fade out together into the canvas, with no
    /// step where the canvas starts to fill the point between canvases.
    @MainActor @Test func aDividersEndFadesWithTheGlassUnderIt() throws {
        let length: CGFloat = 100, joins = (start: true, end: false)
        let view = ZStack {
            // The window's glass, the canvas that fills the point between canvases, and the hairline over them.
            Color(white: 0.1)
            Color(white: 0.6)
                .mask(DividerView.strength(along: 0...length, of: length, isColumn: true, joins: joins, inverted: true))
            Color(white: 1, opacity: 0.5)
                .mask(DividerView.strength(along: 0...length, of: length, isColumn: true, joins: joins))
        }
        .frame(width: 1, height: length)
        let renderer = ImageRenderer(content: view)
        renderer.scale = 1
        let image = try #require(renderer.cgImage)
        var pixels = [UInt8](repeating: 0, count: Int(length) * 4)
        let context = try #require(CGContext(data: &pixels, width: 1, height: Int(length), bitsPerComponent: 8,
                                             bytesPerRow: 4, space: CGColorSpaceCreateDeviceRGB(),
                                             bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        context.draw(image, in: CGRect(x: 0, y: 0, width: 1, height: length))
        let rows = (0..<Int(length)).map { Int(pixels[$0 * 4]) }
        // The line at full strength over the glass, and only canvas past the end.
        #expect(abs(rows[0] - rows[30]) <= 2)
        #expect(abs(rows[0] - rows[Int(length) - 1]) > 8)
        #expect(zip(rows, rows.dropFirst()).allSatisfy { abs($0 - $1) <= 4 }, "\(rows)")
    }

    @Test func eveningAStackGivesEachPartTheSameShare() {
        var tree = SplitTree(a)
        tree.insert(b, beside: a, on: .horizontal)
        tree.insert(c, beside: b, on: .horizontal)
        tree.even(.init(axis: .horizontal, next: c))
        #expect(tree.root == .stack(.horizontal, [a, b, c].map { .init(node: .split($0), share: 1.0 / 3) }))
    }

    @Test func movingASplitClosesItWhereItWasAndOpensItOnTheTargetsEdge() {
        var tree = SplitTree(a)
        tree.insert(b, beside: a, on: .horizontal)
        tree.insert(c, beside: b, on: .horizontal)
        tree.move(a, beside: [c], at: .up)
        #expect(tree.root == .stack(.horizontal, [
            .init(node: .split(b), share: 0.5),
            .init(node: .stack(.vertical, [.init(node: .split(a), share: 0.5), .init(node: .split(c), share: 0.5)]),
                  share: 0.5),
        ]))
        tree.move(a, beside: [b], at: .left)
        #expect(tree.splits == [a, b, c])
        tree.move(a, beside: [a], at: .right)
        #expect(tree.splits == [a, b, c])
    }

    /// d over a beside b over c: moving a below the group it leaves puts it below b over c, though they then join d's
    /// stack, and d keeps its half.
    @Test func aSplitMovedBesideItsOwnGroupLandsBesideWhatIsLeftOfIt() {
        var tree = SplitTree(d)
        tree.insert(a, beside: d, on: .vertical)
        tree.insert(b, beside: a, on: .horizontal)
        tree.insert(c, beside: b, on: .vertical)
        tree.move(a, beside: [a, b, c], at: .down)
        #expect(tree.root == .stack(.vertical, [
            .init(node: .split(d), share: 0.5), .init(node: .split(b), share: 0.125),
            .init(node: .split(c), share: 0.125), .init(node: .split(a), share: 0.25),
        ]))
        tree.move(d, beside: [b, c], at: .right)
        #expect(tree.root == .stack(.vertical, [
            .init(node: .stack(.horizontal, [
                .init(node: .stack(.vertical, [.init(node: .split(b), share: 0.5), .init(node: .split(c), share: 0.5)]),
                      share: 0.5),
                .init(node: .split(d), share: 0.5),
            ]), share: 0.5),
            .init(node: .split(a), share: 0.5),
        ]))
    }

    /// Another tab's splits land on an edge arranged as they were, in half the split's space, and a row of them
    /// dropped beside a split in a row joins that row.
    @Test func anotherTabsSplitsLandOnAnEdgeArrangedAsTheyWere() {
        var other = SplitTree(c)
        other.insert(d, beside: c, on: .horizontal)
        var tree = SplitTree(a)
        tree.insert(b, beside: a, on: .horizontal)
        var row = tree
        row.move(other, beside: [b], at: .right)
        #expect(row.root == .stack(.horizontal, [
            .init(node: .split(a), share: 0.5), .init(node: .split(b), share: 0.25),
            .init(node: .split(c), share: 0.125), .init(node: .split(d), share: 0.125),
        ]))
        tree.move(other, beside: [b], at: .down)
        #expect(tree.root == .stack(.horizontal, [
            .init(node: .split(a), share: 0.5),
            .init(node: .stack(.vertical, [.init(node: .split(b), share: 0.5), .init(node: other.root, share: 0.5)]),
                  share: 0.5),
        ]))
    }

    /// A level's group by its splits' names, and its edge.
    private func named(_ level: (group: Set<UUID>, edge: SplitTree.Direction)) -> String {
        let names = [a: "a", b: "b", c: "c", d: "d"]
        return "\(level.group.map { names[$0] ?? "?" }.sorted().joined()) \(level.edge)"
    }

    @Test func aDropTakesTheLevelWhosePartOfAnEdgesThirdHoldsItAndNoneInTheMiddle() {
        // a | b, each 300 points square.
        var tree = SplitTree(a)
        tree.insert(b, beside: a, on: .horizontal)
        let tiles = tree.frames(in: CGRect(x: 0, y: 0, width: 600, height: 300), spacing: 0).splits
        func level(_ x: CGFloat, _ y: CGFloat) -> String? { tree.level(at: CGPoint(x: x, y: y), in: tiles).map(named) }
        #expect(level(20, 150) == "a left")
        #expect(level(280, 150) == "a right")
        #expect(level(150, 150) == nil)
        // The top third holds the whole row nearer the line and half of a further in.
        #expect(level(150, 20) == "ab up")
        #expect(level(150, 70) == "a up")
        // In a corner the row's part runs on past a's leading third, and between splits the nearer edge wins.
        #expect(level(30, 20) == "ab up")
        #expect(level(20, 60) == "a left")
        #expect(level(450, 280) == "ab down")
        #expect(level(700, 10) == nil)
    }

    /// A split's levels are the stacks along its edge's line, each running further along it, and a stack across the
    /// line, on the split's own axis, adds none.
    @Test func aStackAcrossTheLineAddsNoLevel() {
        // a | (b / c)
        var tree = SplitTree(a)
        tree.insert(b, beside: a, on: .horizontal)
        tree.insert(c, beside: b, on: .vertical)
        #expect(tree.levels(of: c, at: .right) == [[c], [b, c]])
        #expect(tree.levels(of: c, at: .down) == [[c], [a, b, c]])
        #expect(tree.levels(of: c, at: .up) == [[c]])
        #expect(tree.levels(of: a, at: .right) == [[a]])
        #expect(tree.levels(of: a, at: .left) == [[a]])
        #expect(tree.levels(of: a, at: .up) == [[a], [a, b, c]])
    }

    /// The build over the server over a shell: each split's trailing third takes half the split nearer its middle
    /// and puts a drop beside the whole stack nearer the window's edge, in one slab from the top of the edge to the
    /// bottom.
    @MainActor @Test func aStackOfThreeTakesHalfASplitOrHalfTheWholeTabFromTheSameEdge() {
        var tree = SplitTree(a)
        tree.insert(b, beside: a, on: .vertical)
        tree.insert(c, beside: b, on: .vertical)
        tree.even(.init(axis: .vertical, next: b))
        #expect(tree.levels(of: b, at: .right) == [[b], [a, b, c]])
        #expect(tree.levels(of: b, at: .up) == [[b]])
        let bounds = CGRect(x: 0, y: 0, width: 900, height: 700)
        let e = UUID()
        func drop(_ item: UUID, _ x: CGFloat, _ y: CGFloat) -> (level: String, frame: CGRect)? {
            SplitsView.drop(for: SplitTree(item), at: CGPoint(x: x, y: y), in: tree, bounds: bounds)
                .map { (named(($0.group, $0.edge)), $0.frame) }
        }
        // The server's trailing third is 300 points deep, half for each level.
        #expect(drop(e, 700, 350)?.level == "b right")
        #expect(drop(e, 700, 350)?.frame == CGRect(x: 451, y: 234, width: 449, height: 232))
        #expect(drop(e, 850, 350)?.level == "abc right")
        let half = CGRect(x: 451, y: StripMotion.height, width: 449, height: 700 - StripMotion.height)
        #expect(drop(e, 850, 350)?.frame == half)
        // The stack's part runs straight past the server's top third and on up the build's edge.
        #expect(drop(e, 850, 250)?.frame == half)
        #expect(drop(e, 850, 100)?.frame == half)
        // The shell itself lands at full height beside the build over the server.
        #expect(drop(c, 850, 350)?.frame == half)

        var landed = tree
        landed.move(SplitTree(e), beside: [a, b, c], at: .right)
        #expect(landed.root == .stack(.horizontal, [.init(node: tree.root, share: 0.5), .init(node: .split(e), share: 0.5)]))
        landed = tree
        landed.move(c, beside: [a, b, c], at: .right)
        #expect(landed.root == .stack(.horizontal, [
            .init(node: .stack(.vertical, [.init(node: .split(a), share: 0.5), .init(node: .split(b), share: 0.5)]),
                  share: 0.5),
            .init(node: .split(c), share: 0.5),
        ]))
    }

    /// Vim beside the build over the server over a shell: the divider between them puts a drop on the stack's side
    /// beside the whole stack, between Vim and it, or in half the server, and on Vim's side in half of Vim.
    @Test func anInnerDividerTakesTheStackBesideItOrHalfTheSplit() {
        let vim = UUID()
        var tree = SplitTree(vim)
        tree.insert(a, beside: vim, on: .horizontal)
        tree.insert(b, beside: a, on: .vertical)
        tree.insert(c, beside: b, on: .vertical)
        let tiles = tree.frames(in: CGRect(x: 0, y: 0, width: 900, height: 700), spacing: 0).splits
        func level(_ x: CGFloat, _ y: CGFloat) -> (group: Set<UUID>, edge: SplitTree.Direction)? {
            tree.level(at: CGPoint(x: x, y: y), in: tiles)
        }
        #expect(level(470, 437).map(named) == "abc left")
        #expect(level(560, 437).map(named) == "b left")
        #expect(level(430, 437)?.group == [vim])

        let e = UUID()
        var landed = tree
        landed.move(SplitTree(e), beside: [a, b, c], at: .left)
        guard case .stack(.horizontal, let parts) = tree.root else {
            Issue.record("\(tree.root)")
            return
        }
        #expect(landed.root == .stack(.horizontal, [
            .init(node: .split(vim), share: 0.5), .init(node: .split(e), share: 0.25),
            .init(node: parts[1].node, share: 0.25),
        ]))
        landed = tree
        landed.move(SplitTree(e), beside: [b], at: .left)
        #expect(landed.root == .stack(.horizontal, [
            .init(node: .split(vim), share: 0.5),
            .init(node: .stack(.vertical, [
                .init(node: .split(a), share: 0.5),
                .init(node: .stack(.horizontal, [.init(node: .split(e), share: 0.5), .init(node: .split(b), share: 0.5)]),
                      share: 0.25),
                .init(node: .split(c), share: 0.25),
            ]), share: 0.5),
        ]))
    }

    @MainActor @Test func aDropTakesALevelOnlyWhereItRearrangesTheSplitsAndShrinksNoneBelowTheLeast() {
        // a | b | c | d, each column 225 points wide.
        var tree = SplitTree(a)
        tree.insert(b, beside: a, on: .horizontal)
        tree.insert(c, beside: b, on: .horizontal)
        tree.insert(d, beside: c, on: .horizontal)
        tree.even(.init(axis: .horizontal, next: b))
        var bounds = CGRect(x: 0, y: 0, width: 903, height: 600)
        func level(_ item: SplitTree, _ x: CGFloat, _ y: CGFloat) -> String? {
            SplitsView.drop(for: item, at: CGPoint(x: x, y: y), in: tree, bounds: bounds).map { named(($0.group, $0.edge)) }
        }
        func level(_ id: UUID, _ x: CGFloat, _ y: CGFloat) -> String? { level(SplitTree(id), x, y) }
        #expect(level(a, 100, 300) == nil)
        #expect(level(a, 340, 300) == nil)
        // Either side of a and b's divider leaves them as they are.
        #expect(level(b, 200, 300) == nil)
        #expect(level(a, 240, 300) == nil)
        #expect(level(a, 340, 120) == "abcd up")
        #expect(level(a, 340, 200) == "b up")
        #expect(level(a, 790, 570) == "abcd down")
        #expect(level(a, 790, 480) == "d down")
        // Halving d would leave it and a 150 points wide.
        #expect(level(a, 880, 300) == nil)
        // Another tab's split can take b's lower half, but its row of two would be two columns 112 points wide there,
        // though not beside the whole row.
        let (e, f) = (UUID(), UUID())
        var row = SplitTree(e)
        row.insert(f, beside: e, on: .horizontal)
        #expect(level(e, 340, 480) == "b down")
        #expect(level(row, 340, 480) == nil)
        #expect(level(row, 340, 570) == "abcd down")

        // a / (b | c), where a is already shorter than four rows below the strip.
        tree = SplitTree(a)
        tree.insert(b, beside: a, on: .vertical)
        tree.insert(c, beside: b, on: .horizontal)
        bounds = CGRect(x: 0, y: 0, width: 901, height: 220)
        #expect(level(c, 30, 165) == "abc left")
        #expect(level(c, 100, 165) == "b left")
        // Above b, c and b would each be a quarter of the height.
        #expect(level(c, 225, 120) == nil)
    }

    @Test func dividersMeetWhereOneEndsAtAnotherAndFourSplitsMeetAtOneCorner() {
        // a | (b / c): the row's divider ends at the column's.
        var tree = SplitTree(a)
        tree.insert(b, beside: a, on: .horizontal)
        tree.insert(c, beside: b, on: .vertical)
        let bounds = CGRect(x: 0, y: 0, width: 901, height: 601)
        let column = SplitTree.Divider(axis: .horizontal, next: b), row = SplitTree.Divider(axis: .vertical, next: c)
        #expect(tree.frames(in: bounds, spacing: 1).corners == [.init(across: column, ending: [row]): CGPoint(x: 450.5, y: 300.5)])
        // (a | b) / (c | d): both columns' dividers end at the row's from either side, so one corner moves all three.
        tree = SplitTree(a)
        tree.insert(c, beside: a, on: .vertical)
        tree.insert(b, beside: a, on: .horizontal)
        tree.insert(d, beside: c, on: .horizontal)
        let corners = tree.frames(in: bounds, spacing: 1).corners
        #expect(corners.count == 1)
        #expect(corners.values.first == CGPoint(x: 450.5, y: 300.5))
        #expect(Set(corners.keys.first?.dividers ?? []) == [
            .init(axis: .vertical, next: c), .init(axis: .horizontal, next: b), .init(axis: .horizontal, next: d),
        ])
    }

    @Test func aDragWhereDividersMeetMovesEachAlongItsOwnAxisAndHoldsEachOnItsOwn() {
        var tree = SplitTree(a)
        tree.insert(b, beside: a, on: .horizontal)
        tree.insert(c, beside: b, on: .vertical)
        let bounds = CGRect(x: 0, y: 0, width: 901, height: 601)
        let column = SplitTree.Divider(axis: .horizontal, next: b), row = SplitTree.Divider(axis: .vertical, next: c)
        func minimum(_ axis: SplitTree.Axis) -> CGFloat { axis == .horizontal ? 100 : 50 }
        tree.move([column, row], by: CGSize(width: 100, height: -100), in: bounds, spacing: 1, minimum: minimum)
        #expect(tree.frames(in: bounds, spacing: 1).splits[a]?.width == 550)
        #expect(tree.frames(in: bounds, spacing: 1).splits[b]?.height == 200)
        // The column lands 4 points from halving and holds there, while the row lands 20 past and doesn't.
        let start = tree
        tree.move([column, row], by: CGSize(width: -96, height: 120), in: bounds, spacing: 1, minimum: minimum, snap: 8)
        #expect(tree.halves(column))
        #expect(!tree.halves(row))
        #expect(tree.frames(in: bounds, spacing: 1).splits[b]?.height == 320)
        tree = start
        tree.move([column, row], by: CGSize(width: -1000, height: -1000), in: bounds, spacing: 1, minimum: minimum)
        #expect(tree.frames(in: bounds, spacing: 1).splits[a]?.width == 100)
        #expect(tree.frames(in: bounds, spacing: 1).splits[b]?.height == 50)
    }

    @Test func theSplitsAlongTheTopKeepTheirFloorBelowWhatCoversThem() {
        var tree = SplitTree(a)
        tree.insert(c, beside: a, on: .vertical)
        tree.insert(b, beside: a, on: .horizontal)
        let row = SplitTree.Divider(axis: .vertical, next: c)
        tree.move(row, by: -1000, in: bounds, spacing: 1, minimum: 50, covered: 52)
        #expect(tree.frames(in: bounds, spacing: 1).splits[a]?.height == 102)
        #expect(tree.frames(in: bounds, spacing: 1).splits[b]?.height == 102)
        tree.move(row, by: 1000, in: bounds, spacing: 1, minimum: 50, covered: 52)
        #expect(tree.frames(in: bounds, spacing: 1).splits[c]?.height == 50)
    }

    @Test func focusMovesToTheNearestSplitItOverlapsMost() {
        // a | (b / (c | d))
        var tree = SplitTree(a)
        tree.insert(b, beside: a, on: .horizontal)
        tree.insert(c, beside: b, on: .vertical)
        tree.insert(d, beside: c, on: .horizontal)
        #expect(tree.neighbor(of: a, toward: .right) == b)
        #expect(tree.neighbor(of: a, toward: .left) == nil)
        #expect(tree.neighbor(of: d, toward: .left) == c)
        #expect(tree.neighbor(of: c, toward: .left) == a)
        #expect(tree.neighbor(of: d, toward: .up) == b)
        #expect(tree.neighbor(of: b, toward: .down) == c)
    }

    @Test func aTreeSavesAsItsStacksAndSplitsWithEachPartsShareBesideIt() throws {
        let tree = SplitTree(root: .stack(.horizontal, [
            .init(node: .split(a), share: 0.6),
            .init(node: .stack(.vertical, [.init(node: .split(b), share: 0.5), .init(node: .split(c), share: 0.5)]),
                  share: 0.4),
        ]))
        let encoder = JSONEncoder()
        encoder.outputFormatting = .sortedKeys
        let json = try encoder.encode(tree)
        #expect(String(decoding: json, as: UTF8.self) == """
            {"horizontal":[{"share":0.6,"split":"\(a)"},\
            {"share":0.4,"vertical":[{"share":0.5,"split":"\(b)"},{"share":0.5,"split":"\(c)"}]}]}
            """)
        #expect(try JSONDecoder().decode(SplitTree.self, from: json) == tree)
    }

    @Test func anArrowMovesTheDividerOnTheSideItFacesOrElseTheFarOne() {
        // a | (b / (c | d))
        var tree = SplitTree(a)
        tree.insert(b, beside: a, on: .horizontal)
        tree.insert(c, beside: b, on: .vertical)
        tree.insert(d, beside: c, on: .horizontal)
        let column = SplitTree.Divider(axis: .horizontal, next: b), row = SplitTree.Divider(axis: .vertical, next: c)
        #expect(tree.divider(of: a, toward: .right) == column)
        #expect(tree.divider(of: a, toward: .left) == column)
        #expect(tree.divider(of: a, toward: .up) == nil)
        #expect(tree.divider(of: c, toward: .left) == column)
        #expect(tree.divider(of: c, toward: .right) == SplitTree.Divider(axis: .horizontal, next: d))
        #expect(tree.divider(of: d, toward: .right) == SplitTree.Divider(axis: .horizontal, next: d))
        #expect(tree.divider(of: d, toward: .up) == row)
        #expect(tree.divider(of: b, toward: .up) == row)
    }

    @MainActor @Test func aDividerReadsTheFirstSplitOnEachSide() {
        // a | (b / (c | d)), where the column's middle falls on the gap between b and c | d.
        var tree = SplitTree(a)
        tree.insert(b, beside: a, on: .horizontal)
        tree.insert(c, beside: b, on: .vertical)
        tree.insert(d, beside: c, on: .horizontal)
        let frames = tree.frames(in: bounds, spacing: SplitsView.spacing)
        let column = SplitTree.Divider(axis: .horizontal, next: b), row = SplitTree.Divider(axis: .vertical, next: c)
        #expect(frames.split(beside: column, toward: .left) == a)
        #expect(frames.split(beside: column, toward: .right) == b)
        #expect(frames.split(beside: row, toward: .up) == b)
        #expect(frames.split(beside: row, toward: .down) == c)
    }

    /// Thrush's own view, at a split's least size, measures the grid the design promises on any screen.
    @MainActor @Test(.timeLimit(.minutes(1)), arguments: [1.0, 2]) func theLeastSplitHoldsTwentyColumnsAndFourRows(scale: CGFloat) async {
        final class Screen: NSWindow {
            var scale: CGFloat = 1
            override var backingScaleFactor: CGFloat { scale }
        }
        struct Ended: PTY {
            func read() async throws -> Data? { nil }
            func write(_ bytes: Data) async throws {}
            func resize(to size: Terminal.Size) async throws {}
            func close() async {}
        }
        let (sizes, measured) = AsyncStream.makeStream(of: Terminal.Size.self)
        let client = TerminalClient { size in
            measured.yield(size)
            return Ended()
        }
        let window = Screen(contentRect: CGRect(x: 0, y: 0, width: SplitsView.minimum(on: .horizontal),
                                                height: SplitsView.minimum(on: .vertical)),
                            styleMask: .borderless, backing: .buffered, defer: false)
        window.scale = scale
        window.contentView = NSHostingView(rootView: TerminalView(client))
        window.layoutIfNeeded()
        var opened = sizes.makeAsyncIterator()
        let size = await opened.next()
        #expect(size?.columns == 20 && size?.rows == 4)
    }

    @MainActor @Test func aKeyboardStepMovesADividerOneColumnOfTheSplitUntilItsLeastSize() {
        var tree = SplitTree(a)
        tree.insert(b, beside: a, on: .horizontal)
        let divider = SplitTree.Divider(axis: .horizontal, next: b), cell = CGSize(width: 8, height: 17)
        func columns() -> Int? {
            tree.frames(in: bounds, spacing: SplitsView.spacing).splits[a]
                .map { SplitsView.cells(in: $0, on: .horizontal, cell: cell) }
        }
        func step(_ direction: SplitTree.Direction) -> CGFloat? {
            guard let distance = SplitsView.step(divider, toward: direction, resizing: a, cell: cell, in: tree,
                                                 bounds: bounds) else { return nil }
            tree.move(divider, by: distance, in: bounds, spacing: SplitsView.spacing,
                      minimum: SplitsView.minimum(on: .horizontal), covered: StripMotion.height)
            return distance
        }
        // a is 400 points wide, so its 47 columns fill it to the edge of a 48th.
        #expect(columns() == 47)
        #expect(step(.right) == 8)
        #expect(columns() == 48)
        #expect(step(.left) == -1)
        #expect(columns() == 47)
        #expect(step(.left) == -8)
        #expect(columns() == 46)
        tree.move(divider, by: -1000, in: bounds, spacing: SplitsView.spacing,
                  minimum: SplitsView.minimum(on: .horizontal), covered: StripMotion.height)
        #expect(step(.left) == nil)
        #expect(step(.right) != nil)
    }
}
