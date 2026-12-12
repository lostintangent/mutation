import AppKit
import Security

/// Keeps Mutation up to date from Mutation's releases on GitHub. It looks when the app opens and once a day,
/// downloads a newer app in the background and puts it in this one's place as the app quits, so the next launch is the
/// new version. Nothing asks, and no window opens unless Check for Updates finds one.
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
    /// The version whose notes Check for Updates opened, which needs no notification once it's ready.
    @ObservationIgnored private var shown: String?
    /// Whether Restart is waiting for the update to download.
    private(set) var restarting = false

    /// The running version, such as 0.14.0.
    static let version = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "0"
    /// Where the latest release is listed, or the `updates` default's feed, for tests. Each release carries its listing
    /// as a file, since GitHub's API answers only 60 requests an hour from one address, which a shared network spends.
    static let feed = UserDefaults.standard.string(forKey: "updates").flatMap(URL.init(string:))
        ?? URL(string: "https://github.com/lostintangent/mutation/releases/latest/download/release.json")!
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

    /// Check for Updates: a newer release's notes open at once, with Later and Restart, while it downloads. Otherwise
    /// the system's alert says Mutation is up to date, or why it couldn't look.
    func checkNow() {
        Task {
            if let obstacle = Self.obstacle {
                return Self.alert("This copy of Mutation doesn't update itself", obstacle)
            }
            do {
                if let release = try await check() {
                    shown = release.version
                    ReleaseNotes.shared.showUpdate(release)
                } else {
                    Self.alert("Mutation is up to date", "Version \(Self.name(Self.version))")
                }
            } catch {
                Self.alert("Mutation couldn't check for updates", error.localizedDescription)
            }
        }
    }

    /// Restart to Update: quits as Quit does, keeping every terminal, and opens again as the new version. An update
    /// still downloading, as one Check for Updates just found may be, restarts once it's in.
    func restart() {
        guard !restarting else { return }
        restarting = true
        Task {
            await downloading?.task.value
            guard ready != nil else {
                restarting = false
                ReleaseNotes.shared.close()
                return Self.alert("Mutation couldn't download its update", "Check for Updates tries again.")
            }
            relaunches = true
            // Quitting waits for the workspace to save on the main actor, which can't happen while a task holds it,
            // so the app quits on the run loop's next turn.
            RunLoop.main.perform { NSApp.terminate(nil) }
        }
    }

    /// The system's alert, which is AppKit's rather than SwiftUI's, because the menu answers with no window open too,
    /// and SwiftUI's alert needs a view in a window to hang from.
    private static func alert(_ message: String, _ information: String) {
        let alert = NSAlert()
        alert.messageText = message
        alert.informativeText = information
        alert.runModal()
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

    /// The release a feed lists. A release that has no listing yet, as while its app is still being signed, has nothing
    /// to install.
    private static func release(at feed: URL) async throws -> Release? {
        // Each look asks again, since a cached answer would miss a release.
        let request = URLRequest(url: feed, cachePolicy: .reloadIgnoringLocalCacheData)
        let (data, response) = try await URLSession.shared.data(for: request)
        switch (response as? HTTPURLResponse)?.statusCode ?? 200 {
        case 200: return release(from: data)
        case 404: return nil
        default: throw URLError(.badServerResponse)
        }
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
            if shown != release.version { Notifications.shared.announce(update: Self.name(release.version)) }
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

    /// Where the release of `version` is listed, beside the latest release's listing in `latest`, as GitHub serves the
    /// latest release's files from `latest/download` and a tag's from `download/<tag>`.
    static func feed(of version: String, beside latest: URL = feed) -> URL {
        let releases = latest.deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        return releases.appending(path: "download/v\(version)/\(latest.lastPathComponent)")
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

    /// The running version's page on GitHub, which What's New links to when it can't load the notes.
    static var page: URL {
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
