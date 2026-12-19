import XCTest

final class CLIOptionsTests: XCTestCase {
    func testDefaultValues() throws {
        let opts = try CLIOptions.parse(["local-ai"])
        XCTAssertEqual(opts.ctxSize, 4096)
        XCTAssertEqual(opts.temperature, 0.7, accuracy: 0.0001)
        XCTAssertEqual(opts.maxTokens, 2048)
        XCTAssertFalse(opts.noTools)
        XCTAssertFalse(opts.autoApprove)
        XCTAssertFalse(opts.noThink)
        XCTAssertFalse(opts.hideThinking)
        XCTAssertTrue(opts.showStats)
        XCTAssertFalse(opts.listModels)
        XCTAssertFalse(opts.verbose)
        XCTAssertFalse(opts.showHelp)
        XCTAssertTrue(opts.promptParts.isEmpty)
        XCTAssertNil(opts.model)
        XCTAssertNil(opts.url)
    }

    func testParsesAllFlagsAndPositionalPrompt() throws {
        let opts = try CLIOptions.parse([
            "local-ai",
            "-m", "my-model.gguf",
            "--models-dir", "/tmp/models",
            "--url", "http://127.0.0.1:8080",
            "-s", "Be brief.",
            "-c", "8192",
            "-t", "0.25",
            "--max-tokens", "512",
            "--no-tools",
            "-y",
            "--no-think",
            "--hide-thinking",
            "--no-stats",
            "--list-models",
            "-v",
            "hello", "world"
        ])

        XCTAssertEqual(opts.model, "my-model.gguf")
        XCTAssertEqual(opts.modelsDir.path, "/tmp/models")
        XCTAssertEqual(opts.url?.absoluteString, "http://127.0.0.1:8080")
        XCTAssertEqual(opts.systemPrompt, "Be brief.")
        XCTAssertEqual(opts.ctxSize, 8192)
        XCTAssertEqual(opts.temperature, 0.25, accuracy: 0.0001)
        XCTAssertEqual(opts.maxTokens, 512)
        XCTAssertTrue(opts.noTools)
        XCTAssertTrue(opts.autoApprove)
        XCTAssertTrue(opts.noThink)
        XCTAssertTrue(opts.hideThinking)
        XCTAssertFalse(opts.showStats)
        XCTAssertTrue(opts.listModels)
        XCTAssertTrue(opts.verbose)
        XCTAssertEqual(opts.promptParts, ["hello", "world"])
    }

    func testDoubleDashPassesDashPrefixedWordsAsPrompt() throws {
        let opts = try CLIOptions.parse(["local-ai", "--", "-not-a-flag", "--also-prompt"])
        XCTAssertEqual(opts.promptParts, ["-not-a-flag", "--also-prompt"])
    }

    func testRejectsUnknownOption() {
        XCTAssertThrowsError(try CLIOptions.parse(["local-ai", "--bogus"])) { error in
            XCTAssertTrue(error.localizedDescription.contains("Unknown option"))
        }
    }

    func testRejectsMissingOptionValue() {
        XCTAssertThrowsError(try CLIOptions.parse(["local-ai", "-m"])) { error in
            XCTAssertTrue(error.localizedDescription.contains("Missing value"))
        }
    }

    func testRejectsOutOfRangeTemperature() {
        XCTAssertThrowsError(try CLIOptions.parse(["local-ai", "-t", "2.5"]))
        XCTAssertThrowsError(try CLIOptions.parse(["local-ai", "-t", "-0.1"]))
    }

    func testRejectsInvalidCtxSizeAndMaxTokens() {
        XCTAssertThrowsError(try CLIOptions.parse(["local-ai", "-c", "0"]))
        XCTAssertThrowsError(try CLIOptions.parse(["local-ai", "-c", "abc"]))
        XCTAssertThrowsError(try CLIOptions.parse(["local-ai", "--max-tokens", "-5"]))
    }

    func testRejectsInvalidURL() {
        XCTAssertThrowsError(try CLIOptions.parse(["local-ai", "--url", "not-a-url"]))
    }

    func testVersionFlagAndDeveloperMetadata() throws {
        let opts = try CLIOptions.parse(["local-ai", "--version"])
        XCTAssertTrue(opts.showVersion)
        XCTAssertEqual(AppMetadata.developerName, "Brandon McClain")
        XCTAssertEqual(AppMetadata.developerEmail, "m4573rn3rd@gmail.com")
        XCTAssertTrue(AppMetadata.versionLine.contains("Brandon McClain"))
        XCTAssertTrue(AppMetadata.versionLine.contains("m4573rn3rd@gmail.com"))
    }
}
