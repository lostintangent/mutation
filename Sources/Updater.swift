import AppKit
import Security

/// Keeps Mutation up to date from Mutation's releases on GitHub. It looks when the app opens and once a day,
/// downloads a newer app in the background and puts it in this one's place as the app quits, so the next launch is the
/// new version. Nothing asks and no window opens.
///
/// It installs only an app that satisfies this one's designated requirement, so a release can't be swapped for an app
/// someone else signed. A build signed ad hoc, as a developer's is, requires its own hash, so it never updates itself.
@MainActor @Observable final class Updater {
    static let shared = Updater()

    struct Release: Equatable {
        var version: String
        /// What's in it, in the Markdown of its page on GitHub, which opens with one sentence that tells its story.
        var notes: String
        /// Its page on GitHub.
        var page: URL
        /// When it was published, which a release still being drafted hasn't been.
        var released: Date?
        /// Where its Mutation.zip downloads from.
        var app: URL
    }

    /// The release whose app is downloaded and checked, which installs as the app quits.
    private(set) var ready: Release?
    @ObservationIgnored private var staged: URL?
    @ObservationIgnored private var downloading: (version: String, task: Task<Void, Never>)?
    /// Whether the app opens again once it has quit and installed the update.
    @ObservationIgnored private var relaunches = false

    /// The running version, such as 0.14.0.
    static let version = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "0"
    /// Where the latest release is listed, or the `updates` default's feed, for tests.
    static let feed = UserDefaults.standard.string(forKey: "updates").flatMap(URL.init(string:))
        ?? URL(string: "https://api.github.com/repos/lostintangent/mutation/releases/latest")!
    private static let folder = URL.cachesDirectory
        .appending(path: (Bundle.main.bundleIdentifier ?? "Mutation") + "/Update", directoryHint: .isDirectory)

    /// Why this copy of the app can't replace itself, or nil when it can.
    static let obstacle: String? = {
        var code: SecCode?, signing: SecStaticCode?, info: CFDictionary?
        guard SecCodeCopySelf([], &code) == errSecSuccess, let code,
              SecCodeCopyStaticCode(code, [], &signing) == errSecSuccess, let signing,
              SecCodeCopySigningInformation(signing, SecCSFlags(rawValue: kSecCSSigningInformation), &info) == errSecSuccess,
              let certificates = (info as? [String: Any])?[kSecCodeInfoCertificates as String] as? [Any],
              !certificates.isEmpty else {
            return "It's signed for this Mac alone. Mutation from its releases on GitHub updates itself."
        }
        guard FileManager.default.isWritableFile(atPath: Bundle.main.bundleURL.deletingLastPathComponent()
            .path(percentEncoded: false)) else { return "Mutation can't write to the folder it's in." }
        return nil
    }()

    /// Looks for a newer release as the app opens and once a day after.
    func start() {
        guard Self.obstacle == nil else { return }
        Task {
            while true {
                _ = try? await check()
                try? await Task.sleep(for: .seconds(24 * 60 * 60))
            }
        }
    }

    /// Check for Updates: the system's alert says whether Mutation is up to date, or that a newer one is downloading.
    func checkNow() {
        Task {
            let alert = NSAlert()
            if let obstacle = Self.obstacle {
                alert.messageText = "This copy of Mutation doesn't update itself"
                alert.informativeText = obstacle
            } else {
                do {
                    if let release = try await check() {
                        alert.messageText = "Mutation \(Self.name(release.version)) is downloading"
                        alert.informativeText = "It installs when you quit."
                    } else {
                        alert.messageText = "Mutation is up to date"
                        alert.informativeText = "Version \(Self.name(Self.version))"
                    }
                } catch {
                    alert.messageText = "Mutation couldn't check for updates"
                    alert.informativeText = error.localizedDescription
                }
            }
            alert.runModal()
        }
    }

    /// Restart to Update: quits as Quit does, keeping every terminal, and opens again as the new version.
    func restart() {
        relaunches = true
        NSApp.terminate(nil)
    }

    /// Puts the downloaded app in this one's place as the app quits, and after Restart to Update opens it once this
    /// process has ended. It checks the app again first, since the folder it waits in isn't guarded as an installed
    /// app is.
    func install() {
        guard let staged, let ready, let requirement = Self.requirement(),
              Self.accepts(staged, version: ready.version, requirement: requirement) else { return }
        let bundle = Bundle.main.bundleURL
        do {
            _ = try FileManager.default.replaceItemAt(bundle, withItemAt: staged)
        } catch {
            FileHandle.standardError.write(Data("Mutation couldn't install its update: \(error)\n".utf8))
            return
        }
        try? FileManager.default.removeItem(at: Self.folder)
        if relaunches { Self.open(bundle, after: getpid()) }
    }

    /// Finds the latest release and, when it's newer than this app and isn't downloading yet, downloads it. Returns
    /// it, or nil when this app is the latest.
    private func check() async throws -> Release? {
        guard let release = try await Self.release(at: Self.feed), Self.isNewer(release.version, than: Self.version) else {
            return nil
        }
        if release != ready, downloading?.version != release.version { download(release) }
        return release
    }

    /// The running version's release, whose notes What's New shows.
    static func running() async throws -> Release? {
        try await release(at: feed(of: version))
    }

    /// The release a feed lists.
    private static func release(at feed: URL) async throws -> Release? {
        var request = URLRequest(url: feed)
        request.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        let (data, response) = try await URLSession.shared.data(for: request)
        guard (response as? HTTPURLResponse)?.statusCode ?? 200 == 200 else { throw URLError(.badServerResponse) }
        return release(from: data)
    }

    private func download(_ release: Release) {
        downloading?.task.cancel()
        let task = Task {
            let folder = Self.folder.appending(path: release.version, directoryHint: .isDirectory)
            let app = folder.appending(path: "Mutation.app", directoryHint: .isDirectory)
            defer { if downloading?.version == release.version { downloading = nil } }
            do {
                try? FileManager.default.removeItem(at: folder)
                try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
                let (zip, _) = try await URLSession.shared.download(from: release.app)
                defer { try? FileManager.default.removeItem(at: zip) }
                try await Self.unpack(zip, into: folder, version: release.version)
            } catch {
                FileHandle.standardError.write(Data("Mutation couldn't download \(release.version): \(error)\n".utf8))
                return
            }
            if let staged, staged != app { try? FileManager.default.removeItem(at: staged.deletingLastPathComponent()) }
            staged = app
            ready = release
            Notifications.shared.announce(update: Self.name(release.version), opening: Self.opening(of: release.notes))
        }
        downloading = (release.version, task)
    }

    // MARK: Rules

    /// A release in GitHub's form, when it has the app.
    static func release(from data: Data) -> Release? {
        struct Feed: Decodable {
            struct Asset: Decodable {
                var name: String
                var browserDownloadUrl: URL
            }
            var tagName: String
            var body: String?
            var htmlUrl: URL
            var publishedAt: Date?
            var assets: [Asset]
        }
        let decoder = JSONDecoder()
        decoder.keyDecodingStrategy = .convertFromSnakeCase
        decoder.dateDecodingStrategy = .iso8601
        guard let feed = try? decoder.decode(Feed.self, from: data),
              let app = feed.assets.first(where: { $0.name == "Mutation.zip" }) else { return nil }
        return Release(version: String(feed.tagName.trimmingPrefix("v")), notes: feed.body ?? "", page: feed.htmlUrl,
                       released: feed.publishedAt, app: app.browserDownloadUrl)
    }

    /// Where the release of `version` is listed, beside the latest release in `latest`, as GitHub lists a release by
    /// its tag.
    static func feed(of version: String, beside latest: URL = feed) -> URL {
        latest.deletingLastPathComponent().appending(path: "tags/v\(version)")
    }

    /// The sentence a release's notes open with, which is their first paragraph that isn't a heading, as plain text,
    /// or nil when the notes open with a list or say nothing.
    static func opening(of notes: String) -> String? {
        let paragraphs = notes.replacing("\r\n", with: "\n").split(separator: /\n[ \t]*\n/)
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
        guard let paragraph = paragraphs.first(where: { !$0.isEmpty && !$0.hasPrefix("#") }),
              !["- ", "* ", "+ ", ">"].contains(where: paragraph.hasPrefix),
              let text = try? AttributedString(markdown: paragraph, options: .init(
                  interpretedSyntax: .inlineOnlyPreservingWhitespace)) else { return nil }
        return String(text.characters).split(whereSeparator: \.isWhitespace).joined(separator: " ")
    }

    /// Whether one version comes after another, part by part, so 0.14.0 follows 0.13.2 and 0.10 follows 0.9.
    static func isNewer(_ version: String, than other: String) -> Bool {
        let (parts, others) = (version.split(separator: ".").map { Int($0) ?? 0 },
                               other.split(separator: ".").map { Int($0) ?? 0 })
        for index in 0..<max(parts.count, others.count) {
            let (part, otherPart) = (parts.indices.contains(index) ? parts[index] : 0,
                                     others.indices.contains(index) ? others[index] : 0)
            if part != otherPart { return part > otherPart }
        }
        return false
    }

    /// A version as people read it, without a last part of 0, so 0.14.0 is Mutation 0.14.
    static func name(_ version: String) -> String {
        version.hasSuffix(".0") && version.count(where: { $0 == "." }) == 2 ? String(version.dropLast(2)) : version
    }

    /// The release notes of the running version, which What's New opens.
    static var notes: URL {
        URL(string: "https://github.com/lostintangent/mutation/releases/tag/v\(version)")!
    }

    /// Whether an app is one this app may become: the release's version, signed so that it satisfies `requirement`,
    /// with every file as it was signed.
    nonisolated static func accepts(_ app: URL, version: String, requirement: SecRequirement) -> Bool {
        let info = NSDictionary(contentsOf: app.appending(path: "Contents/Info.plist"))
        var code: SecStaticCode?
        guard info?["CFBundleShortVersionString"] as? String == version,
              SecStaticCodeCreateWithPath(app as CFURL, [], &code) == errSecSuccess, let code else { return false }
        let flags = SecCSFlags(rawValue: kSecCSCheckAllArchitectures | kSecCSStrictValidate | kSecCSCheckNestedCode)
        return SecStaticCodeCheckValidity(code, flags, requirement) == errSecSuccess
    }

    /// This app's designated requirement, which an update must satisfy.
    nonisolated static func requirement() -> SecRequirement? {
        var code: SecCode?, signing: SecStaticCode?, requirement: SecRequirement?
        guard SecCodeCopySelf([], &code) == errSecSuccess, let code,
              SecCodeCopyStaticCode(code, [], &signing) == errSecSuccess, let signing,
              SecCodeCopyDesignatedRequirement(signing, [], &requirement) == errSecSuccess else { return nil }
        return requirement
    }

    // MARK: Effects

    /// Unpacks a release's app into `folder`, checks it against this app's requirement, and lets it open without the
    /// system asking about a download, since it's checked.
    private nonisolated static func unpack(_ zip: URL, into folder: URL, version: String) async throws {
        try await Task.detached {
            let ditto = Process()
            ditto.executableURL = URL(filePath: "/usr/bin/ditto")
            ditto.arguments = ["-x", "-k", zip.path(percentEncoded: false), folder.path(percentEncoded: false)]
            try ditto.run()
            ditto.waitUntilExit()
            let app = folder.appending(path: "Mutation.app", directoryHint: .isDirectory)
            guard ditto.terminationStatus == 0, let requirement = requirement(),
                  accepts(app, version: version, requirement: requirement) else {
                throw CocoaError(.fileReadCorruptFile, userInfo: [NSFilePathErrorKey: app.path(percentEncoded: false)])
            }
            let files = FileManager.default.enumerator(at: app, includingPropertiesForKeys: nil)?.allObjects ?? []
            for case let file as URL in [app] + files {
                removexattr(file.path(percentEncoded: false), "com.apple.quarantine", XATTR_NOFOLLOW)
            }
        }.value
    }

    /// Opens an app once a process has ended, from a shell of its own session, so it outlives the app that quits.
    private static func open(_ app: URL, after process: Int32) {
        let script = "while kill -0 \"$0\" 2> /dev/null; do sleep 0.1; done; exec /usr/bin/open \"$1\""
        let arguments = ["/bin/sh", "-c", script, String(process), app.path(percentEncoded: false)]
        var attributes: posix_spawnattr_t?
        posix_spawnattr_init(&attributes)
        defer { posix_spawnattr_destroy(&attributes) }
        posix_spawnattr_setflags(&attributes, Int16(POSIX_SPAWN_SETSID))
        var argv = arguments.map { strdup($0) } + [nil]
        defer { argv.forEach { free($0) } }
        var shell: pid_t = 0
        posix_spawn(&shell, "/bin/sh", nil, &attributes, &argv, environ)
    }
}
