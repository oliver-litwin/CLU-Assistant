import Foundation

// =============================================================================
//  SandboxRunner.swift
//  ---------------------------------------------------------------------------
//  Runs an approved action under the sandbox built from its capabilities.
//  Only DispatchManager.propose calls this, after the gate has decided.
//
//  • /usr/bin/sandbox-exec with the profile from SandboxProfile; if the tool
//    is missing nothing runs (fail closed).
//  • A clean environment: the app's own variables (and any secrets in them)
//    are not passed on. Shells start without startup files.
//  • A fresh temp folder per action, removed afterwards.
//  • An EgressProxy when, and only when, network hosts are granted.
// =============================================================================

struct SandboxOutcome: Sendable {
    let process: ProcessOutcome
    /// Hosts the proxy refused.
    let deniedHosts: [String]
    /// Paths the output says were refused ("Operation not permitted").
    let deniedPaths: [String]
    /// Set when the sandbox couldn't be set up at all.
    let setupError: String?
}

enum SandboxRunner {

    static let sandboxExec = "/usr/bin/sandbox-exec"

    static var isAvailable: Bool {
        FileManager.default.isExecutableFile(atPath: sandboxExec)
    }

    /// The program and arguments for a process-based action.
    static func command(for action: DispatchAction) -> (String, [String])? {
        switch action {
        case .shell(let cmd):        return ("/bin/bash", ["--noprofile", "--norc", "-c", cmd])
        case .python(let src):       return ("/usr/bin/env", ["python3", "-c", src])
        case .javascript(let src):   return ("/usr/bin/env", ["node", "-e", src])
        case .appleScript(let src):  return ("/usr/bin/osascript", ["-e", src])
        case .typeText, .click:      return nil
        }
    }

    /// The task's workspace: an empty folder in the user's temp directory,
    /// shared by the task's actions so one command can use another's files.
    static func workspace(for task: String) -> String {
        let safe = task.unicodeScalars.map { CharacterSet.alphanumerics.contains($0) || $0 == "-" ? Character($0) : "_" }
        let base = (NSTemporaryDirectory() as NSString).appendingPathComponent("clu-workspaces")
        let path = (base as NSString).appendingPathComponent(String(String(safe).prefix(64)))
        try? FileManager.default.createDirectory(atPath: path, withIntermediateDirectories: true,
                                                 attributes: [.posixPermissions: 0o700])
        return CapabilityPath.normalize(path)
    }

    static func environment(home: String, temporaryDirectory: String, proxyPort: UInt16?) -> [String: String] {
        let parent = ProcessInfo.processInfo.environment
        var env: [String: String] = [
            "PATH": ProcessRunner.defaultPATH,
            "HOME": home,
            "USER": parent["USER"] ?? NSUserName(),
            "LOGNAME": parent["LOGNAME"] ?? NSUserName(),
            "SHELL": "/bin/bash",
            "LANG": parent["LANG"] ?? "en_GB.UTF-8",
            "TMPDIR": temporaryDirectory + "/",
            "TERM": "dumb",
            "PYTHONDONTWRITEBYTECODE": "1",
            "GIT_TERMINAL_PROMPT": "0",
            "CLU_SANDBOX": "1",
        ]
        if let proxyPort {
            let url = "http://127.0.0.1:\(proxyPort)"
            for key in ["HTTP_PROXY", "HTTPS_PROXY", "ALL_PROXY", "http_proxy", "https_proxy", "all_proxy",
                        "npm_config_proxy", "npm_config_https_proxy"] {
                env[key] = url
            }
            env["NO_PROXY"] = ""
            env["no_proxy"] = ""
            env["NODE_USE_ENV_PROXY"] = "1"
        }
        return env
    }

    static func run(_ action: DispatchAction,
                    capabilities: Set<Capability>,
                    workspace: String,
                    timeout: TimeInterval = 300) async -> SandboxOutcome {
        guard isAvailable else {
            return failed("macOS's sandbox tool (\(sandboxExec)) is missing, so CLU won't run commands.")
        }
        guard let command = command(for: action) else {
            return failed("This action doesn't run as a process.")
        }
        let (program, arguments) = command

        // Fresh temp folder for this action.
        let temp = CapabilityPath.normalize((workspace as NSString).appendingPathComponent(".tmp-\(UUID().uuidString)"))
        do {
            try FileManager.default.createDirectory(atPath: temp, withIntermediateDirectories: true,
                                                    attributes: [.posixPermissions: 0o700])
        } catch {
            return failed("CLU couldn't create a temporary folder: \(error.localizedDescription)")
        }
        defer { try? FileManager.default.removeItem(atPath: temp) }

        // Network: a proxy that passes granted hosts only.
        let hosts = capabilities.compactMap { capability -> String? in
            if case .network(let host) = capability { return host }
            return nil
        }
        var proxy: EgressProxy? = nil
        if !hosts.isEmpty {
            let p = EgressProxy(allowedHosts: hosts)
            do { try p.start() } catch { return failed(error.localizedDescription) }
            proxy = p
        }
        defer { proxy?.stop() }

        let profile = SandboxProfile.make(capabilities: capabilities, temporaryDirectory: temp, proxyPort: proxy?.port)
        let workingDirectory = capabilities.sorted { $0.sortKey < $1.sortKey }.compactMap { capability -> String? in
            if case .shell(let dir) = capability { return dir }
            return nil
        }.first ?? temp

        let outcome = await ProcessRunner.run(executable: sandboxExec,
                                              arguments: ["-p", profile, program] + arguments,
                                              timeout: timeout,
                                              environment: environment(home: CapabilityPath.home,
                                                                       temporaryDirectory: temp,
                                                                       proxyPort: proxy?.port),
                                              workingDirectory: workingDirectory)
        return SandboxOutcome(process: outcome,
                              deniedHosts: proxy?.deniedHosts ?? [],
                              deniedPaths: deniedPaths(in: outcome.combinedOutput),
                              setupError: nil)
    }

    private static func failed(_ why: String) -> SandboxOutcome {
        SandboxOutcome(process: ProcessOutcome(stdout: "", stderr: "", exitCode: -1, timedOut: false,
                                               truncated: false, launchError: why),
                       deniedHosts: [], deniedPaths: [], setupError: why)
    }

    /// Paths named in "Operation not permitted" errors, the sandbox's refusal.
    static func deniedPaths(in output: String) -> [String] {
        let patterns = [
            "(/[^\\s:'\"]+)['\"]?: Operation not permitted",
            "Operation not permitted: '(/[^']+)'",
            "Operation not permitted: \"(/[^\"]+)\"",
            "EPERM: operation not permitted, [a-z]+ '(/[^']+)'",
        ]
        var paths: [String] = []
        for pattern in patterns {
            for path in CapabilityInference.captures(pattern, in: output) where !paths.contains(path) {
                paths.append(path)
            }
        }
        return paths
    }
}
