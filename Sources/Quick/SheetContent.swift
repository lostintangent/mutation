import AppKit
import SwiftUI
import Thrush

/// The sheet's terminal on the window's material, drawn as every terminal in the app is, over a bottom edge that
/// resizes the sheet.
struct SheetContent: View {
    private let quick = QuickTerminal.shared
    private var settings = TerminalSettings()

    var body: some View {
        ZStack(alignment: .bottom) {
            WindowMaterial()
            if let split = Workspace.shared.quick, let client = split.client {
                TerminalView(client, isActive: !quick.isAway, settings: settings, zoom: split.zoom) {
                    quick.sheet
                }
                    .id(split.id)
                    .environment(\.openURL, OpenURLAction { quick.open($0) })
                    .onChange(of: split.hasEnded, initial: true) { _, ended in
                        if ended { quick.ended(split) }
                    }
            }
            Color.clear
                .frame(maxWidth: .infinity, maxHeight: 6)
                .contentShape(Rectangle())
                .pointerStyle(.frameResize(position: .bottom))
                // The sheet grows under the pointer as it drags, so the drag reads where each of its events
                // happened on the screens. A busy app can handle the press after the pointer has moved on, and the
                // edge would trail the pointer for the rest of the drag.
                .gesture(DragGesture(minimumDistance: 0)
                    .onChanged { _ in quick.resize(to: pointer, ended: false) }
                    .onEnded { _ in quick.resize(to: pointer, ended: true) })
        }
        .ignoresSafeArea()
    }

    /// How far down the screens the event the drag is handling happened.
    private var pointer: CGFloat {
        NSApp.currentEvent?.cgEvent?.location.y ?? (NSScreen.screens.first?.frame.maxY ?? 0) - NSEvent.mouseLocation.y
    }
}
