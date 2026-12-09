// PROF scratch: main-thread instructions spent in named parts of a frame, never committed.
import AppKit
import ObjectiveC

package enum Prof {
    package static let names = ["strip", "setSize", "layout", "metal", "canvas", "input", "badges", "grids", "tick", "setFrame"]
    nonisolated(unsafe) package static var parts = [Double](repeating: 0, count: 10)
    nonisolated(unsafe) static let fixSplits = ProcessInfo.processInfo.environment["PROF_FIXSPLITS"] != nil
    nonisolated(unsafe) static let fixTerm = ProcessInfo.processInfo.environment["PROF_FIXTERM"] != nil
    nonisolated(unsafe) static let noStrip = ProcessInfo.processInfo.environment["PROF_NOSTRIP"] != nil
    nonisolated(unsafe) static var frozenSize: CGSize?
    nonisolated(unsafe) static var frozenPlace: [UUID: CGSize] = [:]
    nonisolated(unsafe) private static var tid: UInt64 = 0
    nonisolated(unsafe) private static var counts = [UInt8](repeating: 0, count: 88)

    static func instructions() -> Double {
        if tid == 0 { pthread_threadid_np(nil, &tid) }
        let read = counts.withUnsafeMutableBytes { proc_pidinfo(getpid(), 34, tid, $0.baseAddress, 88) }
        guard read == 88 else { return 0 }
        return counts.withUnsafeBytes {
            Double($0.load(fromByteOffset: 8, as: UInt64.self) &+ $0.load(fromByteOffset: 48, as: UInt64.self))
        }
    }

    @inline(__always) static func span<T>(_ part: Int, _ body: () -> T) -> T {
        guard pthread_main_np() != 0 else { return body() }
        let start = instructions()
        let result = body()
        parts[part] += instructions() - start
        return result
    }

    nonisolated(unsafe) private static var installed = false
    package static func install() {
        if installed { return }
        installed = true
        swizzle("Thrush.TerminalMetalView", #selector(NSView.layout), part: 3)
        swizzle("Thrush.CanvasView", #selector(NSView.layout), part: 4)
        swizzleResize("Thrush.MacTerminalInput", part: 5)
        var count: UInt32 = 0
        if let image = class_getImageName(NSClassFromString("Thrush.TerminalMetalView")),
           let classes = objc_copyClassNamesForImage(image, &count) {
            for index in 0..<Int(count) {
                let name = String(cString: classes[index])
                if name.contains("Tick") { print("PROF tick class \(name)"); swizzleFire(name, part: 8) }
            }
        }
    }

    private static func swizzle(_ name: String, _ selector: Selector, part: Int) {
        guard let cls = NSClassFromString(name), let method = class_getInstanceMethod(cls, selector) else {
            print("PROF missing \(name)"); return
        }
        typealias F = @convention(c) (AnyObject, Selector) -> Void
        let original = unsafeBitCast(method_getImplementation(method), to: F.self)
        let block: @convention(block) (AnyObject) -> Void = { this in span(part) { original(this, selector) } }
        method_setImplementation(method, imp_implementationWithBlock(block))
    }

    private static func swizzleFire(_ name: String, part: Int) {
        let selector = NSSelectorFromString("fire:")
        guard let cls = NSClassFromString(name), let method = class_getInstanceMethod(cls, selector) else {
            print("PROF missing \(name)"); return
        }
        typealias F = @convention(c) (AnyObject, Selector, AnyObject) -> Void
        let original = unsafeBitCast(method_getImplementation(method), to: F.self)
        let block: @convention(block) (AnyObject, AnyObject) -> Void = { this, link in
            span(part) { original(this, selector, link) }
        }
        method_setImplementation(method, imp_implementationWithBlock(block))
    }

    package static func span<T>(setFrame body: () -> T) -> T { span(9, body) }

    private static func swizzleResize(_ name: String, part: Int) {
        let selector = #selector(NSView.resizeSubviews(withOldSize:))
        guard let cls = NSClassFromString(name), let method = class_getInstanceMethod(cls, selector) else {
            print("PROF missing \(name)"); return
        }
        typealias F = @convention(c) (AnyObject, Selector, NSSize) -> Void
        let original = unsafeBitCast(method_getImplementation(method), to: F.self)
        let block: @convention(block) (AnyObject, NSSize) -> Void = { this, size in
            span(part) { original(this, selector, size) }
        }
        method_setImplementation(method, imp_implementationWithBlock(block))
    }
}
