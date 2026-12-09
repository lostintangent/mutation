// CONN scratch: samples the main thread's stack at about 10 kHz for a while, and writes each sample's symbols.
import Darwin
import Foundation
import QuartzCore

final class ConnSampler: @unchecked Sendable {
    nonisolated(unsafe) static var phase = 0
    private let target: thread_act_t
    private let stackLow: UInt
    private let stackHigh: UInt
    private let depth = 256
    private let buffer: UnsafeMutablePointer<UInt>
    private var samples: [(time: Double, cpu: Int, pcs: [UInt])] = []
    private var cpu = 0
    private var done: DispatchSemaphore?

    @MainActor init() {
        target = mach_thread_self()
        let thread = pthread_self()
        stackHigh = UInt(bitPattern: pthread_get_stackaddr_np(thread))
        stackLow = stackHigh - UInt(pthread_get_stacksize_np(thread))
        buffer = .allocate(capacity: depth)
    }

    /// Samples for `seconds` on a thread of its own.
    func start(for seconds: Double) {
        samples = []
        samples.reserveCapacity(Int(seconds * 12_000))
        let done = DispatchSemaphore(value: 0)
        self.done = done
        let thread = Thread { [self] in
            let start = CACurrentMediaTime()
            while CACurrentMediaTime() - start < seconds {
                let time = CACurrentMediaTime() - start
                let count = sample()
                if count > 0 { samples.append((time, cpu * 10 + ConnSampler.phase, Array(UnsafeBufferPointer(start: buffer, count: count)))) }
                usleep(80)
            }
            done.signal()
        }
        thread.qualityOfService = .userInteractive
        thread.start()
    }

    /// Waits for the samples, and returns each one's time and frames, the innermost first.
    func finish() -> [(time: Double, cpu: Int, pcs: [UInt])] {
        done?.wait()
        done = nil
        return samples
    }

    private func sample() -> Int {
        guard thread_suspend(target) == KERN_SUCCESS else { return 0 }
        defer { thread_resume(target) }
        var info = thread_basic_info()
        var infoCount = mach_msg_type_number_t(MemoryLayout<thread_basic_info>.size / MemoryLayout<natural_t>.size)
        let infoResult = withUnsafeMutablePointer(to: &info) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(infoCount)) {
                thread_info(target, thread_flavor_t(THREAD_BASIC_INFO), $0, &infoCount)
            }
        }
        if infoResult == KERN_SUCCESS {
            cpu = Int(info.user_time.seconds) * 1_000_000 + Int(info.user_time.microseconds)
                + Int(info.system_time.seconds) * 1_000_000 + Int(info.system_time.microseconds)
        }
        var state = arm_thread_state64_t()
        var count = mach_msg_type_number_t(MemoryLayout<arm_thread_state64_t>.size / MemoryLayout<natural_t>.size)
        let result = withUnsafeMutablePointer(to: &state) {
            $0.withMemoryRebound(to: natural_t.self, capacity: Int(count)) {
                thread_get_state(target, ARM_THREAD_STATE64, $0, &count)
            }
        }
        guard result == KERN_SUCCESS else { return 0 }
        let mask: UInt = 0x0000_7FFF_FFFF_FFFF
        var n = 0
        buffer[n] = UInt(state.__pc) & mask; n += 1
        buffer[n] = UInt(state.__lr) & mask; n += 1
        var fp = UInt(state.__fp)
        while n < depth, fp >= stackLow, fp < stackHigh - 16, fp & 7 == 0 {
            let frame = UnsafePointer<UInt>(bitPattern: fp)!
            let next = frame[0]
            let ret = frame[1] & mask
            if ret == 0 { break }
            buffer[n] = ret; n += 1
            if next <= fp { break }
            fp = next
        }
        return n
    }

    /// Names each frame by its symbol, or by its image and offset.
    static func name(_ pc: UInt) -> String {
        var info = Dl_info()
        guard dladdr(UnsafeRawPointer(bitPattern: pc), &info) != 0 else { return "?" }
        if let file = info.dli_fname, String(cString: file).hasPrefix("/System/") || String(cString: file).hasPrefix("/usr/lib/") {
            return "0x" + String(pc, radix: 16)
        }
        if let symbol = info.dli_sname { return String(cString: symbol) }
        let image = info.dli_fname.map { String(cString: $0).split(separator: "/").last.map(String.init) ?? "" } ?? "?"
        return "\(image)+\(pc - UInt(bitPattern: info.dli_fbase))"
    }
}
