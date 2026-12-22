import AppKit
import Observation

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
    @ObservationIgnored private var panel: ReleaseNotesPanel?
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
            panel = ReleaseNotesPanel(notes: self, over: window)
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
