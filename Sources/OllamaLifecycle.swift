import Foundation

// =============================================================================
//  OllamaLifecycle.swift
//  ---------------------------------------------------------------------------
//  Starts `ollama serve` when CLU launches (if it isn't already running) and
//  stops it on quit — but ONLY if CLU was the one that started it.
//
//  The old code ran `pkill -x ollama` on quit unconditionally, which also
//  killed an Ollama you'd started yourself (or the Ollama.app menu-bar server)
//  and anything else mid-request against it.
// =============================================================================

final class OllamaLifecycle: @unchecked Sendable {
    static let shared = OllamaLifecycle()

    private let lock = NSLock()
    private var ownedProcess: Process?

    private init() {}

    /// Well-known install locations (Homebrew arm64, Homebrew x86, Ollama.app).
    static func locateBinary() -> String? {
        [
            "/opt/homebrew/bin/ollama",
            "/usr/local/bin/ollama",
            "/Applications/Ollama.app/Contents/Resources/ollama"
        ].first { FileManager.default.isExecutableFile(atPath: $0) }
    }

    /// Launches `ollama serve` if no `ollama` process is running.
    func startIfNeeded() async {
        let check = await ProcessRunner.run(executable: "/usr/bin/pgrep",
                                            arguments: ["-x", "ollama"],
                                            timeout: 5)
        if check.exitCode == 0 { return }  // already running — not ours, never stop it

        guard let binary = Self.locateBinary() else { return }

        let process = Process()
        process.executableURL = URL(fileURLWithPath: binary)
        process.arguments = ["serve"]
        process.standardInput = FileHandle.nullDevice
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice

        do {
            try process.run()
            lock.withLock { ownedProcess = process }
        } catch {
            // Ollama missing or not launchable — chat will surface a clear error.
        }
    }

    /// Stops the server only if this CLU session started it. Bounded wait so
    /// quitting CLU can never hang on a stuck Ollama.
    func stopIfOwned() {
        let process: Process? = lock.withLock {
            let p = ownedProcess
            ownedProcess = nil
            return p
        }

        guard let process, process.isRunning else { return }
        process.terminate()
        let deadline = Date().addingTimeInterval(2)
        while process.isRunning && Date() < deadline {
            usleep(50_000)
        }
    }
}

// MARK: - Locality

extension OllamaService {
    /// True when `urlString` points at this Mac (loopback). Anything else means
    /// chats are sent over the network to another machine.
    static func isLocal(urlString: String) -> Bool {
        let trimmed = urlString.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return true }   // empty falls back to the default, which is local
        guard let host = URL(string: trimmed)?.host?.lowercased() else { return false }
        return host == "localhost" || host == "127.0.0.1" || host == "::1" || host.hasPrefix("127.")
    }
}
