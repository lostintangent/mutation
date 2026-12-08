import AppKit
import CoreLocation
import WebKit

/// Gives pages the Mac's location. WebKit on the Mac has no location of its own to give a page, so a script stands in
/// for a page's `navigator.geolocation` and asks the app for each position, which CoreLocation gives once the person
/// allows the site, and then the Mac.
@MainActor final class Geolocation: NSObject, WKScriptMessageHandlerWithReply {
    /// What the app answers a page's script.
    enum Answer {
        case position(CLLocation)
        /// The person didn't allow the site, or the Mac didn't allow Mutation.
        case denied
        case unavailable
        /// No newer position came while a watch waited, so it asks again.
        case unchanged
    }

    static let shared = Geolocation()

    /// The Mac's first position newer than a time in milliseconds since 1970, or its first after 0, which tests replace.
    static var locate: @MainActor (_ after: Double) async -> Answer = live

    /// What the person answered each site that asked, as `scheme://host:port`, kept until the app quits.
    var answers: [String: Task<Bool?, Never>] = [:]

    /// Stands in for the location of the main frame of each page made with the configuration, or from one of them.
    func install(in configuration: WKWebViewConfiguration) {
        let controller = configuration.userContentController
        controller.addUserScript(WKUserScript(source: Self.script, injectionTime: .atDocumentStart,
                                              forMainFrameOnly: true, in: .page))
        controller.addScriptMessageHandler(self, contentWorld: .page, name: "geolocation")
    }

    /// Answers a script's request for the first position newer than the time in milliseconds it sends, or 0 for its
    /// first, with the position or the error's code. No request keeps the Mac locating for a page that's gone: a first
    /// position waits a minute, long enough to answer the Mac's own prompt, and a watch's newer one 10 s.
    func userContentController(_ controller: WKUserContentController,
                               didReceive message: WKScriptMessage) async -> (Any?, String?) {
        let after = message.body as? Double ?? 0
        guard let page = (message.webView as? Page.WebView)?.page, await allows(message.frameInfo.securityOrigin, on: page)
        else { return (Self.reply(.denied), nil) }
        let answer = await withTaskGroup(of: Answer.self) { group in
            group.addTask { await Self.locate(after) }
            group.addTask {
                try? await Task.sleep(for: after > 0 ? .seconds(10) : .seconds(60))
                return after > 0 ? .unchanged : .unavailable
            }
            defer { group.cancelAll() }
            return await group.next()!
        }
        return (Self.reply(answer), nil)
    }

    /// Whether the person allows a site their location, asking the first time it asks while its page shows.
    private func allows(_ origin: WKSecurityOrigin, on page: Page) async -> Bool {
        let site = "\(origin.protocol)://\(origin.host):\(origin.port)"
        let answer = answers[site] ?? Task { await page.asksForLocation(origin.host) }
        answers[site] = answer
        guard let allowed = await answer.value else {
            answers[site] = nil
            return false
        }
        return allowed
    }

    /// What asks the person to let Mutation use the Mac's location, the first time a site they allowed asks.
    private static let manager = CLLocationManager()

    /// The Mac's first position newer than a time, from CoreLocation.
    private static func live(after: Double) async -> Answer {
        if manager.authorizationStatus == .notDetermined { manager.requestWhenInUseAuthorization() }
        do {
            for try await update in CLLocationUpdate.liveUpdates() {
                if update.authorizationDenied || update.authorizationDeniedGlobally || update.authorizationRestricted {
                    return .denied
                }
                if let location = update.location, milliseconds(location) > after {
                    return .position(location)
                }
            }
        } catch {}
        return .unavailable
    }

    /// A position's time as the script reads it, in milliseconds since 1970, which it sends back unchanged.
    static func milliseconds(_ location: CLLocation) -> Double { location.timestamp.timeIntervalSince1970 * 1000 }

    /// An answer as the script reads it: a position's coordinates and time, with null for what the Mac doesn't know,
    /// or the code of the error, or 0 for nothing newer.
    static func reply(_ answer: Answer) -> Any {
        switch answer {
        case .position(let location):
            let known = { (value: Double, valid: Bool) -> Any in valid ? value : NSNull() }
            return [
                "latitude": location.coordinate.latitude,
                "longitude": location.coordinate.longitude,
                "accuracy": location.horizontalAccuracy,
                "altitude": known(location.altitude, location.verticalAccuracy >= 0),
                "altitudeAccuracy": known(location.verticalAccuracy, location.verticalAccuracy >= 0),
                "heading": known(location.course, location.course >= 0),
                "speed": known(location.speed, location.speed >= 0),
                "timestamp": milliseconds(location),
            ]
        case .denied: return 1
        case .unavailable: return 2
        case .unchanged: return 0
        }
    }

    /// The page's stand-in for `navigator.geolocation`, on a secure page as the web allows. A watch asks again for
    /// each newer position until it's cleared, and an error ends it. A timeout bounds a request's first position.
    private static let script = """
        (() => {
          if (!window.isSecureContext || !window.Geolocation) return
          const handler = webkit.messageHandlers.geolocation
          const messages = { 1: 'User denied Geolocation', 2: 'Position unavailable', 3: 'Timeout expired' }
          const failure = code => ({ code, message: messages[code], PERMISSION_DENIED: 1, POSITION_UNAVAILABLE: 2, TIMEOUT: 3 })
          const position = ({ timestamp, ...coords }) => ({ coords, timestamp })
          const locate = (after, timeout = Infinity) => new Promise(resolve => {
            if (timeout !== Infinity) setTimeout(resolve, Math.max(0, Number(timeout) || 0), 3)
            handler.postMessage(after).then(resolve, () => resolve(2))
          })
          const watches = new Set()
          let next = 1
          const methods = {
            getCurrentPosition(success, error, options) {
              locate(0, options?.timeout).then(answer =>
                typeof answer === 'number' ? error?.(failure(answer)) : success(position(answer)))
            },
            watchPosition(success, error, options) {
              const id = next++
              watches.add(id)
              const watch = after => watches.has(id) && locate(after, after ? Infinity : options?.timeout).then(answer => {
                if (!watches.has(id)) return
                if (answer === 0) return watch(after)
                if (typeof answer === 'number') {
                  watches.delete(id)
                  return error?.(failure(answer))
                }
                success(position(answer))
                watch(answer.timestamp)
              })
              watch(0)
              return id
            },
            clearWatch(id) { watches.delete(id) },
          }
          for (const [name, value] of Object.entries(methods))
            Object.defineProperty(Geolocation.prototype, name, { value, writable: true, configurable: true })
        })()
        """
}

extension Page {
    /// Asks whether a site may use the person's location in WebKit's own words, as a sheet on the page's window, with
    /// Don't Allow on Esc and no button on Return. Nil when the page isn't showing, which asks again next time.
    func asksForLocation(_ host: String) async -> Bool? {
        guard let window = showingWindow else { return nil }
        let alert = NSAlert()
        alert.messageText = "Allow “\(host)” to use your current location?"
        alert.addButton(withTitle: "Allow").keyEquivalent = ""
        alert.addButton(withTitle: "Don’t Allow").keyEquivalent = "\u{1b}"
        return await alert.beginSheetModal(for: window) == .alertFirstButtonReturn
    }
}
