import AppKit
import XCTest

/// Takes a web tab through a local server that isn't up yet, the page it serves once a terminal starts it, finding in
/// that page, zooming it, and an address that fails with its reason and Try Again, and new web tabs through their first
/// frames.
final class PageTests: AppTestCase {
    /// The late page's favicon, a small orange square.
    private static let icon = "iVBORw0KGgoAAAANSUhEUgAAABAAAAAQCAIAAACQkWg2AAAAFklEQVR4nGN4FqBBEmIY1TCqYfhqAADQeF4Q06foawAAAABJRU5ErkJggg=="

    func testWaitingFindingAndFailing() throws {
        try launch()
        defer { app.terminate() }
        let window = app.windows.firstMatch

        // A local address waits for its server, here a dev server the terminal starts once the page's tab is open,
        // and loads once the server answers.
        app.typeText("port=$(python3 -c 'import socket; s = socket.socket(); s.bind((\"127.0.0.1\", 0)); " +
                     "print(s.getsockname()[1])'); site=$(mktemp -d); " +
                     "echo '<title>Late page</title><link rel=icon href=icon.png><h1>Late page</h1>" +
                     "<p>A word to find: findable.</p><script>const kept = document.cookie.includes(\"thrush=kept\"); " +
                     "document.cookie = \"thrush=kept; max-age=86400\"; " +
                     "document.write(kept ? \"Signed in\" : \"New visitor\")</script>' > $site/index.html; " +
                     "echo \(Self.icon) | base64 -d > $site/icon.png; " +
                     "echo \"port=$port.\"\n")
        var port = ""
        XCTAssertTrue(wait(timeout: 20) {
            let text = self.app.textViews.firstMatch.value as? String ?? ""
            port = text.firstMatch(of: /port=(\d+)\./).map { String($0.1) } ?? ""
            return !port.isEmpty
        }, "The shell should print a free port. \(app.debugDescription)")
        open("http://127.0.0.1:\(port)/")
        let waiting = app.staticTexts["Waiting for 127.0.0.1:\(port)"]
        XCTAssertTrue(waiting.waitForExistence(timeout: 20), app.debugDescription)
        save("waiting")
        app.typeKey("1", modifierFlags: .command)
        // http.server without the name lookup it makes as it binds, which can raise macOS's local network prompt.
        app.typeText("python3 -c 'import runpy, socket; socket.getfqdn = lambda name: name; " +
                     "runpy.run_module(\"http.server\", run_name=\"__main__\")' $port --bind 127.0.0.1 --directory $site 2> /dev/null &\n")
        app.typeKey("2", modifierFlags: .command)
        XCTAssertTrue(app.staticTexts["Late page"].waitForExistence(timeout: 30), "The page should load once its server answers.")
        XCTAssertFalse(waiting.exists, "Waiting should end once the page loads.")
        let heading = app.webViews.staticTexts["Late page"].firstMatch
        XCTAssertGreaterThanOrEqual(heading.frame.minY, window.frame.minY + 52, "A page should start below the strip.")
        save("loaded")
        // The page's controls come in as the pointer reaches the strip.
        window.coordinate(withNormalizedOffset: CGVector(dx: 0.75, dy: 0)).withOffset(CGVector(dx: 0, dy: 26)).hover()
        save("controls")

        // ⌘F finds in the page with the system's find bar.
        app.typeKey("f", modifierFlags: .command)
        let find = window.searchFields.firstMatch
        XCTAssertTrue(find.waitForExistence(timeout: 10), "⌘F should show a find bar over the page. \(app.debugDescription)")
        app.typeText("findable")
        XCTAssertFalse(window.checkBoxes["Replace"].exists, "A page's find bar has nothing to replace.")
        save("find")
        app.typeKey(.escape, modifierFlags: [])
        XCTAssertTrue(find.waitForNonExistence(timeout: 10), "Esc should close the find bar.")
        XCTAssertTrue(app.staticTexts["New visitor"].exists, "The page should set its cookie on the first visit.")

        // ⌘+ zooms the page through Safari's levels, so two steps make its heading 125% as tall, ⌘− steps back, and ⌘0
        // goes back to 100%.
        let height = heading.frame.height
        func zoomed(_ scale: Double) -> Bool {
            wait { abs(heading.frame.height / height - scale) < 0.05 }
        }
        app.typeKey("=", modifierFlags: .command)
        app.typeKey("=", modifierFlags: .command)
        XCTAssertTrue(zoomed(1.25), "⌘+ twice should zoom the page to 125%. \(heading.frame.height) from \(height)")
        app.typeKey("-", modifierFlags: .command)
        XCTAssertTrue(zoomed(1.15), "⌘− should step the page back to 115%. \(heading.frame.height) from \(height)")
        app.typeKey("0", modifierFlags: .command)
        XCTAssertTrue(zoomed(1), "⌘0 should put the page back at 100%. \(heading.frame.height) from \(height)")

        // Any other failure says why, with Try Again.
        open("https://thrush-e2e.invalid/")
        let tryAgain = window.buttons["Try Again"]
        XCTAssertTrue(tryAgain.waitForExistence(timeout: 30), app.debugDescription)
        save("failed")

        // Sign-ins last: after a quit, the page's cookie is still there.
        Thread.sleep(forTimeInterval: 2)
        app.terminate()
        app.launch()
        XCTAssertTrue(app.windows.firstMatch.waitForExistence(timeout: 20), app.debugDescription)
        open("http://127.0.0.1:\(port)/")
        XCTAssertTrue(app.staticTexts["Signed in"].waitForExistence(timeout: 30),
                      "A page's cookie should last across a quit. \(app.debugDescription)")
    }

    /// A new web tab shows the canvas a terminal has until its first page arrives: the first after launch, beside four
    /// live pages, and once every web tab has closed. In Dark no frame of it, or of a dark first page fading in, is
    /// light, whether the page's color is its theme color, its top edge's or its color scheme's. A hosted Mac shows a
    /// page's root color but draws none of its content, so the page whose color is only its top edge's is white there
    /// below the strip, and only its row is checked.
    func testANewWebTabNeverFlashesLight() throws {
        try launch()
        defer { app.terminate() }
        let window = app.windows.firstMatch
        let newTab = window.buttons["New Tab"]
        XCTAssertTrue(newTab.waitForExistence(timeout: 10), app.debugDescription)
        let site = try XCTUnwrap(ProcessInfo.processInfo.environment["MUTATION_PAGE"])
        var light: [String] = []
        func newWebTab(_ state: String, loading page: String, checksPage: Bool = true) throws {
            newTab.coordinate(withNormalizedOffset: CGVector(dx: 0.8, dy: 0.5)).click()
            let item = try XCTUnwrap(listed("New Web Tab"), app.debugDescription)
            let field = window.textFields.firstMatch
            light += lightFrames("\(state) tab", in: window.frame, after: { item.click() }, until: { field.exists })
            app.typeText(site + page)
            let heading = app.webViews.staticTexts[page.capitalized + " page"].firstMatch
            light += lightFrames("\(state) \(page) page", in: window.frame, checksPage: checksPage,
                                 after: { self.app.typeKey(.return, modifierFlags: []) }, until: { heading.exists })
            XCTAssertTrue(heading.exists, "The \(page) page should load. \(app.debugDescription)")
        }
        try newWebTab("first", loading: "theme")
        save("new-web-tab-theme")
        try newWebTab("live", loading: "scheme")
        save("new-web-tab-scheme")
        try newWebTab("live", loading: "theme")
        try newWebTab("live", loading: "edge", checksPage: false)
        save("new-web-tab-edge")
        for _ in 0..<4 {
            app.typeKey("2", modifierFlags: .command)
            app.typeKey("w", modifierFlags: .command)
        }
        XCTAssertTrue(app.webViews.firstMatch.waitForNonExistence(timeout: 10), app.debugDescription)
        try newWebTab("closed", loading: "scheme")
        XCTAssertEqual(light, [], "In Dark, no frame of a new web tab or its dark first page should be light.")
    }

    /// Takes screenshots as fast as XCTest gives them from just before an action until a condition holds and half a
    /// second after: on a thread of their own while XCTest waits for the app to settle after the action, then here.
    /// Returns each frame whose strip row or page is mostly light, as its name and time, and keeps a shot of the first.
    /// In Light, where light is right, it only acts and waits.
    private func lightFrames(_ name: String, in frame: CGRect, checksPage: Bool = true, after action: () -> Void,
                             until condition: () -> Bool) -> [String] {
        guard UserDefaults.standard.string(forKey: "AppleInterfaceStyle") == "Dark" else {
            action()
            XCTAssertTrue(wait(timeout: 20, condition), app.debugDescription)
            return []
        }
        let frames = Frames()
        frames.start()
        let start = ProcessInfo.processInfo.systemUptime
        action()
        var shots = frames.stop()
        var end = start + 20
        while ProcessInfo.processInfo.systemUptime < end {
            shots.append((ProcessInfo.processInfo.systemUptime, XCUIScreen.main.screenshot()))
            if shots.count % 5 == 0, end > ProcessInfo.processInfo.systemUptime + 0.5, condition() {
                end = ProcessInfo.processInfo.systemUptime + 0.5
            }
        }
        let screen = NSScreen.main?.frame ?? .zero
        var light: [String] = []
        for (time, shot) in shots {
            guard let parts = Self.lightness(of: shot, in: frame, on: screen) else { continue }
            if parts.row > 0.25 || checksPage && parts.page > 0.25 {
                light.append(String(format: "%@ at %+.2f s: row %.0f%% light, page %.0f%%", name, time - start,
                                    parts.row * 100, parts.page * 100))
                if light.count == 1 {
                    let attachment = XCTAttachment(data: shot.pngRepresentation, uniformTypeIdentifier: "public.png")
                    attachment.name = "mutation__light-\(name.replacingOccurrences(of: " ", with: "-"))__"
                    attachment.lifetime = .keepAlways
                    add(attachment)
                }
            }
        }
        print(String(format: "%@: %d frames over %.1f s, %d light", name, shots.count,
                     (shots.last?.0 ?? start) - start, light.count))
        return light
    }

    /// How much of the window's strip row, and of the page below it, is light, from 0 to 1.
    private static func lightness(of shot: XCUIScreenshot, in frame: CGRect, on screen: CGRect)
        -> (row: Double, page: Double)? {
        guard let image = shot.image.cgImage(forProposedRect: nil, context: nil, hints: nil), screen.width > 0 else {
            return nil
        }
        let (width, height) = (256, Int(256 * screen.height / screen.width))
        var pixels = [UInt8](repeating: 0, count: width * height * 4)
        let drawn: Bool = pixels.withUnsafeMutableBytes { bytes in
            guard let context = CGContext(data: bytes.baseAddress, width: width, height: height, bitsPerComponent: 8,
                                          bytesPerRow: width * 4, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                          bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return false }
            context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
            return true
        }
        guard drawn else { return nil }
        let scale = Double(width) / screen.width
        func share(from top: Double, to bottom: Double) -> Double {
            var (count, light) = (0, 0)
            for y in Int((frame.minY + top) * scale)..<Int((frame.minY + bottom) * scale) {
                for x in Int((frame.minX + 8) * scale)..<Int((frame.maxX - 8) * scale) {
                    let i = (y * width + x) * 4
                    let luminance = (0.2126 * Double(pixels[i]) + 0.7152 * Double(pixels[i + 1])
                        + 0.0722 * Double(pixels[i + 2])) / 255
                    count += 1
                    if luminance > 0.6 { light += 1 }
                }
            }
            return count == 0 ? 0 : Double(light) / Double(count)
        }
        return (share(from: 6, to: 46), share(from: 60, to: frame.height - 8))
    }
}

/// Screenshots of the screen, taken one after another on a thread of their own until stopped.
private final class Frames: @unchecked Sendable {
    private let lock = NSLock()
    private var shots: [(TimeInterval, XCUIScreenshot)] = []
    private var isStopped = false
    private let finished = DispatchSemaphore(value: 0)

    func start() {
        let screen = XCUIScreen.main
        let thread = Thread { [self] in
            while !lock.withLock({ isStopped }) {
                let shot = screen.screenshot()
                let time = ProcessInfo.processInfo.systemUptime
                lock.withLock { shots.append((time, shot)) }
            }
            finished.signal()
        }
        // The test waits on it, so it runs at the test's own priority.
        thread.qualityOfService = .userInteractive
        thread.start()
    }

    func stop() -> [(TimeInterval, XCUIScreenshot)] {
        lock.withLock { isStopped = true }
        finished.wait()
        return lock.withLock { shots }
    }
}
