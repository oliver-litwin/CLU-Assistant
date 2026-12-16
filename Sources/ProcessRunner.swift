import Foundation

// =============================================================================
//  ProcessRunner.swift
//  ---------------------------------------------------------------------------
//  One deadlock-free way to run a child process and collect its output.
//
//  Why this exists: the old code read stdout to EOF, then stderr to EOF, then
//  waited. If a script wrote more than ~64 KB to stderr while stdout was still
//  open, the child blocked on a full pipe and CLU waited forever. There was
//  also no timeout, so `while true` or a hung network call wedged a background
//  thread for good.
//
//  This runner:
//    • drains stdout and stderr concurrently via readabilityHandler,
//    • caps how much output it keeps in memory,
//    • terminates the child after `timeout` seconds,
//    • never waits forever on pipes held open by background grandchildren
//      (e.g. `some-daemon &`) — it takes what it has after a short grace period.
// =============================================================================

struct ProcessOutcome {
    let stdout: String
    let stderr: String
    let exitCode: Int32
    let timedOut: Bool
    let truncated: Bool
    /// Non-nil when the executable could not be launched at all.
    let launchError: String?

    /// stdout followed by stderr, the way a terminal would show it.
    var combinedOutput: String {
        var out = stdout
        if !stderr.isEmpty { out += (out.isEmpty ? "" : "\n") + stderr }
        return out
    }
}

enum ProcessRunner {
    /// Homebrew (both prefixes) + system paths. GUI apps don't inherit the
    /// login shell's PATH, so without this `python3`, `node`, `ollama` etc.
    /// installed via Homebrew are invisible.
    static let defaultPATH = "/usr/local/bin:/opt/homebrew/bin:/opt/homebrew/sbin:/usr/bin:/bin:/usr/sbin:/sbin"

    /// Runs off the main thread; safe to await from the main actor.
    static func run(executable: String,
                    arguments: [String],
                    timeout: TimeInterval = 300,
                    maxOutputBytes: Int = 1_000_000,
                    environment: [String: String]? = nil,
                    workingDirectory: String? = nil) async -> ProcessOutcome {
        await withCheckedContinuation { (continuation: CheckedContinuation<ProcessOutcome, Never>) in
            DispatchQueue.global(qos: .userInitiated).async {
                let outcome = runBlocking(executable: executable,
                                          arguments: arguments,
                                          timeout: timeout,
                                          maxOutputBytes: maxOutputBytes,
                                          environment: environment,
                                          workingDirectory: workingDirectory)
                continuation.resume(returning: outcome)
            }
        }
    }

    /// Synchronous variant. Never call this on the main thread.
    static func runBlocking(executable: String,
                            arguments: [String],
                            timeout: TimeInterval,
                            maxOutputBytes: Int,
                            environment: [String: String]? = nil,
                            workingDirectory: String? = nil) -> ProcessOutcome {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: executable)
        process.arguments = arguments

        if let environment {
            process.environment = environment
        } else {
            var env = ProcessInfo.processInfo.environment
            env["PATH"] = defaultPATH
            process.environment = env
        }
        if let workingDirectory {
            process.currentDirectoryURL = URL(fileURLWithPath: workingDirectory, isDirectory: true)
        }
        // Scripts that read stdin get EOF immediately instead of hanging.
        process.standardInput = FileHandle.nullDevice

        let outPipe = Pipe()
        let errPipe = Pipe()
        process.standardOutput = outPipe
        process.standardError = errPipe

        let outCollector = OutputCollector(cap: maxOutputBytes)
        let errCollector = OutputCollector(cap: maxOutputBytes)
        let outEOF = DispatchSemaphore(value: 0)
        let errEOF = DispatchSemaphore(value: 0)

        outPipe.fileHandleForReading.readabilityHandler = { handle in
            let chunk = handle.availableData
            if chunk.isEmpty {
                handle.readabilityHandler = nil
                outEOF.signal()
            } else {
                outCollector.append(chunk)
            }
        }
        errPipe.fileHandleForReading.readabilityHandler = { handle in
            let chunk = handle.availableData
            if chunk.isEmpty {
                handle.readabilityHandler = nil
                errEOF.signal()
            } else {
                errCollector.append(chunk)
            }
        }

        do {
            try process.run()
        } catch {
            outPipe.fileHandleForReading.readabilityHandler = nil
            errPipe.fileHandleForReading.readabilityHandler = nil
            return ProcessOutcome(stdout: "", stderr: "", exitCode: -1, timedOut: false,
                                  truncated: false, launchError: error.localizedDescription)
        }

        // Hard timeout so a hung command can't wedge CLU.
        let timedOut = AtomicFlag()
        let killer = DispatchWorkItem {
            if process.isRunning {
                timedOut.set()
                process.terminate()
            }
        }
        DispatchQueue.global(qos: .utility).asyncAfter(deadline: .now() + timeout, execute: killer)

        process.waitUntilExit()
        killer.cancel()

        // Give the readers a moment to hit EOF. If a background grandchild is
        // still holding the pipe open, stop listening and keep what we have.
        let grace = DispatchTime.now() + 2
        if outEOF.wait(timeout: grace) == .timedOut {
            outPipe.fileHandleForReading.readabilityHandler = nil
        }
        if errEOF.wait(timeout: grace) == .timedOut {
            errPipe.fileHandleForReading.readabilityHandler = nil
        }

        let stdout = String(decoding: outCollector.snapshot(), as: UTF8.self)
        let stderr = String(decoding: errCollector.snapshot(), as: UTF8.self)

        return ProcessOutcome(stdout: stdout,
                              stderr: stderr,
                              exitCode: process.terminationStatus,
                              timedOut: timedOut.isSet,
                              truncated: outCollector.wasTruncated || errCollector.wasTruncated,
                              launchError: nil)
    }
}

// MARK: - Thread-safe helpers

/// Accumulates pipe output from a background thread, up to a byte cap.
final class OutputCollector: @unchecked Sendable {
    private let lock = NSLock()
    private var data = Data()
    private var truncated = false
    private let cap: Int

    init(cap: Int) { self.cap = cap }

    func append(_ chunk: Data) {
        lock.lock()
        defer { lock.unlock() }
        let room = cap - data.count
        if room <= 0 {
            truncated = true
            return
        }
        if chunk.count > room {
            data.append(chunk.prefix(room))
            truncated = true
        } else {
            data.append(chunk)
        }
    }

    func snapshot() -> Data {
        lock.lock()
        defer { lock.unlock() }
        return data
    }

    var wasTruncated: Bool {
        lock.lock()
        defer { lock.unlock() }
        return truncated
    }
}

/// A Bool that can be flipped from one thread and read from another.
final class AtomicFlag: @unchecked Sendable {
    private let lock = NSLock()
    private var value = false

    func set() {
        lock.lock()
        value = true
        lock.unlock()
    }

    var isSet: Bool {
        lock.lock()
        defer { lock.unlock() }
        return value
    }
}
