import SwiftUI

extension View {
    /// A symbol that wears another, `badge`, as a split button wears the other kind's and the gear a cup: `offset` from
    /// its middle, over its bottom trailing corner, and cut out of it by a ring. The badge comes in with the system's
    /// Appear and goes with Disappear, or cross-fades with Reduce Motion.
    func wearing(_ badge: String?, size: CGFloat = 7.5, offset: CGSize, ring: CGFloat) -> some View {
        let cut = badge == nil ? 0 : size + 2 * ring
        return mask { Rectangle().subtracting(Circle().size(width: cut, height: cut, anchor: .center).offset(offset)) }
            .overlay {
                if let badge {
                    Image(systemName: badge)
                        .font(.system(size: size, weight: .semibold))
                        .offset(offset)
                        .transition(Motion.reducesMotion ? .opacity : .init(.symbolEffect(.appear)))
                }
            }
            .animation(Motion.reducesMotion ? .easeInOut(duration: 0.12) : .default, value: badge)
    }
}
