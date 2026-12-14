import XCTest
@testable import CLU

// Tests for logic added in C.L.U. 2.1. Run with:
//   cd ~/Desktop/C.L.U./Source\ Code/CLU-Swift
//   DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer swift test

final class ContextBudgetTests: XCTestCase {

    private func msg(_ role: ChatMessage.Role, _ chars: Int) -> ChatMessage {
        ChatMessage(role: role, content: String(repeating: "a", count: chars))
    }

    func testEverythingFitsWhenSmall() {
        let history = [msg(.user, 100), msg(.assistant, 100), msg(.user, 100)]
        let fitted = ContextBudget.fit(history, systemPrompt: "sys", window: 8192, reserve: 2048)
        XCTAssertEqual(fitted.messages.count, 3)
        XCTAssertEqual(fitted.dropped, 0)
    }

    func testOldestMessagesAreDroppedFirst() {
        // Each message is ~1,000 tokens; only a few fit in 4,096 - 1,024.
        let history = (0..<10).map { i in msg(i.isMultiple(of: 2) ? .user : .assistant, 3_500) }
        let fitted = ContextBudget.fit(history, systemPrompt: "", window: 4096, reserve: 1024)
        XCTAssertGreaterThan(fitted.dropped, 0)
        XCTAssertEqual(fitted.messages.last?.id, history.last?.id, "latest message must always be kept")
        XCTAssertEqual(fitted.messages.count + fitted.dropped, history.count)
    }

    func testKeptHistoryNeverStartsWithAssistant() {
        let history = (0..<9).map { i in msg(i.isMultiple(of: 2) ? .user : .assistant, 3_500) }
        let fitted = ContextBudget.fit(history, systemPrompt: "", window: 4096, reserve: 1024)
        XCTAssertEqual(fitted.messages.first?.role, .user)
    }

    func testLatestMessageKeptEvenIfHuge() {
        let history = [msg(.user, 10), msg(.assistant, 10), msg(.user, 100_000)]
        let fitted = ContextBudget.fit(history, systemPrompt: "", window: 4096, reserve: 1024)
        XCTAssertEqual(fitted.messages.count, 1)
        XCTAssertEqual(fitted.dropped, 2)
    }

    func testEmptyHistory() {
        let fitted = ContextBudget.fit([], systemPrompt: "sys", window: 4096, reserve: 1024)
        XCTAssertTrue(fitted.messages.isEmpty)
        XCTAssertEqual(fitted.dropped, 0)
    }
}

final class OllamaLocalityTests: XCTestCase {

    func testLoopbackIsLocal() {
        XCTAssertTrue(OllamaService.isLocal(urlString: "http://127.0.0.1:11434"))
        XCTAssertTrue(OllamaService.isLocal(urlString: "http://localhost:11434/"))
        XCTAssertTrue(OllamaService.isLocal(urlString: ""))
    }

    func testOtherHostsAreNotLocal() {
        XCTAssertFalse(OllamaService.isLocal(urlString: "http://192.168.1.20:11434"))
        XCTAssertFalse(OllamaService.isLocal(urlString: "https://ollama.example.com"))
        XCTAssertFalse(OllamaService.isLocal(urlString: "not a url"))
    }
}

final class SemanticMemoryTests: XCTestCase {

    func testCosine() {
        XCTAssertEqual(SemanticMemory.cosine([1, 0], [1, 0]), 1, accuracy: 1e-9)
        XCTAssertEqual(SemanticMemory.cosine([1, 0], [0, 1]), 0, accuracy: 1e-9)
        XCTAssertEqual(SemanticMemory.cosine([1, 0], [-1, 0]), -1, accuracy: 1e-9)
        XCTAssertEqual(SemanticMemory.cosine([], []), 0)
        XCTAssertEqual(SemanticMemory.cosine([1, 2], [1]), 0, "mismatched lengths are not comparable")
    }

    func testRankFiltersSortsAndLimits() {
        let scored: [(position: Int, text: String, score: Double)] = [
            (0, "low", 0.2),
            (1, "best", 0.9),
            (2, "good", 0.7),
            (3, "tie-first", 0.6),
            (4, "tie-second", 0.6)
        ]
        // Best first; equal scores keep file order.
        XCTAssertEqual(SemanticMemory.rank(scored, limit: 10), ["best", "good", "tie-first", "tie-second"])
        XCTAssertEqual(SemanticMemory.rank(scored, limit: 2), ["best", "good"])
    }

    func testKeyIsStableAndContentSensitive() {
        XCTAssertEqual(SemanticMemory.key(for: "hello"), SemanticMemory.key(for: "hello"))
        XCTAssertNotEqual(SemanticMemory.key(for: "hello"), SemanticMemory.key(for: "hello!"))
        XCTAssertEqual(SemanticMemory.key(for: "x").count, 64)
    }
}

final class SessionFileStoreTests: XCTestCase {

    func testStoreLivesInApplicationSupport() {
        XCTAssertTrue(SessionStore.fileURL.path.contains("Application Support/CLU"))
        XCTAssertEqual(SessionStore.fileURL.lastPathComponent, "sessions.json")
    }
}
