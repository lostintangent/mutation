import Foundation
import Observation
import Thrush

/// One of a tab's splits: a terminal or a web page.
@MainActor @Observable package final class Split: Identifiable {
    package enum Content {
        /// A terminal on the app's server, whose ID there is the split's.
        case terminal(TerminalClient)
        case page(Page)
    }

    /// What happened in a split while it wasn't in front of a person, which its tab shows until it is. A mark that says
    /// more replaces one that says less.
    package enum Mark: Comparable {
        /// A command that ran for 10 s or more ended without failing.
        case finished
        /// The program rang the bell or posted a notification.
        case bell
        /// A command failed.
        case failed
    }

    package let id: UUID
    package let content: Content
    /// How far the split is zoomed with ⌘+ and ⌘−: a terminal in points its font size steps from the Settings size, so a
    /// change in Settings still moves it, and a page in steps of Safari's levels from 100%.
    var zoom = 0.0 {
        didSet { page?.zoom(zoom) }
    }
    var mark: Mark?
    /// Whether a person sees the split: its tab is selected, no maximized split covers it, its window is key and
    /// Mutation is the active app. The view that shows it keeps it current. As the split comes in front, its mark goes,
    /// and so do its notifications.
    @ObservationIgnored var isInFront = false {
        didSet { if isInFront, !oldValue { clearMark() } }
    }
    /// Whether the split closed, as a person closed it or its program ended. Until ⇧⌘T brings it back, it asks for no
    /// attention, and its mark and notifications are gone.
    @ObservationIgnored var isClosed = false {
        didSet { if isClosed, !oldValue { clearMark() } }
    }
    /// Whether a person muted the split, so it never asks for attention: a page plays no sound, and a terminal shows no
    /// unseen output or mark and sends no alert or notification. Muting takes away what it had raised, and unmuting
    /// keeps nothing that happened meanwhile.
    var isMuted = false {
        didSet {
            guard isMuted != oldValue else { return }
            client?.hasUnseenOutput = false
            page?.mute(isMuted)
            if isMuted { clearMark() }
        }
    }
    /// The command running in the split: when it started, and the title the split had as it ran.
    @ObservationIgnored var command: (start: ContinuousClock.Instant, title: String)?
    /// The folder a terminal opened in, or nil for the home folder. It stands for the folder the terminal is in until
    /// its shell reports one, so a new terminal is named for its folder from its first frame.
    private let openedIn: URL?

    init(id: UUID, content: Content, in folder: URL? = nil) {
        self.id = id
        self.content = content
        openedIn = folder
        if case .terminal = content { keepCommandTitle() }
    }

    /// The client of a terminal's shell, or nil for a page.
    package var client: TerminalClient? {
        if case .terminal(let client) = content { client } else { nil }
    }

    /// The page a web split shows, or nil for a terminal.
    var page: Page? {
        if case .page(let page) = content { page } else { nil }
    }

    private func clearMark() {
        mark = nil
        Notifications.shared.remove(from: self)
    }

    /// Keeps the title a running command gives its split. The title a read sets changes before the read's commands are
    /// heard, so the title is kept only once its read is done, and a command that ends keeps the title it ran under
    /// rather than the one the shell sets as it ends.
    private func keepCommandTitle() {
        withObservationTracking { _ = title } onChange: { [weak self] in
            Task { @MainActor in
                guard let self else { return }
                if self.command != nil { self.command?.title = self.title }
                self.keepCommandTitle()
            }
        }
    }

    /// What the tab strip and window title show for the split.
    var title: String {
        switch content {
        case .terminal(let client):
            return Self.title(client.title, program: client.program, folder: folder)
        case .page(let page):
            // A page that didn't load keeps the title of the one before it, which isn't what it shows.
            if page.problem == nil, !page.title.isEmpty { return page.title }
            // An empty web tab is named for the item that opened it, until it goes to an address.
            if page.address == Page.blank { return "New Web Tab" }
            return page.address.host() ?? "Page"
        }
    }

    /// A terminal's title: the one its program set, or else the running program, or else the folder at the shell's
    /// prompt. The home folder is `~`, as the shell spells it.
    static func title(_ title: String, program: String?, folder: URL?) -> String {
        if !title.isEmpty { return title }
        if let program { return program }
        guard let folder = folder?.standardizedFileURL, folder.pathComponents != home else { return "~" }
        return folder.lastPathComponent
    }

    private static let home = URL.homeDirectory.standardizedFileURL.pathComponents

    /// The folder a terminal is in, so a tab opened from it starts there too.
    var folder: URL? {
        guard let client else { return nil }
        guard let url = client.workingDirectory, url.isFileURL else { return openedIn }
        return URL(filePath: url.path(percentEncoded: false), directoryHint: .isDirectory)
    }

    /// The program a terminal is running, such as vim, or nil at its prompt and for a page.
    var program: String? { client?.program }

    /// Whether a terminal's program has ended, however it ended.
    var hasEnded: Bool { client?.status == .closed }
}
