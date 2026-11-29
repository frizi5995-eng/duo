#if DEBUG
import Foundation
import Darwin

/// Test-only diagnostics (Debug builds; switched on by the DUO_DIAG_DIR environment variable that UI tests pass).
/// When the main thread stops answering for several seconds, its call stack is written to a file in that folder,
/// so a stall seen on CI can be traced to a line of code instead of being guessed at.
/// It is not compiled into the release IPA.
enum HangWatchdog {
    private static var fileDescriptor: Int32 = -1
    private static let frames = UnsafeMutablePointer<UnsafeMutableRawPointer?>.allocate(capacity: 128)

    /// Runs on the stalled main thread (delivered with pthread_kill) and prints where it is.
    private static let dumpStack: @convention(c) (Int32) -> Void = { _ in
        let count = backtrace(HangWatchdog.frames, 128)
        backtrace_symbols_fd(HangWatchdog.frames, count, HangWatchdog.fileDescriptor)
    }

    /// Call once from the main thread at launch.
    static func startIfRequested() {
        guard let directory = ProcessInfo.processInfo.environment["DUO_DIAG_DIR"], !directory.isEmpty else { return }
        let path = directory + "/hang-\(getpid()).txt"
        let mainThread = pthread_self()
        signal(SIGUSR2, dumpStack)

        let thread = Thread {
            var episodes = 0
            while episodes < 4 {
                let answered = DispatchSemaphore(value: 0)
                DispatchQueue.main.async { answered.signal() }
                if answered.wait(timeout: .now() + 6) == .timedOut {
                    episodes += 1
                    if fileDescriptor < 0 { fileDescriptor = open(path, O_WRONLY | O_CREAT | O_APPEND, 0o644) }
                    guard fileDescriptor >= 0 else { return }
                    // Three samples a few seconds apart tell a blocked thread from a busy loop.
                    for sample in 1...3 {
                        log("\n=== main thread unresponsive > 6 s — episode \(episodes), sample \(sample), \(Date()) ===\n")
                        pthread_kill(mainThread, SIGUSR2)
                        Thread.sleep(forTimeInterval: 3)
                    }
                    answered.wait()
                    log("--- responsive again at \(Date()) ---\n")
                }
                Thread.sleep(forTimeInterval: 1)
            }
        }
        thread.name = "duo.hang-watchdog"
        thread.qualityOfService = .userInitiated
        thread.start()
    }

    private static func log(_ text: String) {
        text.withCString { pointer in
            _ = write(fileDescriptor, pointer, strlen(pointer))
        }
    }
}
#endif
