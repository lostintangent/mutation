import SwiftUI

/// The panel over the window: 520 pt wide, its top 96 pt below the window's, growing with the notes to the window's
/// height less 144 pt. It grows from 96% as it fades in, only fades with Reduce Motion, and only fades out.
struct ReleaseNotesView: View {
    let notes: ReleaseNotes
    let centered: Bool
    @State private var panel = CGRect.zero
    @Environment(\.accessibilityReduceMotion) private var reducesMotion

    var body: some View {
        GeometryReader { proxy in
            Content(notes: notes)
                .frame(width: min(520, proxy.size.width - 48))
                .onGeometryChange(for: CGRect.self) { $0.frame(in: .named(Self.space)) } action: { panel = $0 }
                .scaleEffect(notes.isOpen && !reducesMotion ? 0.96 + 0.04 * notes.appearance.value : 1)
                .opacity(notes.appearance.value)
                .padding(.top, centered ? 72 : 96)
                .padding(.bottom, centered ? 72 : 48)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: centered ? .center : .top)
        }
        .coordinateSpace(.named(Self.space))
        .contentShape(Rectangle())
        .onTapGesture(coordinateSpace: .named(Self.space)) { point in
            if !panel.contains(point) { notes.close() }
        }
        .ignoresSafeArea()
    }

    private nonisolated static let space = "ReleaseNotes"
}

/// The glass: the header, the notes, which scroll between it and the buttons once they're taller than the room the panel
/// has, and the buttons.
private struct Content: View {
    let notes: ReleaseNotes
    @State private var position = ScrollPosition(edge: .top)
    /// Where the notes have scrolled to, how tall they are, and the room that shows them.
    @State private var scroll = (offset: CGFloat(0), height: CGFloat(0), room: CGFloat(0))
    @FocusState private var focused: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Header(notes: notes)
            FittingScroll {
                ScrollView {
                    NotesView(notes: notes)
                        .padding(.horizontal, 24)
                        .padding(.vertical, 4)
                }
                .scrollPosition($position)
                .onScrollGeometryChange(for: [CGFloat].self) {
                    [$0.contentOffset.y, $0.contentSize.height, $0.containerSize.height]
                } action: { _, sizes in
                    scroll = (sizes[0], sizes[1], sizes[2])
                }
                .scrollEdgeEffectStyle(.soft, for: .vertical)
                .scrollIndicatorsFlash(onAppear: true)
                // A SwiftUI scroll view with the keyboard doesn't scroll for its keys, as an AppKit one does, so the
                // notes scroll for them here.
                .focusable()
                .focusEffectDisabled()
                .focused($focused)
                .onKeyPress(keys: [.upArrow, .downArrow, .pageUp, .pageDown, .space, .home, .end]) { press in
                    scroll(for: press)
                    return .handled
                }
            }
            HStack(spacing: 8) {
                Spacer()
                if case .update = notes.subject {
                    Button("Later") { notes.close() }
                        .buttonStyle(.glass)
                    Button {
                        Updater.shared.restart()
                    } label: {
                        // While Restart waits for the download, a spinner takes its title's place at its width.
                        Text("Restart")
                            .opacity(Updater.shared.restarting ? 0 : 1)
                            .overlay { if Updater.shared.restarting { ProgressView().controlSize(.small) } }
                    }
                    .buttonStyle(.glassProminent)
                    .keyboardShortcut(.defaultAction)
                } else {
                    Button("Done") { notes.close() }
                        .buttonStyle(.glassProminent)
                        .keyboardShortcut(.defaultAction)
                }
            }
            .controlSize(.large)
            .padding(.horizontal, 24)
            // The buttons' 28 pt and the room around them.
            .frame(height: 64)
        }
        .surface(RoundedRectangle(cornerRadius: 14, style: .continuous))
        .shadow(color: .black.opacity(0.2), radius: 24, y: 10)
        .environment(\.openURL, OpenURLAction { url in
            notes.open(url)
            return .handled
        })
        .onAppear { focused = true }
        .accessibilityElement(children: .contain)
        .accessibilityLabel(notes.title)
        .accessibilityAddTraits(.isModal)
    }

    /// Scrolls the notes by a line for an arrow, by the room less a line for Space and Page Up and Down, or to an end.
    private func scroll(for press: KeyPress) {
        let line: CGFloat = 40, page = max(scroll.room - line, line), bottom = max(scroll.height - scroll.room, 0)
        let target: CGFloat = switch press.key {
        case .upArrow: scroll.offset - line
        case .downArrow: scroll.offset + line
        case .pageUp: scroll.offset - page
        case .space: scroll.offset + (press.modifiers.contains(.shift) ? -page : page)
        case .home: 0
        case .end: bottom
        default: scroll.offset + page
        }
        withAnimation(.easeOut(duration: 0.15)) { position.scrollTo(y: min(max(target, 0), bottom)) }
    }
}

/// A scroll view as tall as its content, up to the height it's offered, measured in the pass that lays out the panel, so
/// the panel's first frame is its full height.
private struct FittingScroll: Layout {
    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let content = subviews[0].sizeThatFits(ProposedViewSize(width: proposal.width, height: nil))
        return CGSize(width: proposal.width ?? content.width, height: min(content.height, proposal.height ?? .infinity))
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        subviews[0].place(at: bounds.origin, proposal: ProposedViewSize(bounds.size))
    }
}

/// Mutation's icon beside the title and the line under it.
private struct Header: View {
    let notes: ReleaseNotes

    var body: some View {
        HStack(spacing: 14) {
            Image(nsImage: NSApp.applicationIconImage)
                .resizable()
                .frame(width: 48, height: 48)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(notes.title)
                    .font(.system(size: 17, weight: .semibold))
                    .accessibilityAddTraits(.isHeader)
                if let subtitle = notes.subtitle {
                    Text(subtitle)
                        .font(.system(size: 13))
                        .foregroundStyle(.secondary)
                }
            }
        }
        .padding([.horizontal, .top], 24)
        .padding(.bottom, 14)
    }
}

/// The notes, or the spinner while What's New loads them, or why they didn't.
private struct NotesView: View {
    let notes: ReleaseNotes

    var body: some View {
        if let release = notes.release {
            let blocks = ReleaseNotes.blocks(of: release.notes)
            let code = Font(NSFont.terminal(TerminalSettings().family, size: 12))
            VStack(alignment: .leading, spacing: 0) {
                ForEach(blocks.indices, id: \.self) { index in
                    BlockView(block: blocks[index], code: code)
                        .padding(.top, index == 0 ? 0 : Self.space(between: blocks[index - 1].kind, and: blocks[index].kind))
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        } else if notes.failed {
            Text((try? AttributedString(markdown: "The notes couldn't load. [See them on GitHub](\(Updater.page))"))
                ?? "The notes couldn't load.")
                .font(.system(size: 13))
                .foregroundStyle(.secondary)
                .frame(maxWidth: .infinity, alignment: .leading)
        } else {
            ProgressView()
                .controlSize(.small)
                .frame(maxWidth: .infinity)
                .padding(.vertical, 8)
        }
    }

    /// 14 pt after a list, 8 pt before a list, 6 pt between its bullets and 10 pt between paragraphs.
    private static func space(between above: ReleaseNotes.Block.Kind, and below: ReleaseNotes.Block.Kind) -> CGFloat {
        switch (above, below) {
        case (.bullet, .bullet): 6
        case (.bullet, _): 14
        case (_, .bullet): 8
        default: 10
        }
    }
}

/// A block in its type, in 13 pt with headings semibold. Bold is semibold, code is the terminal's font at 12 pt on a
/// fill of the label color, and links are the accent color.
private struct BlockView: View {
    let block: ReleaseNotes.Block
    /// The terminal's font at 12 pt.
    let code: Font

    var body: some View {
        switch block.kind {
        case .bullet:
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text("•").foregroundStyle(.secondary).accessibilityHidden(true)
                Text(styled(size: 13))
            }
        case .heading:
            Text(styled(size: 13, weight: .semibold)).accessibilityAddTraits(.isHeader)
        case .paragraph:
            Text(styled(size: 13))
        }
    }

    private func styled(size: CGFloat, weight: Font.Weight = .regular) -> AttributedString {
        var text = block.text
        for (intent, range) in text.runs[\.inlinePresentationIntent] {
            let intent = intent ?? []
            if intent.contains(.code) {
                text[range].font = code
                text[range].backgroundColor = Color.primary.opacity(0.08)
            } else {
                var font = Font.system(size: size, weight: intent.contains(.stronglyEmphasized) ? .semibold : weight)
                if intent.contains(.emphasized) { font = font.italic() }
                text[range].font = font
            }
        }
        for (link, range) in text.runs[\.link] where link != nil {
            text[range].foregroundColor = .accentColor
        }
        return text
    }
}
