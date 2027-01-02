import Foundation
import Network

/// A page's address or a folder, as the location field opens them, with the title the page showed last.
struct Location: Codable, Hashable {
    let url: URL
    var title: String?

    /// The most recents the workspace keeps.
    static let recentsLimit = 50
    /// The most rows the field's list shows.
    static let listLimit = 8

    init(_ url: URL, title: String? = nil) {
        // A site's root reads the same with or without its slash, and a folder with or without its own.
        if url.isFileURL {
            self.url = URL(filePath: url.path(percentEncoded: false), directoryHint: .isDirectory).standardizedFileURL
        } else if var parts = URLComponents(url: url, resolvingAgainstBaseURL: false), parts.path.isEmpty {
            parts.path = "/"
            self.url = parts.url ?? url
        } else {
            self.url = url
        }
        self.title = title?.isEmpty == true ? nil : title
    }

    var isFolder: Bool { url.isFileURL }

    /// Whether it's a page a server on this Mac serves.
    var isLocal: Bool {
        guard let host = url.host(percentEncoded: false)?.lowercased() else { return false }
        return ["localhost", "127.0.0.1", "::1", "[::1]", "0.0.0.0"].contains(host) || host.hasSuffix(".localhost")
    }

    /// What the field shows for it: a page's address without its scheme, or a folder's path from home.
    var text: String {
        if isFolder {
            var path = url.path(percentEncoded: false)
            if path.count > 1, path.hasSuffix("/") { path.removeLast() }
            let home = FileManager.default.homeDirectoryForCurrentUser.path(percentEncoded: false)
            if path + "/" == home { return "~" }
            return path.hasPrefix(home) ? "~/" + path.dropFirst(home.count) : path
        }
        var text = url.absoluteString
        if let scheme = url.scheme, text.hasPrefix(scheme + "://") { text.removeFirst(scheme.count + 3) }
        if text.hasSuffix("/"), url.path() == "/", url.query() == nil, url.fragment() == nil { text.removeLast() }
        return text
    }

    /// Puts a location first among recents, once, keeping the title it had when this one has none.
    static func remembering(_ location: Location, in recents: [Location]) -> [Location] {
        var location = location
        if location.title == nil { location.title = recents.first { $0.url == location.url }?.title }
        return Array(([location] + recents.filter { $0.url != location.url }).prefix(recentsLimit))
    }

    /// The field's list for what's typed. With nothing typed it's the favorites and the five pages and folders opened
    /// last. Typing filters the favorites, then the local addresses the window's terminals printed, then the recents,
    /// the latest first, then the folders a path completes to, and puts first the rows that start with what's typed,
    /// which the field completes inline.
    static func list(for typed: String, favorites: [Location], localAddresses: [URL] = [],
                     recents: [Location]) -> [Location] {
        let others = recents.filter { recent in !favorites.contains { $0.url == recent.url } }
        guard !typed.isEmpty else { return favorites + others.prefix(5) }
        // A printed address that's also a recent shows the title its page had.
        let printed = localAddresses.map { url in
            let location = Location(url)
            return recents.first { $0.url == location.url } ?? location
        }
        var seen = Set<URL>()
        let rows = (favorites + printed + others + folders(completing: typed)).filter { location in
            guard seen.insert(location.url).inserted else { return false }
            return [location.text, location.url.absoluteString, location.title ?? ""].contains {
                $0.range(of: typed, options: [.caseInsensitive, .diacriticInsensitive]) != nil
            }
        }
        let leading = rows.filter { $0.completes(typed) }
        return Array((leading + rows.filter { !$0.completes(typed) }).prefix(listLimit))
    }

    /// Whether the field can complete what's typed to this row's text.
    func completes(_ typed: String) -> Bool {
        text.range(of: typed, options: [.anchored, .caseInsensitive, .diacriticInsensitive]) != nil
    }

    /// What the field shows once it completes what's typed to this row: the typing as it was, then the rest.
    func completion(of typed: String) -> String? {
        guard !typed.isEmpty, completes(typed) else { return nil }
        return typed + text.dropFirst(typed.count)
    }

    /// Whether the field's text names this row, as it does once it completes what's typed to it, whatever the case.
    func isNamed(by entry: String) -> Bool {
        text.compare(entry.trimmingCharacters(in: .whitespaces), options: [.caseInsensitive, .diacriticInsensitive])
            == .orderedSame
    }

    /// The folders a path names the start of, as Go to Folder completes them: the folders in its parent whose names
    /// start with its last part, by name, with hidden ones only once the part starts with a dot.
    static func folders(completing typed: String) -> [Location] {
        guard typed.hasPrefix("/") || typed.hasPrefix("~") else { return [] }
        let path = (typed as NSString).expandingTildeInPath
        let parent = typed.hasSuffix("/") ? path : (path as NSString).deletingLastPathComponent
        let start = typed.hasSuffix("/") ? "" : (path as NSString).lastPathComponent
        let files = FileManager.default
        guard let names = try? files.contentsOfDirectory(atPath: parent) else { return [] }
        return names
            .filter { name in
                (start.hasPrefix(".") || !name.hasPrefix("."))
                    && (start.isEmpty || name.range(of: start, options: [.anchored, .caseInsensitive]) != nil)
            }
            .sorted { $0.localizedStandardCompare($1) == .orderedAscending }
            .compactMap { name in
                var isFolder: ObjCBool = false
                let full = (parent as NSString).appendingPathComponent(name)
                guard files.fileExists(atPath: full, isDirectory: &isFolder), isFolder.boolValue else { return nil }
                return Location(URL(filePath: full, directoryHint: .isDirectory))
            }
    }
}

extension URL {
    /// Its host, and its port when it has one, since two servers on this Mac differ only by port.
    var site: String {
        let host = URLComponents(url: self, resolvingAgainstBaseURL: false)?.encodedHost ?? ""
        return host + (port.map { ":\($0)" } ?? "")
    }
}

extension Location {
    /// What's typed in the location field: somewhere to go, or a command to run.
    enum Entry: Equatable {
        case location(Location)
        case command(String)

        /// Reads the field's text as a folder that's there, then as an address, and otherwise as a command, so `ls` and
        /// `npm test` run and `github.com` and `localhost:5173` load.
        init?(_ text: String) {
            let trimmed = text.trimmingCharacters(in: .whitespaces)
            guard !trimmed.isEmpty else { return nil }
            self = (folder(from: trimmed) ?? address(from: trimmed)).map { .location(Location($0)) } ?? .command(trimmed)
        }
    }

    /// The page an address names. Without a scheme, its host must be a local server, an IP, carry a port or end in a
    /// top-level domain, and it loads over http from a local server or an IP and over https from the rest.
    private static func address(from entry: String) -> URL? {
        guard !entry.contains(" ") else { return nil }
        if let url = URL(string: entry), let scheme = url.scheme?.lowercased(), ["http", "https"].contains(scheme) {
            return url
        }
        guard let url = URL(string: "http://" + entry), let host = url.host(percentEncoded: false) else { return nil }
        let labels = host.split(separator: ".", omittingEmptySubsequences: false)
        let isIP = labels.count == 4 && labels.allSatisfy { UInt8($0) != nil }
        if Location(url).isLocal || isIP { return url }
        let isDomain = labels.count > 1 && labels.allSatisfy { !$0.isEmpty }
            && labels.last!.count > 1 && labels.last!.allSatisfy(\.isLetter)
        guard isDomain || url.port != nil else { return nil }
        return URL(string: "https://" + entry)
    }

    /// The folder an entry names when it's a path, from the root or from home, to a folder that's there.
    private static func folder(from entry: String) -> URL? {
        guard entry.hasPrefix("/") || entry.hasPrefix("~") else { return nil }
        let path = (entry as NSString).expandingTildeInPath
        var isFolder: ObjCBool = false
        guard FileManager.default.fileExists(atPath: path, isDirectory: &isFolder), isFolder.boolValue else { return nil }
        return URL(filePath: path, directoryHint: .isDirectory)
    }
}

extension Location {
    /// Whether a server on this Mac takes a connection at the address, as it does once it's up. It only connects,
    /// so a dev server doesn't build a page to answer it. A server on this Mac answers at once, so one that takes a
    /// second isn't up.
    func answers() async -> Bool {
        guard var host = url.host(percentEncoded: false)?.lowercased() else { return false }
        // A browser reads a name under localhost as this Mac, which the system's resolver doesn't.
        if host.hasSuffix(".localhost") { host = "localhost" }
        let number = url.port ?? (url.scheme?.lowercased() == "https" ? 443 : 80)
        guard let port = NWEndpoint.Port(rawValue: UInt16(clamping: number)) else { return false }
        let connection = NWConnection(host: NWEndpoint.Host(host), port: port, using: .tcp)
        let states = AsyncStream<Bool> { answer in
            connection.stateUpdateHandler = { state in
                switch state {
                case .ready: answer.yield(true)
                // A refused connection waits for the network to change, which on this Mac it won't.
                case .waiting, .failed, .cancelled: answer.yield(false)
                default: return
                }
                answer.finish()
            }
        }
        connection.start(queue: .global(qos: .utility))
        let timeout = Task {
            try? await Task.sleep(for: .seconds(1))
            connection.cancel()
        }
        defer {
            timeout.cancel()
            connection.cancel()
        }
        for await answered in states { return answered }
        return false
    }
}

extension Split {
    /// The local addresses a terminal's programs printed, newest first.
    var localAddresses: [URL] { client?.localAddresses ?? [] }

    /// Where a split is: a terminal's folder, or a page's address with the title it shows there.
    var location: Location? {
        switch content {
        case .page(let page): Location(page.address, title: page.problem == nil ? page.title : nil)
        case .terminal: folder.map { Location($0) }
        }
    }
}

extension Tab {
    /// The local addresses the tab's terminals printed, the focused one's first, each once.
    var localAddresses: [URL] { unique(([focused] + orderedSplits).flatMap(\.localAddresses)) }

    /// The terminal that printed a local address, the focused one first.
    func split(printing address: URL) -> Split? {
        ([focused] + orderedSplits).first { $0.localAddresses.contains(address) }
    }
}

extension Window {
    /// The local addresses the window's terminals printed, the selected tab's first, each once.
    var localAddresses: [URL] { unique(([selectedTab] + allTabs).flatMap(\.localAddresses)) }

    /// Whether a page in the window, the float's included, is on an address's site, as the page a local address names
    /// stays while a person moves around it.
    func isOpen(_ address: URL) -> Bool {
        allTabs.contains { $0.splits.values.contains { $0.page?.address.site == address.site } }
    }
}

private func unique(_ urls: [URL]) -> [URL] {
    var seen = Set<URL>()
    return urls.filter { seen.insert($0).inserted }
}
