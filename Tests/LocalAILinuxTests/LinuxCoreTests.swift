import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif
import XCTest
@testable import local_ai

final class LinuxCoreTests: XCTestCase {
    func testCLIOptionsParseAndDefaults() throws {
        let opts = try CLIOptions.parse(["local-ai", "--ctx-size", "2048", "--temp", "0.5", "--no-think", "hello", "world"])
        XCTAssertEqual(opts.ctxSize, 2048)
        XCTAssertEqual(opts.temperature, 0.5)
        XCTAssertTrue(opts.noThink)
        XCTAssertEqual(opts.promptParts, ["hello", "world"])
    }

    func testChatTemplateDetectionAndFormatting() {
        XCTAssertEqual(ChatTemplateFamily.detect(architecture: "qwen35", template: nil), .qwenChatML)
        XCTAssertEqual(ChatTemplateFamily.detect(architecture: "gemma3n", template: nil), .gemma)
        XCTAssertEqual(ChatTemplateFamily.detect(architecture: "phi3", template: "<|system|>hi<|end|>"), .phi4)

        let prompt = QwenChatFormatter.formatPrompt(
            messages: [
                ["role": "system", "content": "Be brief."],
                ["role": "user", "content": "Hi"]
            ],
            tools: nil,
            enableThinking: false,
            family: .qwenChatML
        )
        XCTAssertTrue(prompt.contains("<|im_start|>user\nHi<|im_end|>"))
    }

    func testMemoryStoreAndToolsWorkCrossPlatform() throws {
        let tmp = FileManager.default.temporaryDirectory
            .appendingPathComponent("local-ai-core-test-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: tmp) }

        let store = MemoryStore(directory: tmp)
        let saved = try store.appendEntry(topic: "pi", entry: "Runs Swift 6 natively on ARM64")
        XCTAssertTrue(FileManager.default.fileExists(atPath: saved.path))
        let content = try store.read(topic: "pi")
        XCTAssertTrue(content.contains("Runs Swift 6 natively on ARM64"))

        let (res, _) = LocalTools.execute(name: "run_command", args: ["command": "echo cross_platform_ok"])
        XCTAssertTrue(res.contains("cross_platform_ok"))
    }

    func testBuiltInMCPServerHealthToolsAndAuth() async throws {
        let tmp = FileManager.default.temporaryDirectory
            .appendingPathComponent("local-ai-mcp-test-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: tmp) }

        let store = MemoryStore(directory: tmp)
        _ = try store.appendEntry(topic: nil, entry: "Swift MCP test entry")

        let cfg = BuiltInMCPServerConfig(host: "127.0.0.1", port: 0, apiKey: "secret123", serverName: "local-ai-mcp")
        let server = BuiltInMCPServer(config: cfg, memoryStore: store) { nil }
        try server.start()
        defer { server.stop() }

        let port = server.boundPort
        XCTAssertGreaterThan(port, 0)

        // 1. /health works without auth
        let (hData, hResp) = try await URLSession.shared.data(from: URL(string: "http://127.0.0.1:\(port)/health")!)
        XCTAssertEqual((hResp as? HTTPURLResponse)?.statusCode, 200)
        let hJSON = try XCTUnwrap(JSONSerialization.jsonObject(with: hData) as? [String: Any])
        XCTAssertEqual(hJSON["status"] as? String, "ok")

        // 2. /mcp rejects missing Bearer token with 401
        var badReq = URLRequest(url: URL(string: "http://127.0.0.1:\(port)/mcp")!)
        badReq.httpMethod = "POST"
        badReq.setValue("application/json", forHTTPHeaderField: "Content-Type")
        badReq.httpBody = Data(#"{"jsonrpc":"2.0","id":1,"method":"initialize","params":{}}"#.utf8)
        let (_, badResp) = try await URLSession.shared.data(for: badReq)
        XCTAssertEqual((badResp as? HTTPURLResponse)?.statusCode, 401)

        // 3. /mcp tools/list succeeds with Bearer token
        var goodReq = badReq
        goodReq.setValue("Bearer secret123", forHTTPHeaderField: "Authorization")
        goodReq.httpBody = Data(#"{"jsonrpc":"2.0","id":2,"method":"tools/list","params":{}}"#.utf8)
        let (tData, tResp) = try await URLSession.shared.data(for: goodReq)
        XCTAssertEqual((tResp as? HTTPURLResponse)?.statusCode, 200)
        let tJSON = try XCTUnwrap(JSONSerialization.jsonObject(with: tData) as? [String: Any])
        let result = try XCTUnwrap(tJSON["result"] as? [String: Any])
        let tools = try XCTUnwrap(result["tools"] as? [[String: Any]])
        XCTAssertGreaterThanOrEqual(tools.count, 4)

        // 4. /mcp tools/call memory_read returns our saved entry
        var callReq = goodReq
        callReq.httpBody = Data(#"{"jsonrpc":"2.0","id":3,"method":"tools/call","params":{"name":"memory_read","arguments":{}}}"#.utf8)
        let (cData, cResp) = try await URLSession.shared.data(for: callReq)
        XCTAssertEqual((cResp as? HTTPURLResponse)?.statusCode, 200)
        let cText = String(data: cData, encoding: .utf8) ?? ""
        XCTAssertTrue(cText.contains("Swift MCP test entry"))
    }
}
