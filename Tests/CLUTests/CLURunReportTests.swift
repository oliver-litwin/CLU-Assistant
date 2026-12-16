import XCTest
@testable import CLU

// What CLU posts after a code block: one format for the model, the saved chat
// and the card, and the older formats still read back.
final class RunReportTests: XCTestCase {

    func testEveryStatusRoundTrips() {
        let reports = [
            RunReport(status: .succeeded, language: "bash", exitCode: 0, body: "a.md\nb.md", duration: 2.5),
            RunReport(status: .failed, language: "python", exitCode: 1, body: "Traceback…", duration: 0.25,
                      refused: ["example.com", "/Users/x/secret"]),
            RunReport(status: .couldNotStart, language: "bash", body: "macOS's sandbox tool is missing."),
            RunReport(status: .blocked, language: "code", body: "~/.ssh is protected and can't be opened by commands."),
            RunReport(status: .declined, language: "applescript", body: "")
        ]
        for report in reports {
            XCTAssertEqual(RunReport.parse(report.text), report, report.text)
        }
    }

    func testOlderReportsStillRead() {
        let old = RunReport.parse("✅ **bash output** (exit 0):\n```\nhello\n```")
        XCTAssertEqual(old?.status, .succeeded)
        XCTAssertEqual(old?.language, "bash")
        XCTAssertEqual(old?.body, "hello")

        XCTAssertEqual(RunReport.parse("⚠️ **python output** (exit 2):\n```\nboom\n```")?.status, .failed)
        XCTAssertEqual(RunReport.parse("⚠️ Failed to run code: Failed to launch")?.status, .couldNotStart)
        XCTAssertEqual(RunReport.parse("⛔️ **Not run.** ~/.ssh is protected.")?.body, "~/.ssh is protected.")
    }

    func testOrdinaryMessagesAreNotReports() {
        XCTAssertNil(RunReport.parse("ls ~/Desktop"))
        XCTAssertNil(RunReport.parse("✅ done, thanks"))
        XCTAssertNil(RunReport.parse("⚠️ careful with that"))
        XCTAssertNil(RunReport.parse(""))
    }

    func testBuiltFromDispatchResults() {
        let blocked = DispatchResult(approved: false, output: "", exitCode: nil, error: "Blocked",
                                     blockedReasons: ["Nope."])
        XCTAssertEqual(RunReport.from(blocked, language: "bash").status, .blocked)

        let declined = DispatchResult(approved: false, output: "", exitCode: nil, error: "Denied by user.")
        XCTAssertEqual(RunReport.from(declined, language: "bash").status, .declined)

        let noStart = DispatchResult(approved: true, output: "", exitCode: nil, error: "Failed to launch")
        XCTAssertEqual(RunReport.from(noStart, language: "bash").status, .couldNotStart)

        var timedOut = DispatchResult(approved: true, output: "partial", exitCode: 15,
                                      error: "Timed out after 120s — process terminated.")
        timedOut.duration = 120
        let report = RunReport.from(timedOut, language: "python")
        XCTAssertEqual(report.status, .failed)
        XCTAssertTrue(report.body.contains("Timed out"))
        XCTAssertEqual(report.duration, 120)

        let ok = DispatchResult(approved: true, output: "fine", exitCode: 0, error: nil, deniedHosts: ["x.org"])
        XCTAssertEqual(RunReport.from(ok, language: "bash").refused, ["x.org"])
    }

    func testNotRunWordingTellsTheModelNothingRan() {
        for status in [RunReport.Status.blocked, .declined, .couldNotStart] {
            let text = RunReport(status: status, language: "bash", body: "Reason.").text
            XCTAssertTrue(text.contains("Nothing ran") || text.contains("no output"), text)
        }
    }

    func testDurationWording() {
        XCTAssertEqual(RunReport.format(0.004), "4 ms")
        XCTAssertEqual(RunReport.format(3.21), "3.2 s")
        XCTAssertEqual(RunReport.format(125), "2m 05s")
    }

    func testRunRulesForbidGuessingAndUnsupportedTools() {
        let rules = ChatViewModel.runRules
        XCTAssertTrue(rules.contains("Never state what a block printed"))
        XCTAssertTrue(rules.contains("⛔️"))
        XCTAssertFalse(rules.contains("open apps"))
    }
}

final class CapabilityLogFormTests: XCTestCase {

    func testLogFormRoundTrips() {
        let home = CapabilityPath.home
        let capabilities: [Capability] = [
            .filesystem(path: home + "/Desktop/CLU/Docs", access: .read),
            .filesystem(path: home + "/Projects", access: .readWrite),
            .network(host: "api.github.com"),
            .shell(workingDirectory: home + "/Projects"),
            .appleScript(app: AppTarget(name: "Finder", bundleID: "com.apple.finder"))
        ]
        for capability in capabilities {
            XCTAssertEqual(Capability(logDescription: capability.logDescription), capability)
        }
        XCTAssertNil(Capability(logDescription: "nonsense"))
        XCTAssertEqual(Capability.shell(workingDirectory: home + "/Pictures/Trip").plainDescription(),
                       "Run commands and change files in ~/Pictures/Trip")
        XCTAssertEqual(Capability(logDescription: "applescript:com.apple.systemevents")?.plainDescription(),
                       "Control System Events, which can type and click in any app")
    }
}

final class LocalToolsProtectionTests: XCTestCase {

    func testFileToolsRefuseWhatTheSandboxProtects() {
        guard case .refused = LocalTools.check("~/Library/Logs/CLU/actions.log") else {
            return XCTFail("CLU's own log should be off-limits to the file tools")
        }
        guard case .refused = LocalTools.check("~/Library/Application Support/CLU") else {
            return XCTFail("CLU's data folder should be off-limits")
        }
        guard case .allowed = LocalTools.check("~/Documents") else {
            return XCTFail("Ordinary folders stay readable")
        }
    }
}
