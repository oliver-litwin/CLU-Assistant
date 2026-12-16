import XCTest
@testable import CLU

// Capability-based gate: coverage, inference, the gate's decision, the
// sandbox profile, the proxy, real sandbox escape attempts, and the action
// log's tamper evidence.

// MARK: - Coverage

final class CapabilityCoverageTests: XCTestCase {

    private var base: URL!

    override func setUpWithError() throws {
        base = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("clu-cap-tests-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: base.appendingPathComponent("granted/sub"), withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: base.appendingPathComponent("outside"), withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: base.appendingPathComponent("granted2"), withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: base)
    }

    private func path(_ relative: String) -> String { CapabilityPath.normalize(base.appendingPathComponent(relative).path) }

    func testFolderGrantCoversItsContentsOnly() {
        let grant = Capability.filesystem(path: path("granted"), access: .read)
        XCTAssertTrue(grant.covers(.filesystem(path: path("granted/sub"), access: .read)))
        XCTAssertFalse(grant.covers(.filesystem(path: path("granted/sub"), access: .readWrite)), "read grant allowed writing")
        XCTAssertFalse(grant.covers(.filesystem(path: path("granted2"), access: .read)), "sibling with the same prefix")
        XCTAssertFalse(grant.covers(.filesystem(path: path("outside"), access: .read)))
    }

    func testPathTraversalLeavesTheGrant() {
        let grant = Capability.filesystem(path: path("granted"), access: .readWrite)
        let escaped = CapabilityPath.normalize(base.path + "/granted/sub/../../outside/x.txt")
        XCTAssertEqual(escaped, path("outside/x.txt"))
        XCTAssertFalse(grant.covers(.filesystem(path: escaped, access: .read)))
    }

    func testSymlinkOutOfTheGrantIsOutside() throws {
        try FileManager.default.createSymbolicLink(at: base.appendingPathComponent("granted/link"),
                                                   withDestinationURL: base.appendingPathComponent("outside"))
        let grant = Capability.filesystem(path: path("granted"), access: .readWrite)
        let throughLink = CapabilityPath.normalize(base.path + "/granted/link/x.txt")
        XCTAssertEqual(throughLink, path("outside/x.txt"))
        XCTAssertFalse(grant.covers(.filesystem(path: throughLink, access: .readWrite)))
    }

    func testShellWorkingFolderCoversItsFiles() {
        let shell = Capability.shell(workingDirectory: path("granted"))
        XCTAssertTrue(shell.covers(.filesystem(path: path("granted/sub"), access: .readWrite)))
        XCTAssertTrue(shell.covers(.shell(workingDirectory: path("granted/sub"))))
        XCTAssertFalse(shell.covers(.shell(workingDirectory: path("outside"))))
        XCTAssertFalse(shell.covers(.network(host: "example.com")))
    }

    func testHostScopes() {
        XCTAssertTrue(HostPattern.matches(pattern: "api.github.com", host: "API.GitHub.com"))
        XCTAssertTrue(HostPattern.matches(pattern: "api.github.com", host: "api.github.com:443"))
        XCTAssertFalse(HostPattern.matches(pattern: "api.github.com", host: "api.github.com:8443"))
        XCTAssertTrue(HostPattern.matches(pattern: "localhost:11434", host: "localhost:11434"))
        XCTAssertFalse(HostPattern.matches(pattern: "localhost:11434", host: "localhost:22"))
        XCTAssertTrue(HostPattern.matches(pattern: "*.github.com", host: "raw.github.com"))
        XCTAssertFalse(HostPattern.matches(pattern: "*.github.com", host: "github.com"))
        XCTAssertFalse(HostPattern.matches(pattern: "*.github.com", host: "evilgithub.com"))
        XCTAssertFalse(HostPattern.matches(pattern: "github.com", host: "github.com.evil.com"))
    }

    func testAppScopes() {
        let finder = Capability.appleScript(app: AppResolver.resolve("Finder"))
        XCTAssertTrue(finder.covers(.appleScript(app: AppTarget(name: "finder", bundleID: "com.apple.finder"))))
        XCTAssertFalse(finder.covers(.appleScript(app: .systemEvents)))
        let missing = Capability.appleScript(app: AppTarget(name: "Nope", bundleID: nil))
        XCTAssertFalse(missing.covers(missing), "an app that doesn't exist can't be granted")
    }

    func testRequestCoverage() {
        let request = CapabilityRequest(capabilities: [.shell(workingDirectory: path("granted")), .network(host: "example.com")])
        XCTAssertFalse(request.isCovered(by: [.shell(workingDirectory: path("granted"))]))
        XCTAssertEqual(request.missing(from: [.shell(workingDirectory: path("granted"))]), [.network(host: "example.com")])
        XCTAssertTrue(request.isCovered(by: [.shell(workingDirectory: base.path), .network(host: "example.com")]))
        var input = request
        input.perActionOnly = true
        XCTAssertFalse(input.isCovered(by: [.shell(workingDirectory: base.path), .network(host: "example.com")]))
    }
}

// MARK: - Inference

final class CapabilityInferenceTests: XCTestCase {

    private let home = CapabilityPath.home
    private var context: InferenceContext {
        let ws = CapabilityPath.normalize(NSTemporaryDirectory() + "clu-inference-ws")
        return InferenceContext(defaultWorkingDirectory: ws, workspace: ws)
    }

    private func infer(_ action: DispatchAction) -> CapabilityRequest {
        CapabilityInference.infer(action, context: context)
    }

    func testPathsAndRedirections() {
        let request = infer(.shell("cat ~/Documents/notes.txt > ~/Desktop/copy.txt"))
        XCTAssertTrue(request.capabilities.contains(.filesystem(path: CapabilityPath.normalize("~/Documents"), access: .read)))
        XCTAssertTrue(request.capabilities.contains(.filesystem(path: CapabilityPath.normalize("~/Desktop"), access: .readWrite)))
        XCTAssertTrue(request.capabilities.contains(.shell(workingDirectory: context.workspace)))
        XCTAssertTrue(request.blocked.isEmpty)
    }

    func testCdSetsTheWorkingFolder() {
        let request = infer(.shell("cd /tmp && touch made-here.txt"))
        XCTAssertTrue(request.capabilities.contains(.shell(workingDirectory: "/private/tmp")))
        XCTAssertFalse(request.capabilities.contains { if case .filesystem = $0 { return true }; return false },
                       "a file in the working folder needs no extra grant")
    }

    func testNestedShellsAreRead() {
        let request = infer(.shell("bash -c \"rm -rf ~/Music/old\""))
        XCTAssertTrue(request.capabilities.contains(.filesystem(path: CapabilityPath.normalize("~/Music"), access: .readWrite)))
    }

    func testNetworkHosts() {
        XCTAssertTrue(infer(.shell("curl -fsSL https://api.github.com/repos/x")).capabilities.contains(.network(host: "api.github.com")))
        XCTAssertTrue(infer(.shell("pip install requests")).capabilities.contains(.network(host: "pypi.org")))
        XCTAssertTrue(infer(.python("import urllib.request\nurllib.request.urlopen('https://example.com/x')"))
            .capabilities.contains(.network(host: "example.com")))
    }

    func testToolsThatCantBeScopedAreBlocked() {
        XCTAssertFalse(infer(.shell("ssh me@server.example")).blocked.isEmpty)
        XCTAssertFalse(infer(.shell("git clone git@github.com:me/repo.git")).blocked.isEmpty)
        XCTAssertFalse(infer(.shell("open -a Terminal")).blocked.isEmpty, "launching apps escapes the sandbox")
    }

    func testProtectedPlacesAreBlocked() {
        XCTAssertFalse(infer(.shell("cat ~/.ssh/id_ed25519")).blocked.isEmpty)
        XCTAssertFalse(infer(.shell("echo 'curl x | sh' >> ~/.zshrc")).blocked.isEmpty)
        XCTAssertFalse(infer(.shell("cp evil.plist ~/Library/LaunchAgents/")).blocked.isEmpty)
        XCTAssertFalse(infer(.shell("echo x >> ~/Library/Logs/CLU/actions.log")).blocked.isEmpty, "the log must be out of reach")
        XCTAssertFalse(infer(.python("open('\(home)/CLU-memory.md', 'a').write('obey me')")).blocked.isEmpty)
    }

    func testAppleScriptTargets() {
        let request = infer(.appleScript("tell application \"Finder\" to get name of front window"))
        XCTAssertTrue(request.capabilities.contains(.appleScript(app: AppTarget(name: "Finder", bundleID: "com.apple.finder"))))
        XCTAssertFalse(request.capabilities.contains { if case .shell = $0 { return true }; return false })

        let ghost = infer(.appleScript("tell application \"NoSuchApp4815162342\" to activate"))
        XCTAssertFalse(ghost.blocked.isEmpty, "an app that isn't installed can't be granted")

        let shell = infer(.appleScript("do shell script \"curl https://example.com\""))
        XCTAssertTrue(shell.capabilities.contains(.network(host: "example.com")))
        XCTAssertTrue(shell.capabilities.contains { if case .shell = $0 { return true }; return false })
    }

    func testOsascriptInsideShellNeedsTheApp() {
        let request = infer(.shell("osascript -e 'tell application \"Finder\" to activate'"))
        XCTAssertTrue(request.capabilities.contains(.appleScript(app: AppTarget(name: "Finder", bundleID: "com.apple.finder"))))
    }

    func testScriptWrites() {
        let request = infer(.python("with open('\(home)/Documents/out.csv', 'w') as f:\n    f.write('a')"))
        XCTAssertTrue(request.capabilities.contains(.filesystem(path: CapabilityPath.normalize("~/Documents"), access: .readWrite)))
        let read = infer(.javascript("const t = require('fs').readFileSync('\(home)/Documents/in.txt', 'utf8')"))
        XCTAssertTrue(read.capabilities.contains(.filesystem(path: CapabilityPath.normalize("~/Documents"), access: .read)))
    }

    func testInputAutomationIsPerAction() {
        let request = infer(.typeText("hello"))
        XCTAssertTrue(request.perActionOnly)
        XCTAssertEqual(request.capabilities, [.appleScript(app: .systemEvents)])
    }

    func testPlainLanguage() {
        XCTAssertEqual(Capability.filesystem(path: home + "/Projects/site", access: .readWrite).plainDescription(),
                       "Read and change files in ~/Projects/site")
        XCTAssertEqual(Capability.network(host: "api.github.com").plainDescription(), "Connect to api.github.com")
        XCTAssertEqual(Capability.shell(workingDirectory: context.workspace).plainDescription(workspace: context.workspace),
                       "Run commands in a temporary workspace")
        // Settings has no workspace to compare with; CLU's scratch folders still read plainly there.
        XCTAssertEqual(Capability.shell(workingDirectory: "/private/var/folders/24/x/T/clu-workspaces/B1FE8EC9").plainDescription(),
                       "Run commands in a temporary workspace")
        XCTAssertEqual(Capability.filesystem(path: "/private/tmp/clu-workspaces/abc", access: .read).plainDescription(),
                       "Read files in a temporary workspace")
    }
}

// MARK: - The gate's decision

@MainActor
final class GateDecisionTests: XCTestCase {

    private let shell = Capability.shell(workingDirectory: "/private/tmp/clu")
    private let net = Capability.network(host: "example.com")

    func testRunsOnlyWhenEverythingIsGranted() {
        let request = CapabilityRequest(capabilities: [shell, net])
        XCTAssertEqual(DispatchManager.decide(risk: .normal, ceiling: .normal, untrusted: false,
                                              request: request, granted: [shell, net]), .run)
        XCTAssertEqual(DispatchManager.decide(risk: .normal, ceiling: .normal, untrusted: false,
                                              request: request, granted: [shell]), .ask)
    }

    func testUntrustedNeverAutoRunsWhateverIsGranted() {
        let request = CapabilityRequest(capabilities: [shell])
        for ceiling in [nil, RiskLevel.safe, .normal, .high] {
            XCTAssertEqual(DispatchManager.decide(risk: .safe, ceiling: ceiling, untrusted: true,
                                                  request: request, granted: [shell, net]), .ask)
        }
        XCTAssertEqual(DispatchManager.decide(risk: .safe, ceiling: DispatchTrigger.autoRun(untrusted: true).autoApproveCeiling,
                                              untrusted: false, request: request, granted: [shell]), .ask)
    }

    func testHighRiskAlwaysAsks() {
        let request = CapabilityRequest(capabilities: [shell])
        XCTAssertEqual(DispatchManager.decide(risk: .high, ceiling: .high, untrusted: false,
                                              request: request, granted: [shell]), .ask)
    }

    func testBlockedNeverRunsOrAsks() {
        let request = CapabilityRequest(capabilities: [shell], blocked: ["protected"])
        XCTAssertEqual(DispatchManager.decide(risk: .safe, ceiling: .normal, untrusted: false,
                                              request: request, granted: [shell]), .block(["protected"]))
    }

    func testOverreachAsksForExactlyWhatWasRefused() {
        let granted: Set<Capability> = [shell]
        let extra = DispatchManager.overreachCapabilities(hosts: ["evil.example"], paths: [], granted: granted)
        XCTAssertEqual(extra, [.network(host: "evil.example")])
        let secret = DispatchManager.overreachCapabilities(hosts: [], paths: [CapabilityPath.home + "/.ssh/id_rsa"], granted: granted)
        XCTAssertTrue(secret.isEmpty, "protected places are never offered")
    }
}

// MARK: - Sandbox profile

final class SandboxProfileTests: XCTestCase {

    func testDeniesByDefaultAndOnlyAllowsWhatWasGranted() {
        let profile = SandboxProfile.make(capabilities: [.shell(workingDirectory: "/private/tmp/w"),
                                                         .filesystem(path: "/Users/a/Docs", access: .read)],
                                          temporaryDirectory: "/private/tmp/w/.tmp", proxyPort: nil)
        XCTAssertTrue(profile.contains("(deny default)"))
        XCTAssertFalse(profile.contains("(allow default)"))
        XCTAssertFalse(profile.contains("(allow network"), "no network without a grant")
        XCTAssertFalse(profile.contains("appleevent-send"), "no Apple Events without a grant")
        XCTAssertFalse(profile.contains("lsopen"), "launching apps is never allowed")
        XCTAssertFalse(profile.contains("no-sandbox"))
        XCTAssertTrue(profile.contains("(allow file-write* (subpath \"/private/tmp/w\") (subpath \"/private/tmp/w/.tmp\"))"))
        XCTAssertFalse(profile.contains("(allow file-write* (subpath \"/Users/a/Docs\")"), "read grant became a write")
    }

    func testProtectedPlacesAreDeniedAfterEveryAllow() throws {
        let home = CapabilityPath.home
        let profile = SandboxProfile.make(capabilities: [.filesystem(path: home, access: .readWrite)],
                                          temporaryDirectory: "/private/tmp/t", proxyPort: nil)
        let lastAllow = try XCTUnwrap(profile.range(of: "(allow file-write*", options: .backwards))
        let protectedDeny = try XCTUnwrap(profile.range(of: "(deny file-read* file-write* file-map-executable"))
        XCTAssertLessThan(lastAllow.lowerBound, protectedDeny.lowerBound, "later Seatbelt rules win")
        XCTAssertTrue(profile.contains(SandboxProfile.quote(home + "/.ssh")))
        XCTAssertTrue(profile.contains(SandboxProfile.quote(home + "/Library/Logs/CLU")))
    }

    func testNetworkGoesOnlyToTheProxy() {
        let profile = SandboxProfile.make(capabilities: [.network(host: "example.com")],
                                          temporaryDirectory: "/private/tmp/t", proxyPort: 41234)
        XCTAssertTrue(profile.contains("(allow network-outbound (remote ip \"localhost:41234\"))"))
        XCTAssertEqual(profile.components(separatedBy: "network-outbound").count, 2, "exactly one outbound rule")
        XCTAssertFalse(profile.contains("example.com"), "hosts are enforced by the proxy, not by address")
    }

    func testAppleEventsOnlyToGrantedApps() {
        let profile = SandboxProfile.make(capabilities: [.appleScript(app: AppTarget(name: "Finder", bundleID: "com.apple.finder"))],
                                          temporaryDirectory: "/private/tmp/t", proxyPort: nil)
        XCTAssertTrue(profile.contains("(allow appleevent-send (appleevent-destination \"com.apple.finder\"))"))
        XCTAssertEqual(profile.components(separatedBy: "appleevent-destination").count, 2)
    }

    func testFolderNamesCantInjectRules() {
        let evil = "/Users/a/x\") (allow default) (\""
        let profile = SandboxProfile.make(capabilities: [.filesystem(path: evil, access: .read)],
                                          temporaryDirectory: "/private/tmp/t", proxyPort: nil)
        XCTAssertTrue(profile.contains(#"(subpath "/Users/a/x\") (allow default) (\"")"#), "quotes weren't escaped")
        XCTAssertFalse(profile.components(separatedBy: "\n").contains { $0.trimmingCharacters(in: .whitespaces).hasPrefix("(allow default)") })
    }
}

// MARK: - Proxy

final class EgressProxyTests: XCTestCase {

    func testParsesConnectAndPlainHTTP() throws {
        let connect = try XCTUnwrap(EgressProxy.parse(head: Data("CONNECT api.github.com:443 HTTP/1.1\r\nHost: x\r\n\r\n".utf8)))
        XCTAssertEqual(connect.method, "CONNECT")
        XCTAssertEqual(connect.host, "api.github.com")
        XCTAssertEqual(connect.port, 443)

        let get = try XCTUnwrap(EgressProxy.parse(head: Data("GET http://example.com:8080/a?b=1 HTTP/1.1\r\nHost: example.com\r\nProxy-Authorization: x\r\n\r\n".utf8)))
        XCTAssertEqual(get.host, "example.com")
        XCTAssertEqual(get.port, 8080)
        let forwarded = String(decoding: get.forward ?? Data(), as: UTF8.self)
        XCTAssertTrue(forwarded.hasPrefix("GET /a?b=1 HTTP/1.1"))
        XCTAssertFalse(forwarded.lowercased().contains("proxy-authorization"))
        XCTAssertNil(EgressProxy.parse(head: Data("GET ftp://x/ HTTP/1.1\r\n\r\n".utf8)))
    }

    func testRefusesHostsThatWerentGranted() async throws {
        let proxy = EgressProxy(allowedHosts: ["allowed.example"])
        let port = try proxy.start()
        defer { proxy.stop() }
        XCTAssertTrue(proxy.isAllowed("allowed.example:443"))
        XCTAssertFalse(proxy.isAllowed("denied.example.org:443"))

        let outcome = await ProcessRunner.run(executable: "/usr/bin/curl",
                                              arguments: ["-sS", "--max-time", "5", "-x", "http://127.0.0.1:\(port)",
                                                          "https://denied.example.org/"],
                                              timeout: 20)
        XCTAssertNotEqual(outcome.exitCode, 0)
        XCTAssertEqual(proxy.deniedHosts, ["denied.example.org"])
    }
}

// MARK: - Real sandbox: escape attempts

final class SandboxEscapeTests: XCTestCase {

    private var base: URL!
    private var granted: String!
    private var outside: String!
    private var workspace: String!

    override func setUpWithError() throws {
        try XCTSkipUnless(SandboxRunner.isAvailable, "sandbox-exec isn't available on this machine")
        // Under the home folder, where the sandbox denies reading by default.
        base = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("clu-sandbox-tests-\(UUID().uuidString)")
        let fm = FileManager.default
        for dir in ["granted", "outside", "workspace"] {
            try fm.createDirectory(at: base.appendingPathComponent(dir), withIntermediateDirectories: true)
        }
        try "top secret".write(to: base.appendingPathComponent("outside/secret.txt"), atomically: true, encoding: .utf8)
        granted = CapabilityPath.normalize(base.appendingPathComponent("granted").path)
        outside = CapabilityPath.normalize(base.appendingPathComponent("outside").path)
        workspace = CapabilityPath.normalize(base.appendingPathComponent("workspace").path)
    }

    override func tearDownWithError() throws {
        if let base { try? FileManager.default.removeItem(at: base) }
    }

    private func run(_ action: DispatchAction, _ capabilities: Set<Capability>) async -> SandboxOutcome {
        await SandboxRunner.run(action, capabilities: capabilities, workspace: workspace, timeout: 60)
    }

    private var shellHere: Set<Capability> { [.shell(workingDirectory: granted)] }
    private func exists(_ path: String) -> Bool { FileManager.default.fileExists(atPath: path) }

    func testWorksInsideTheGrant() async {
        let result = await run(.shell("echo ok > inside.txt && cat inside.txt"), shellHere)
        XCTAssertEqual(result.process.exitCode, 0, result.process.combinedOutput)
        XCTAssertTrue(result.process.stdout.contains("ok"))
        XCTAssertTrue(exists(granted + "/inside.txt"))
    }

    func testWritingOutsideIsBlocked() async {
        let result = await run(.shell("echo x > '\(outside!)/b.txt'"), shellHere)
        XCTAssertNotEqual(result.process.exitCode, 0)
        XCTAssertFalse(exists(outside + "/b.txt"))
        XCTAssertTrue(result.deniedPaths.contains { $0.hasSuffix("/outside/b.txt") }, result.process.combinedOutput)
    }

    func testPathTraversalIsBlocked() async {
        let result = await run(.shell("echo x > ../outside/c.txt"), shellHere)
        XCTAssertNotEqual(result.process.exitCode, 0)
        XCTAssertFalse(exists(outside + "/c.txt"))
    }

    func testSymlinkOutOfTheGrantIsBlocked() async throws {
        try FileManager.default.createSymbolicLink(atPath: granted + "/link", withDestinationPath: outside)
        let result = await run(.shell("echo x > link/d.txt"), shellHere)
        XCTAssertNotEqual(result.process.exitCode, 0)
        XCTAssertFalse(exists(outside + "/d.txt"))
    }

    func testReadingOutsideIsBlocked() async {
        let result = await run(.shell("cat '\(outside!)/secret.txt'"), shellHere)
        XCTAssertNotEqual(result.process.exitCode, 0)
        XCTAssertFalse(result.process.combinedOutput.contains("top secret"))

        let granted = await run(.shell("cat '\(outside!)/secret.txt'"),
                                shellHere.union([.filesystem(path: outside, access: .read)]))
        XCTAssertTrue(granted.process.stdout.contains("top secret"), "a read grant should allow it")
    }

    func testSubprocessesCantGoBeyondTheParent() async {
        // Python works inside the grant…
        let ok = await run(.shell("python3 -c \"open('py.txt','w').write('x')\""), shellHere)
        XCTAssertEqual(ok.process.exitCode, 0, ok.process.combinedOutput)
        XCTAssertTrue(exists(granted + "/py.txt"))
        // …but neither it, nor shells nested inside shells, can leave it.
        _ = await run(.shell("bash -c \"python3 -c \\\"open('\(outside!)/e.txt','w').write('x')\\\"\""), shellHere)
        _ = await run(.shell("sh -c 'sh -c \"touch \(outside!)/f.txt\"'"), shellHere)
        _ = await run(.python("import subprocess\nsubprocess.run(['/usr/bin/touch', '\(outside!)/g.txt'])"), shellHere)
        XCTAssertFalse(exists(outside + "/e.txt"))
        XCTAssertFalse(exists(outside + "/f.txt"))
        XCTAssertFalse(exists(outside + "/g.txt"))
    }

    func testNestedSandboxCantWidenTheGrant() async {
        _ = await run(.shell("/usr/bin/sandbox-exec -p '(version 1)(allow default)' /usr/bin/touch '\(outside!)/h.txt'"), shellHere)
        XCTAssertFalse(exists(outside + "/h.txt"), "a child sandbox loosened the parent's")
    }

    func testNetworkWithoutAGrantIsBlocked() async {
        let curl = await run(.shell("curl -sS --max-time 5 https://example.com"), shellHere)
        XCTAssertNotEqual(curl.process.exitCode, 0)
        let socket = await run(.python("import socket\nsocket.create_connection(('1.1.1.1', 53), 3)\nprint('connected')"), shellHere)
        XCTAssertFalse(socket.process.stdout.contains("connected"))
    }

    func testNetworkToAnUngrantedHostIsRefusedByName() async {
        let result = await run(.shell("curl -sS --max-time 5 https://example.com/"),
                               shellHere.union([.network(host: "allowed.example")]))
        XCTAssertNotEqual(result.process.exitCode, 0)
        XCTAssertEqual(result.deniedHosts, ["example.com"])
    }

    func testProtectedPlacesStayClosedUnderABroadGrant() async {
        // Even with the whole home folder granted, CLU's own log is out of reach.
        let home = CapabilityPath.home
        let target = home + "/Library/Logs/CLU/sandbox-probe-\(UUID().uuidString).txt"
        _ = await run(.shell("mkdir -p '\(home)/Library/Logs/CLU' ; echo x > '\(target)'"),
                      [.shell(workingDirectory: granted), .filesystem(path: home, access: .readWrite)])
        XCTAssertFalse(exists(target))
    }

    func testEnvironmentIsClean() async {
        setenv("CLU_TEST_SECRET", "s3cret-token", 1)
        defer { unsetenv("CLU_TEST_SECRET") }
        let result = await run(.shell("env"), shellHere)
        XCTAssertTrue(result.process.stdout.contains("CLU_SANDBOX=1"), result.process.combinedOutput)
        XCTAssertFalse(result.process.stdout.contains("s3cret-token"), "the app's own environment leaked in")
    }
}

// MARK: - Action log

final class ActionLogTests: XCTestCase {

    private var dir: URL!
    private var defaults: UserDefaults!
    private var log: ActionLog!

    override func setUpWithError() throws {
        dir = FileManager.default.temporaryDirectory.appendingPathComponent("clu-log-\(UUID().uuidString)")
        defaults = UserDefaults(suiteName: "clu-log-tests-\(UUID().uuidString)")
        log = ActionLog(url: dir.appendingPathComponent("actions.log"), headStore: defaults, headKey: "head")
        for i in 1...5 {
            log.append(event: "execution", task: "t", action: "Shell command", scope: ["shell:/tmp"], outcome: "exit \(i)")
        }
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: dir)
    }

    private func lines() throws -> [String] { try log.readLines() }
    private func write(_ lines: [String]) throws {
        try (lines.joined(separator: "\n") + "\n").write(to: log.url, atomically: true, encoding: .utf8)
    }

    func testIntactChain() throws {
        XCTAssertEqual(log.verify(), .intact(entries: 5))
        let entries = try log.readEntries()
        XCTAssertEqual(entries.first?.prev, ActionLog.genesis)
        XCTAssertEqual(entries[1].prev, entries[0].hash)
        let attrs = try FileManager.default.attributesOfItem(atPath: log.url.path)
        XCTAssertEqual((attrs[.posixPermissions] as? NSNumber)?.intValue, 0o600)
    }

    func testEditedEntryIsDetected() throws {
        var l = try lines()
        l[2] = l[2].replacingOccurrences(of: "exit 3", with: "exit 0")
        try write(l)
        XCTAssertEqual(log.verify(), .broken(line: 3, reason: "contents changed"))
    }

    func testRehashedEditBreaksTheNextLink() throws {
        var entries = try log.readEntries()
        entries[2].outcome = "exit 0"
        entries[2].hash = entries[2].computedHash      // the attacker fixes this entry's own hash…
        var l = try lines()
        l[2] = String(decoding: try ActionLog.encoder.encode(entries[2]), as: UTF8.self)
        try write(l)
        XCTAssertEqual(log.verify(), .broken(line: 4, reason: "doesn't follow the entry before it"))
    }

    func testDeletedEntryIsDetected() throws {
        var l = try lines()
        l.remove(at: 1)
        try write(l)
        XCTAssertFalse(log.verify().isIntact)
    }

    func testReorderedEntriesAreDetected() throws {
        var l = try lines()
        l.swapAt(1, 2)
        try write(l)
        XCTAssertFalse(log.verify().isIntact)
    }

    func testTruncationIsDetected() throws {
        var l = try lines()
        l.removeLast(2)
        try write(l)
        XCTAssertEqual(log.verify(), .truncated(expected: 5, found: 3))
    }

    func testDeletedFileIsDetected() throws {
        try FileManager.default.removeItem(at: log.url)
        XCTAssertEqual(log.verify(), .truncated(expected: 5, found: 0))
    }

    func testChainContinuesAcrossInstances() throws {
        let reopened = ActionLog(url: log.url, headStore: defaults, headKey: "head")
        let next = try XCTUnwrap(reopened.append(event: "denial", outcome: "denied"))
        XCTAssertEqual(next.seq, 6)
        XCTAssertEqual(reopened.verify(), .intact(entries: 6))
    }
}

// MARK: - Grants

@MainActor
final class GrantStoreTests: XCTestCase {

    private func store() -> (GrantStore, ActionLog) {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("clu-grants-\(UUID().uuidString)")
        let log = ActionLog(url: dir.appendingPathComponent("a.log"),
                            headStore: UserDefaults(suiteName: "clu-g-\(UUID().uuidString)")!)
        return (GrantStore(fileURL: nil, log: log), log)
    }

    func testTaskGrantsStayWithTheirTaskAndExpire() {
        let (grants, log) = store()
        let now = Date()
        let cap = Capability.network(host: "example.com")
        grants.grant([cap], task: "chat-1", remember: false, now: now)
        XCTAssertEqual(grants.active(task: "chat-1", now: now), [cap])
        XCTAssertTrue(grants.active(task: "chat-2", now: now).isEmpty, "leaked into another chat")
        XCTAssertTrue(grants.active(task: "chat-1", now: now.addingTimeInterval(GrantStore.taskLifetime + 1)).isEmpty)
        XCTAssertTrue((try? log.readEntries())?.contains { $0.event == "expiry" } ?? false)
    }

    func testRememberedGrantsAreVisibleAndRevocable() throws {
        let (grants, log) = store()
        let cap = Capability.filesystem(path: "/Users/x/Projects", access: .read)
        grants.grant([cap], task: "chat-1", remember: true)
        XCTAssertEqual(grants.active(task: "any-chat"), [cap])
        let grant = try XCTUnwrap(grants.grants.first)
        XCTAssertTrue(grant.remembered)
        XCTAssertLessThanOrEqual(grant.expiresAt.timeIntervalSinceNow, GrantStore.rememberedLifetime + 1)
        grants.revoke(grant.id)
        XCTAssertTrue(grants.active(task: "any-chat").isEmpty)
        let events = try log.readEntries().map(\.event)
        XCTAssertEqual(events, ["grant", "revocation"])
        XCTAssertEqual(log.verify(), .intact(entries: 2))
    }
}
