import Darwin
import Foundation
import SwiftUI
// QUICK scratch: counts each view body that runs.
@MainActor enum QuickCount {
    static var on = false
    static var passes = 0
    static var recording = false
    static var marks: [Double] = []
    static func instructions() -> Double {
        var tid: UInt64 = 0
        pthread_threadid_np(nil, &tid)
        let size = 8 + 2 * 40
        var buffer = [UInt8](repeating: 0, count: size)
        let read = buffer.withUnsafeMutableBytes { proc_pidinfo(getpid(), 34, tid, $0.baseAddress, Int32(size)) }
        guard read == size else { return 0 }
        func value(_ offset: Int) -> UInt64 { buffer.withUnsafeBytes { $0.loadUnaligned(fromByteOffset: offset, as: UInt64.self) } }
        return Double(value(8) + value(48))
    }
    static var counts: [String: Int] = [:]
    static func hit(_ name: String) { if on { counts[name, default: 0] += 1 } }
}

// QUICK scratch: experiment switches from QUICK_AB, a comma-separated list.
@MainActor enum QuickAB {
    static let flags = Set((ProcessInfo.processInfo.environment["QUICK_AB"] ?? "").split(separator: ",").map(String.init))
    static func has(_ flag: String) -> Bool { flags.contains(flag) }
    static var old: Set<UUID>?
}

/// QUICK scratch: a ZStack at the top leading corner that asks no child for its alignment.
struct QuickPile: Layout {
    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        proposal.replacingUnspecifiedDimensions()
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        for subview in subviews {
            subview.place(at: bounds.origin, anchor: .topLeading, proposal: ProposedViewSize(bounds.size))
        }
    }

    func explicitAlignment(of guide: HorizontalAlignment, in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGFloat? { nil }
    func explicitAlignment(of guide: VerticalAlignment, in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGFloat? { nil }
}

extension View {
    @ViewBuilder func quickIf<A: View>(_ flag: String, _ apply: (Self) -> A) -> some View {
        if QuickAB.has(flag) { apply(self) } else { self }
    }
}
