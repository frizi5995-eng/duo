import Foundation
import QuartzCore
import Darwin

/// Measurements for the CI performance step: time from process start to the first frame, time from tapping the
/// Wishlist tab to its first row, and dropped frames during a scrolling window. Compiled only into the performance
/// build (`DUO_TEST_HOOKS`); in the shipped app every call is an empty inline function.
/// Results go to `$DUO_DIAG_DIR/perf-probe.txt` as `key=value` lines, read by `scripts/ci/perf-report.py`.
enum PerfProbe {
    #if DUO_TEST_HOOKS
    private static var enabled: Bool { ProcessInfo.processInfo.arguments.contains("-duoPerfProbe") && directory != nil }
    private static var directory: String? { ProcessInfo.processInfo.environment["DUO_DIAG_DIR"].flatMap { $0.isEmpty ? nil : $0 } }
    private static var label: String {
        let args = ProcessInfo.processInfo.arguments
        if let i = args.firstIndex(of: "-duoPerfLabel"), i + 1 < args.count { return args[i + 1] }
        return "run"
    }
    private static var launchRecorded = false
    private static var wishlistTappedAt: CFTimeInterval?

    static func record(_ key: String, _ value: Double) {
        guard enabled, let directory else { return }
        let url = URL(fileURLWithPath: directory).appendingPathComponent("perf-probe.txt")
        let line = "\(label).\(key)=\(String(format: "%.1f", value))\n"
        if let handle = try? FileHandle(forWritingTo: url) {
            handle.seekToEndOfFile(); handle.write(Data(line.utf8)); try? handle.close()
        } else {
            try? FileManager.default.createDirectory(atPath: directory, withIntermediateDirectories: true)
            try? Data(line.utf8).write(to: url)
        }
    }

    /// Process start time from the kernel, so the launch time includes everything before `main`.
    private static func processStart() -> Date? {
        var info = kinfo_proc()
        var size = MemoryLayout<kinfo_proc>.stride
        var mib: [Int32] = [CTL_KERN, KERN_PROC, KERN_PROC_PID, getpid()]
        guard sysctl(&mib, 4, &info, &size, nil, 0) == 0 else { return nil }
        let t = info.kp_proc.p_starttime
        return Date(timeIntervalSince1970: Double(t.tv_sec) + Double(t.tv_usec) / 1_000_000)
    }

    static func firstFrame() {
        guard enabled, !launchRecorded else { return }
        launchRecorded = true
        // The next main-queue turn comes after the first frame was committed.
        DispatchQueue.main.async {
            if let start = processStart() { record("launch_ms", Date().timeIntervalSince(start) * 1000) }
        }
    }

    static func wishlistSelected() { if enabled { wishlistTappedAt = CACurrentMediaTime() } }

    static func wishRowAppeared() {
        guard let t = wishlistTappedAt else { return }
        wishlistTappedAt = nil
        DispatchQueue.main.async { record("wishlist_first_render_ms", (CACurrentMediaTime() - t) * 1000) }
    }

    /// Counts frames and hitches (frames that took longer than 1.5 refresh intervals) for a few seconds.
    final class FrameMonitor: NSObject {
        private var link: CADisplayLink?
        private var last: CFTimeInterval = 0
        private var frames = 0, hitches = 0
        private var hitchTime: CFTimeInterval = 0
        private var startedAt: CFTimeInterval = 0
        private let duration: CFTimeInterval
        init(duration: CFTimeInterval) { self.duration = duration }

        func start() {
            link = CADisplayLink(target: self, selector: #selector(tick(_:)))
            link?.add(to: .main, forMode: .common)
        }

        @objc private func tick(_ l: CADisplayLink) {
            if last == 0 { last = l.timestamp; startedAt = l.timestamp; return }
            let dt = l.timestamp - last
            let expected = max(l.targetTimestamp - l.timestamp, 1.0 / 120)
            last = l.timestamp
            frames += 1
            if dt > expected * 1.5 { hitches += 1; hitchTime += dt - expected }
            if l.timestamp - startedAt >= duration {
                l.invalidate()
                let seconds = l.timestamp - startedAt
                PerfProbe.record("frames", Double(frames))
                PerfProbe.record("hitches", Double(hitches))
                PerfProbe.record("hitch_ms_per_s", hitchTime * 1000 / seconds)
                PerfProbe.record("memory_mb", PerfProbe.footprintMB())
            }
        }
    }
    private static var monitor: FrameMonitor?

    /// Physical memory footprint of the app, as iOS counts it against its limit.
    static func footprintMB() -> Double {
        var info = task_vm_info_data_t()
        var count = mach_msg_type_number_t(MemoryLayout<task_vm_info_data_t>.size / MemoryLayout<integer_t>.size)
        let kr = withUnsafeMutablePointer(to: &info) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) { task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), $0, &count) }
        }
        return kr == KERN_SUCCESS ? Double(info.phys_footprint) / 1_048_576 : -1
    }

    /// `-duoPerfFrames <seconds> -duoPerfFramesDelay <seconds>`: measure frame pacing for a window that starts
    /// after the delay (when the test has opened the screen and begins to scroll).
    static func startFrameMonitorIfRequested() {
        let args = ProcessInfo.processInfo.arguments
        guard enabled, let i = args.firstIndex(of: "-duoPerfFrames"), i + 1 < args.count, let seconds = Double(args[i + 1]) else { return }
        var delay = 0.0
        if let d = args.firstIndex(of: "-duoPerfFramesDelay"), d + 1 < args.count { delay = Double(args[d + 1]) ?? 0 }
        DispatchQueue.main.asyncAfter(deadline: .now() + delay) {
            let m = FrameMonitor(duration: seconds)
            monitor = m
            m.start()
        }
    }
    #else
    @inline(__always) static func firstFrame() {}
    @inline(__always) static func wishlistSelected() {}
    @inline(__always) static func wishRowAppeared() {}
    @inline(__always) static func startFrameMonitorIfRequested() {}
    #endif
}
