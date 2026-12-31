import SwiftUI
import WebKit

/// A page with the swipe back and forward and the find bar, and over it the glass canvas until its first page shows,
/// which then fades out, or while its local server isn't up yet, which tries again until it answers, or after another
/// failure, with its reason and Try Again.
struct PageView: View {
    @Bindable var page: Page
    /// How far the strip reaches down over the page, which is nothing unless the page's split is at the window's top.
    @State private var strip: CGFloat = 0

    var body: some View {
        Canvas(page: page, strip: strip)
            .onGeometryChange(for: CGFloat.self) { [height = StripMotion.height] in
                max(0, height - $0.frame(in: .global).minY)
            } action: {
                strip = $0
            }
            .overlay {
                if let problem = page.problem {
                    notice(for: problem)
                } else if page.isEmpty {
                    EmptyCanvas()
                }
            }
            .animation(.easeOut(duration: 0.15), value: page.problem)
            .animation(.easeOut(duration: 0.15), value: page.isEmpty)
            .task(id: page.problem == .waiting ? page.address : nil) {
                var tries = 0
                while page.problem == .waiting {
                    do { try await Task.sleep(for: Page.delay(afterTries: tries)) } catch { return }
                    if page.problem == .waiting, !page.isLoading { page.retry() }
                    tries += 1
                }
            }
    }

    /// The spinner while the page's local server isn't up yet, or the failure's reason with Try Again. Either way it's
    /// the one notice, so a failure after a wait changes what it says without fading the canvas.
    private func notice(for problem: Page.Problem) -> Notice {
        guard case .failed(let reason) = problem else { return Notice(title: "Waiting for \(page.address.site)") }
        let host = page.address.host(percentEncoded: false) ?? page.address.absoluteString
        return Notice(symbol: "exclamationmark.triangle", title: "Can\u{2019}t open \(host)", reason: reason,
                      action: ("Try Again", { page.load(page.address) }))
    }

    /// The web view in a view that holds the find bar below the strip. The page runs up under the strip, and its content
    /// starts below the strip and the bar while it shows, then scrolls up under them.
    private struct Canvas: NSViewRepresentable {
        let page: Page
        let strip: CGFloat

        func makeNSView(context: Context) -> Container { Container(page: page) }

        static func dismantleNSView(_ container: Container, coordinator: ()) { container.leave() }

        func updateNSView(_ container: Container, context: Context) {
            container.strip = strip
        }
    }

    final class Container: NSView, @preconcurrency NSTextFinderBarContainer {
        private let page: Page
        var strip: CGFloat = 0 { didSet { if strip != oldValue { needsLayout = true } } }
        var findBarView: NSView? {
            didSet {
                oldValue?.removeFromSuperview()
                if isFindBarVisible, let findBarView { addSubview(findBarView) }
                needsLayout = true
            }
        }
        var isFindBarVisible = false {
            didSet {
                guard isFindBarVisible != oldValue else { return }
                if let findBarView { if isFindBarVisible { addSubview(findBarView) } else { findBarView.removeFromSuperview() } }
                needsLayout = true
            }
        }

        init(page: Page) {
            self.page = page
            super.init(frame: .zero)
            addSubview(page.view)
            page.finder.findBarContainer = self
        }

        required init?(coder: NSCoder) { nil }

        override var isFlipped: Bool { true }

        func findBarViewDidChangeHeight() { needsLayout = true }

        /// Lets go of the page's find bar as the view goes, since the finder holds its container without retaining it.
        func leave() {
            guard page.finder.findBarContainer === self else { return }
            page.finder.performAction(.hideFindInterface)
            page.finder.findBarContainer = nil
        }

        isolated deinit { leave() }

        func contentView() -> NSView? { page.view }

        override func layout() {
            super.layout()
            var top = strip
            if isFindBarVisible, let findBarView {
                findBarView.frame = CGRect(x: 0, y: strip, width: bounds.width, height: findBarView.frame.height)
                top = findBarView.frame.maxY
            }
            page.view.frame = bounds
            if page.view.obscuredContentInsets.top != top {
                page.view.obscuredContentInsets = NSEdgeInsets(top: top, left: 0, bottom: 0, right: 0)
            }
        }
    }
}
