import SwiftUI
import Thrush

/// What a canvas with nothing in it shows: the theme's background, as an empty terminal draws it. One that covers
/// something draws the window's material under it too. It reads the settings itself, since a view holding them
/// differs from its last one each time its parent runs, and ``SplitsView`` would then run its body for every hidden
/// tab. For the same reason it compares by what it's asked to draw, and the settings update it themselves.
struct EmptyCanvas: View, Equatable {
    var isFocused = false
    var covers = true
    private var settings = TerminalSettings()

    nonisolated static func == (a: Self, b: Self) -> Bool { a.isFocused == b.isFocused && a.covers == b.covers }

    var body: some View {
        let theme = settings.theme(focused: isFocused)
        let background = Color(theme.palette.background)
            .animation(.easeInOut(duration: 0.15)) { $0.opacity(theme.backgroundOpacity) }
        if covers {
            // The canvas fades as one, so the material doesn't show through the background partway.
            ZStack {
                WindowMaterial()
                background
            }
            .compositingGroup()
        } else {
            background
        }
    }
}

/// What a split shows on an empty canvas while it can't show its terminal or page: the system's spinner while it
/// waits, or a symbol once it has failed, then its title, the reason and what a person can do. Nothing in it is
/// colored, since a split that waits or fails isn't an alarm.
struct Notice: View {
    /// The symbol a failure shows, or nil for the spinner while the split waits.
    var symbol: String?
    let title: String
    var reason: String?
    var action: (title: String, perform: () -> Void)?

    var body: some View {
        ZStack {
            EmptyCanvas()
            VStack(spacing: 0) {
                if let symbol {
                    Image(systemName: symbol)
                        .font(.system(size: 28))
                        .foregroundStyle(.secondary)
                    Text(title)
                        .font(.system(size: 15, weight: .semibold))
                        .padding(.top, 10)
                } else {
                    ProgressView().controlSize(.small)
                    // The secondary label color reads under 4.5:1 on a light canvas, so the waiting line and the
                    // reason take the label color at 72%, as the tabs' titles do.
                    Text(title)
                        .foregroundStyle(Color(nsColor: .labelColor).opacity(0.72))
                        .padding(.top, 12)
                }
                if let reason {
                    Text(reason)
                        .foregroundStyle(Color(nsColor: .labelColor).opacity(0.72))
                        .frame(maxWidth: 360)
                        .padding(.top, 4)
                }
                if let action {
                    Button(action.title, action: action.perform)
                        .buttonStyle(.glass)
                        .padding(.top, 14)
                }
            }
            .multilineTextAlignment(.center)
            .padding(.horizontal, 16)
        }
        .font(.system(size: 13))
    }
}
