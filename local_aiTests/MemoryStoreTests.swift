import Foundation
import XCTest

final class MemoryStoreTests: XCTestCase {
    private var tempDir: URL!
    private var store: MemoryStore!

    override func setUpWithError() throws {
        tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("local-ai-memory-tests-\(UUID().uuidString)")
        store = MemoryStore(directory: tempDir)
    }

    override func tearDownWithError() throws {
        if let tempDir {
            try? FileManager.default.removeItem(at: tempDir)
        }
    }

    private func decodeJSON(_ text: String) throws -> [String: Any] {
        let data = try XCTUnwrap(text.data(using: .utf8))
        return try XCTUnwrap(try JSONSerialization.jsonObject(with: data) as? [String: Any])
    }

    func testAppendCreatesMemoryMarkdownAndTopicFiles() throws {
        let fixedDate = Date(timeIntervalSince1970: 1_766_200_000) // deterministic date
        let mainURL = try store.appendEntry(topic: nil, entry: "User name is Brandon.", date: fixedDate)
        XCTAssertEqual(mainURL.lastPathComponent, "MEMORY.md")

        let topicURL = try store.appendEntry(topic: "Mac Setup", entry: "Uses Apple Silicon Mac with Metal.", date: fixedDate)
        XCTAssertEqual(topicURL.lastPathComponent, "mac-setup.md")

        let mainText = try store.read(topic: nil)
        XCTAssertTrue(mainText.hasPrefix("# Local AI Memory\n\n"))
        XCTAssertTrue(mainText.contains("User name is Brandon."))

        let topicText = try store.read(topic: "mac-setup")
        XCTAssertTrue(topicText.hasPrefix("# Mac Setup\n\n"))
        XCTAssertTrue(topicText.contains("Uses Apple Silicon Mac with Metal."))

        let files = store.listFiles()
        XCTAssertEqual(files.map(\.name), ["MEMORY.md", "mac-setup.md"])
    }

    func testResolveFileURLBlocksPathTraversal() {
        XCTAssertThrowsError(try store.resolveFileURL(topic: "../secret"))
        XCTAssertThrowsError(try store.resolveFileURL(topic: "sub/nested"))
        XCTAssertThrowsError(try store.resolveFileURL(topic: "..\\windows"))
        XCTAssertThrowsError(try store.resolveFileURL(topic: "///"))
    }

    func testForgetRemovesMatchingLinesPreservingHeading() throws {
        _ = try store.appendEntry(topic: nil, entry: "Favorite color is blue.")
        _ = try store.appendEntry(topic: nil, entry: "Uses Xcode for Swift.")

        let removed = try store.forget(topic: nil, matching: "blue")
        XCTAssertEqual(removed, 1)

        let remaining = try store.read(topic: nil)
        XCTAssertTrue(remaining.hasPrefix("# Local AI Memory"))
        XCTAssertFalse(remaining.contains("blue"))
        XCTAssertTrue(remaining.contains("Uses Xcode for Swift."))
    }

    func testSystemPromptBlockInjectsMemoryAndRespectsMaxChars() throws {
        _ = try store.appendEntry(topic: nil, entry: "Prefers Swift over Python.")
        _ = try store.appendEntry(topic: "projects", entry: "Building local_ai and MOPy Fish.")

        let msg = ConversationStore.buildSystemMessage(base: "Base.", toolsEnabled: true, memoryStore: store)
        let content = try XCTUnwrap(msg["content"] as? String)
        XCTAssertTrue(content.contains("Persistent User Memory"))
        XCTAssertTrue(content.contains("Prefers Swift over Python."))
        XCTAssertTrue(content.contains("projects"))

        // Truncation guard for small context windows
        let longText = String(repeating: "a", count: 4000)
        _ = try store.writeFull(topic: nil, content: "# Local AI Memory\n\n\(longText)")
        let shortBlock = try XCTUnwrap(store.systemPromptBlock(maxChars: 200))
        XCTAssertTrue(shortBlock.contains("memory truncated"))
    }

    func testLocalToolsMemoryWorkflow() throws {
        let (saveRes, saveSummary) = LocalTools.execute(
            name: "save_memory",
            args: ["entry": "GitHub user is m4573rn3rd-sketch.", "topic": "github"],
            memoryStore: store
        )
        let saveObj = try decodeJSON(saveRes)
        XCTAssertEqual(saveObj["ok"] as? Bool, true)
        XCTAssertEqual(saveObj["file"] as? String, "github.md")
        XCTAssertTrue(saveSummary.contains("github.md"))

        let (listRes, _) = LocalTools.execute(name: "list_memories", args: [:], memoryStore: store)
        let listObj = try decodeJSON(listRes)
        let files = try XCTUnwrap(listObj["files"] as? [[String: Any]])
        XCTAssertEqual(files.count, 1)

        let (readRes, _) = LocalTools.execute(name: "read_memory", args: ["topic": "github"], memoryStore: store)
        let readObj = try decodeJSON(readRes)
        XCTAssertTrue((readObj["content"] as? String)?.contains("m4573rn3rd-sketch") == true)

        let (forgetRes, _) = LocalTools.execute(
            name: "forget_memory",
            args: ["topic": "github", "query": "m4573rn3rd"],
            memoryStore: store
        )
        let forgetObj = try decodeJSON(forgetRes)
        XCTAssertEqual(forgetObj["removed_lines"] as? Int, 1)
    }
}
