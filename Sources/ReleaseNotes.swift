import AppKit
import SwiftUI

/// A release's notes in a panel of the palette's glass over the front window: an update's, with Later and Restart, from
/// its notification, Restart to Update… or the palette, or the running version's from What's New, with Done. Notes are
/// a page to read rather than a question to answer, so they aren't an alert. Esc, ⌘W and a click outside close it.
@MainActor @Observable final class ReleaseNotes {
    static let shared = ReleaseNotes()

    /// The update that's ready, or the running version's notes.
    enum Subject: Equatable {
        case update(Updater.Release)
        case running
    }

    /// One block of the notes, as the panel draws it.
    struct Block: Equatable {
        enum Kind {
            /// The opening sentence, the notes' first paragraph that isn't a heading, which tells their story.
            case lead
            case paragraph
            /// A Markdown heading, or a paragraph that's all bold, such as **Fixes**.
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
    @ObservationIgnored private var panel: Panel?
    @ObservationIgnored private var loading: Task<Void, Never>?

    /// Shows the update that's ready.
    func showUpdate() {
        guard let ready = Updater.shared.ready else { return }
        show(.update(ready))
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
        panel?.fadeOut()
    }

    func restart() {
        Updater.shared.restart()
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

    var version: String {
        switch subject {
        case .update(let release): Updater.name(release.version)
        case .running: Updater.name(Updater.version)
        }
    }

    var title: String {
        subject == .running ? "What's new in Mutation \(version)" : "Mutation \(version) is ready"
    }

    /// The line under the title: when the update installs, or the day the running version came out.
    var subtitle: String? {
        guard subject == .running else { return "It installs when you quit, and every terminal keeps running." }
        return running?.released.map { "Released " + $0.formatted(.dateTime.month(.wide).day()) }
    }

    private func show(_ subject: Subject) {
        self.subject = subject
        let window = Workspace.shared.front.flatMap { Workspace.shared.controller(of: $0)?.window }
        if panel == nil || panel?.parent !== window {
            panel?.orderOut(nil)
            panel = Panel(notes: self, over: window)
        }
        isOpen = true
        // The panel takes the keyboard once the app is in front, as from a notification, which the panel waits for.
        NSApp.activate()
        panel?.show()
    }

    // MARK: Rules

    /// A release's Markdown in the blocks the panel draws, by the system's Markdown parser. The notes' first paragraph
    /// that isn't a heading is their lead, unless a list comes first. An image or a table shows only its text.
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
        if let first = blocks.firstIndex(where: { $0.kind != .heading }), blocks[first].kind == .paragraph {
            blocks[first].kind = .lead
        }
        return blocks
    }
}

/// The panel's window: a child of the front window that covers it, so the panel sits where the palette's does and a
/// click anywhere else in the window closes it. With no window open it covers the screen, with the panel in the
/// middle. It takes the keyboard, so Esc, Return, ⌘W and the keys that scroll reach it.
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

    /// Fades the panel out, then takes the window away.
    func fadeOut() {
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) { [weak self] in
            guard let self, !notes.isOpen else { return }
            parent?.removeChildWindow(self)
            orderOut(nil)
        }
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
    @State private var grown = false
    @Environment(\.accessibilityReduceMotion) private var reducesMotion

    var body: some View {
        GeometryReader { proxy in
            Content(notes: notes, room: proxy.size.height - 144)
                .frame(width: min(520, proxy.size.width - 48))
                .onGeometryChange(for: CGRect.self) { $0.frame(in: .named(Self.space)) } action: { panel = $0 }
                .scaleEffect(grown || reducesMotion ? 1 : 0.96)
                .opacity(notes.isOpen ? 1 : 0)
                .padding(.top, centered ? 0 : 96)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: centered ? .center : .top)
        }
        .coordinateSpace(.named(Self.space))
        .contentShape(Rectangle())
        .onTapGesture(coordinateSpace: .named(Self.space)) { point in
            if !panel.contains(point) { notes.close() }
        }
        .animation(.easeOut(duration: notes.isOpen ? 0.12 : 0.1), value: notes.isOpen)
        .animation(.easeOut(duration: 0.12), value: grown)
        .onChange(of: notes.isOpen, initial: true) { _, isOpen in
            // It grows only as it comes in.
            if isOpen { grown = true } else { Task { try? await Task.sleep(for: .seconds(0.1)); grown = notes.isOpen } }
        }
        .ignoresSafeArea()
    }

    private nonisolated static let space = "ReleaseNotes"
}

/// The glass: the header, the notes, which scroll between it and the buttons once they're taller than the room, and the
/// buttons.
private struct Content: View {
    let notes: ReleaseNotes
    /// The most height the panel has.
    let room: CGFloat
    @State private var position = ScrollPosition(edge: .top)
    /// Where the notes have scrolled to, and how tall they are and the room that shows them.
    @State private var scroll = (offset: CGFloat(0), content: CGFloat(0), container: CGFloat(0))
    @State private var chrome: CGFloat = 0
    @FocusState private var focused: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Header(notes: notes)
                .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { chrome = $0 + Self.buttonsHeight }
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
            .frame(height: max(0, min(scroll.content, room - chrome)))
            HStack(spacing: 8) {
                Spacer()
                if case .update = notes.subject {
                    Button("Later") { notes.close() }
                        .buttonStyle(.glass)
                    Button("Restart") { notes.restart() }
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
            .frame(height: Self.buttonsHeight)
        }
        .surface(RoundedRectangle(cornerRadius: 14, style: .continuous))
        .shadow(color: .black.opacity(0.2), radius: 24, y: 10)
        .environment(\.openURL, OpenURLAction { url in
            notes.open(url)
            return .handled
        })
        .focusable()
        .focusEffectDisabled()
        .focused($focused)
        .onAppear { focused = true }
        .onKeyPress(keys: [.upArrow, .downArrow, .pageUp, .pageDown, .space, .home, .end]) { press in
            scroll(for: press)
            return .handled
        }
        .onKeyPress(.escape) {
            notes.close()
            return .handled
        }
        .onKeyPress(.return) {
            if case .update = notes.subject { notes.restart() } else { notes.close() }
            return .handled
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel(notes.title)
        .accessibilityAddTraits(.isModal)
    }

    /// The buttons' row, with their 28 pt and the room around them.
    private static let buttonsHeight: CGFloat = 64

    /// Scrolls the notes as the arrow keys, Space and Page Up and Down do in any scroll view.
    private func scroll(for press: KeyPress) {
        let page = max(scroll.container - 40, 40)
        let bottom = max(scroll.content - scroll.container, 0)
        let y = scroll.offset
        let target: CGFloat = switch press.key {
        case .upArrow: y - 40
        case .downArrow: y + 40
        case .pageUp: y - page
        case .space: press.modifiers.contains(.shift) ? y - page : y + page
        case .home: 0
        case .end: bottom
        default: y + page
        }
        withAnimation(.easeOut(duration: 0.15)) { position.scrollTo(y: min(max(target, 0), bottom)) }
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
            VStack(alignment: .leading, spacing: 0) {
                ForEach(blocks.indices, id: \.self) { index in
                    BlockView(block: blocks[index])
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

    /// 14 pt after the lead and after a list, 8 pt before a list, 6 pt between its bullets and 10 pt between paragraphs.
    private static func space(between above: ReleaseNotes.Block.Kind, and below: ReleaseNotes.Block.Kind) -> CGFloat {
        switch (above, below) {
        case (.bullet, .bullet): 6
        case (.lead, _), (.bullet, _): 14
        case (_, .bullet): 8
        default: 10
        }
    }
}

/// A block in its type: the lead in 15 pt, the rest in 13 pt, and headings in 13 pt semibold. Bold is semibold, code is
/// the terminal's font at 12 pt on a fill of the label color, and links are the accent color.
private struct BlockView: View {
    let block: ReleaseNotes.Block

    var body: some View {
        switch block.kind {
        case .bullet:
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text("•").foregroundStyle(.secondary).accessibilityHidden(true)
                Text(styled(size: 13))
            }
        case .heading:
            Text(styled(size: 13, weight: .semibold)).accessibilityAddTraits(.isHeader)
        case .lead:
            Text(styled(size: 15))
        case .paragraph:
            Text(styled(size: 13))
        }
    }

    private func styled(size: CGFloat, weight: Font.Weight = .regular) -> AttributedString {
        var text = block.text
        let family = TerminalSettings().family
        let code = family.flatMap { NSFontManager.shared.font(withFamily: $0, traits: [], weight: 5, size: 12) }
            ?? .monospacedSystemFont(ofSize: 12, weight: .regular)
        for (intent, range) in text.runs[\.inlinePresentationIntent] {
            let intent = intent ?? []
            if intent.contains(.code) {
                text[range].font = Font(code)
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
