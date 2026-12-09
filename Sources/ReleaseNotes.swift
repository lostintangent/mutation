import AppKit
import SwiftUI

/// A release's notes in a panel of the palette's glass over the front window: an update's, with Later and Restart, from
/// Check for Updates, its notification, Restart to Update… or the palette, or the running version's from What's New,
/// with Done. Notes are a page to read rather than a question to answer, so they aren't an alert. Esc, ⌘W and a click
/// outside close it.
@MainActor @Observable final class ReleaseNotes {
    static let shared = ReleaseNotes()

    /// The update that's ready, or the running version's notes.
    enum Subject: Equatable {
        case update(Updater.Release)
        case running
    }

    /// One block of the notes, as the panel draws it.
    struct Block {
        enum Kind {
            case paragraph
            /// A Markdown heading, or a paragraph that's all bold, such as **Bug Fixes**.
            case heading
            case bullet
        }

        var kind: Kind
        /// Its text, with the bold, italics, code and links Markdown gave it.
        var text: AttributedString
    }

    private(set) var subject = Subject.running
    /// The running version's release, once What's New has it.
    private(set) var running: Updater.Release?
    /// Whether What's New couldn't reach GitHub for the running version's notes.
    private(set) var failed = false
    /// Whether the panel is open, which it fades out from once it isn't.
    private(set) var isOpen = false
    /// How far the panel has come in, from 0 to 1, which its glass and its notes fade by together, as the palette's do.
    private(set) var appearance = SpringValue(0)
    @ObservationIgnored private var panel: Panel?
    @ObservationIgnored private var loading: Task<Void, Never>?
    @ObservationIgnored private var clock: FrameClock!

    private init() {
        clock = FrameClock { [weak self] seconds in self?.step(seconds) ?? false }
    }

    /// Shows an update's notes: the one Check for Updates found, or the one that's ready.
    func showUpdate(_ release: Updater.Release? = nil) {
        guard let release = release ?? Updater.shared.ready else { return }
        show(.update(release))
    }

    /// What's New: shows the running version's notes, with a spinner in their place until GitHub sends them.
    func showRunning() {
        show(.running)
        guard running == nil else { return }
        failed = false
        loading?.cancel()
        loading = Task { [weak self] in
            let release = try? await Updater.running()
            guard let self, !Task.isCancelled else { return }
            if let release { running = release } else { failed = true }
        }
    }

    /// Closes the panel, as Later and Done do.
    func close() {
        guard isOpen else { return }
        isOpen = false
        appearance.move(to: 0, on: Motion.fade(0.1))
        // With no display to follow, there's no fade to wait for.
        if !clock.isAttached { appearance.jump(to: 0) }
        clock.start()
        _ = step(0)
    }

    /// Opens a link in the notes in a web tab beside the selected one, closing the panel.
    func open(_ url: URL) {
        close()
        let workspace = Workspace.shared
        workspace.open(Location(url), in: workspace.front)
    }

    /// The release the panel shows, or nil while What's New loads it.
    var release: Updater.Release? {
        switch subject {
        case .update(let release): release
        case .running: running
        }
    }

    var title: String {
        switch subject {
        case .update(let release): "Mutation \(Updater.name(release.version)) is ready"
        case .running: "What's new in Mutation \(Updater.name(Updater.version))"
        }
    }

    /// The line under the title: when the update installs, or the day the running version came out.
    var subtitle: String? {
        guard subject == .running else { return "It installs when you quit, and every terminal keeps running." }
        return running?.released.map { "Released " + $0.formatted(.dateTime.month(.wide).day()) }
    }

    private func show(_ subject: Subject) {
        self.subject = subject
        let window = Workspace.shared.front.flatMap { Workspace.shared.controller(of: $0)?.window }
        // A panel that faded out left its window, so it's made again over the front one.
        if panel?.isVisible != true || panel?.parent !== window {
            panel?.orderOut(nil)
            panel = Panel(notes: self, over: window)
        }
        isOpen = true
        // The panel takes the keyboard once the app is in front, as from a notification, which the panel waits for.
        NSApp.activate()
        panel?.show()
        clock.attach(to: panel?.contentView)
        appearance.move(to: 1, on: Motion.fade(0.12))
        clock.start()
    }

    /// Steps the fade, and takes the panel's window away once it has faded out.
    private func step(_ seconds: Double) -> Bool {
        appearance.step(seconds)
        if !isOpen, appearance.value == 0, let panel {
            panel.parent?.removeChildWindow(panel)
            panel.orderOut(nil)
        }
        return appearance.isMoving
    }

    // MARK: Rules

    /// A release's Markdown in the blocks the panel draws, by the system's Markdown parser. An image or a table shows
    /// only its text.
    static func blocks(of notes: String) -> [Block] {
        let options = AttributedString.MarkdownParsingOptions(interpretedSyntax: .full,
                                                              failurePolicy: .returnPartiallyParsedIfPossible)
        guard let parsed = try? AttributedString(markdown: notes, options: options) else { return [] }
        var blocks: [Block] = []
        for (intent, range) in parsed.runs[\.presentationIntent] {
            var text = AttributedString(parsed[range])
            text.presentationIntent = nil
            guard !String(text.characters).allSatisfy(\.isWhitespace) else { continue }
            let kinds = intent?.components.map(\.kind) ?? []
            let kind: Block.Kind = if kinds.contains(where: { if case .header = $0 { true } else { false } }) {
                .heading
            } else if kinds.contains(where: { if case .listItem = $0 { true } else { false } }) {
                .bullet
            } else if text.runs.allSatisfy({ $0.inlinePresentationIntent?.contains(.stronglyEmphasized) == true
                || String(text[$0.range].characters).allSatisfy(\.isWhitespace) }) {
                .heading
            } else {
                .paragraph
            }
            blocks.append(Block(kind: kind, text: text))
        }
        return blocks
    }
}

/// The panel's window: a child of the front window that covers it, so the panel sits where the palette's does and a
/// click anywhere else in the window closes it. With no window open it covers the screen, with the panel in the
/// middle. It takes the keyboard, so Esc, Return, ⌘W and the keys that scroll reach it.
///
/// It's an AppKit panel rather than a SwiftUI view in the front window, as the palette is, because the notes show with
/// no window open too, from What's New or an update's notification, and SwiftUI draws only inside a window.
private final class Panel: NSPanel {
    private unowned let notes: ReleaseNotes
    private var observers: [NSObjectProtocol] = []

    init(notes: ReleaseNotes, over window: NSWindow?) {
        self.notes = notes
        let frame = window?.frame ?? NSScreen.main?.visibleFrame ?? .zero
        super.init(contentRect: frame, styleMask: [.borderless], backing: .buffered, defer: false)
        isOpaque = false
        backgroundColor = .clear
        hasShadow = false
        isReleasedWhenClosed = false
        animationBehavior = .none
        setAccessibilitySubrole(.dialog)
        let hosting = NSHostingView(rootView: ReleaseNotesView(notes: notes, centered: window == nil))
        hosting.sizingOptions = []
        contentView = hosting
        let center = NotificationCenter.default
        // An app made active, as a notification's click makes it, gives the keyboard back to the window it had last,
        // so the open panel takes it again.
        observers.append(center.addObserver(forName: NSApplication.didBecomeActiveNotification, object: nil,
                                            queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { if let self, self.notes.isOpen { self.makeKeyAndOrderFront(nil) } }
        })
        if let window {
            window.addChildWindow(self, ordered: .above)
            observers.append(center.addObserver(forName: NSWindow.didResizeNotification, object: window,
                                                queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.setFrame(window.frame, display: true) }
            })
        }
    }

    isolated deinit {
        observers.forEach(NotificationCenter.default.removeObserver)
    }

    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }

    func show() {
        title = notes.title
        makeKeyAndOrderFront(nil)
    }

    /// ⌘W closes the notes rather than the window under them.
    override func performClose(_ sender: Any?) {
        notes.close()
    }

    override func cancelOperation(_ sender: Any?) {
        notes.close()
    }

    /// A click in another of Mutation's windows is a click outside the panel. Another app coming in front leaves it,
    /// and so does the app coming in front, which gives the keyboard to the window it had last before the panel
    /// takes it back.
    override func resignKey() {
        super.resignKey()
        DispatchQueue.main.async { [weak self] in
            guard let self, NSApp.isActive, let key = NSApp.keyWindow, key !== self, !key.isSheet else { return }
            notes.close()
        }
    }
}

/// The panel over the window: 520 pt wide, its top 96 pt below the window's, growing with the notes to the window's
/// height less 144 pt. It grows from 96% as it fades in, only fades with Reduce Motion, and only fades out.
private struct ReleaseNotesView: View {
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
            let code = TerminalSettings().family.flatMap {
                NSFontManager.shared.font(withFamily: $0, traits: [], weight: 5, size: 12)
            } ?? .monospacedSystemFont(ofSize: 12, weight: .regular)
            VStack(alignment: .leading, spacing: 0) {
                ForEach(blocks.indices, id: \.self) { index in
                    BlockView(block: blocks[index], code: Font(code))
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
