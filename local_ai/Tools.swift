import Darwin
import Foundation

enum LocalTools {
    static let maxToolRounds = 10
    static let maxOutputChars = 8000

    static let systemAddendum = """

    You have access to local tools on this macOS computer (run_command, read_file, write_file, list_dir). \
    Every tool call requires the user's approval before execution. \
    Use tools only when needed to inspect files, create files, or run commands/scripts \
    (for example, Python scripts, SVG/image generation scripts, or CLI apps). \
    Keep commands safe, concise, and focused on the user's request.
    """

    static let schema: [[String: Any]] = [
        [
            "type": "function",
            "function": [
                "name": "run_command",
                "description": "Run a shell command in zsh on this macOS machine and return its exit code, stdout, and stderr.",
                "parameters": [
                    "type": "object",
                    "properties": [
                        "command": [
                            "type": "string",
                            "description": "The shell command to execute."
                        ],
                        "cwd": [
                            "type": "string",
                            "description": "Optional working directory path (defaults to current directory)."
                        ]
                    ],
                    "required": ["command"]
                ]
            ]
        ],
        [
            "type": "function",
            "function": [
                "name": "read_file",
                "description": "Read the text contents of a local file.",
                "parameters": [
                    "type": "object",
                    "properties": [
                        "path": [
                            "type": "string",
                            "description": "Path to the file to read (supports ~)."
                        ],
                        "start_line": [
                            "type": "integer",
                            "description": "Optional 1-based start line (inclusive)."
                        ],
                        "end_line": [
                            "type": "integer",
                            "description": "Optional 1-based end line (inclusive)."
                        ]
                    ],
                    "required": ["path"]
                ]
            ]
        ],
        [
            "type": "function",
            "function": [
                "name": "write_file",
                "description": "Create or overwrite a local text file with the given content.",
                "parameters": [
                    "type": "object",
                    "properties": [
                        "path": [
                            "type": "string",
                            "description": "Destination file path (supports ~; parent directories are created)."
                        ],
                        "content": [
                            "type": "string",
                            "description": "Full text content to write to the file."
                        ]
                    ],
                    "required": ["path", "content"]
                ]
            ]
        ],
        [
            "type": "function",
            "function": [
                "name": "list_dir",
                "description": "List files and directories at a given path.",
                "parameters": [
                    "type": "object",
                    "properties": [
                        "path": [
                            "type": "string",
                            "description": "Directory path to list (defaults to current directory)."
                        ]
                    ],
                    "required": []
                ]
            ]
        ]
    ]

    enum ConfirmationDecision {
        case allow
        case deny
        case quit
    }

    static func truncate(_ text: String, limit: Int = maxOutputChars) -> String {
        guard text.count > limit else { return text }
        let extra = text.count - limit
        return String(text.prefix(limit)) + "\n... [truncated \(extra) chars]"
    }

    static func jsonString(_ object: Any) -> String {
        guard let data = try? JSONSerialization.data(withJSONObject: object, options: []),
              let str = String(data: data, encoding: .utf8) else {
            return "{\"error\":\"Failed to serialize JSON\"}"
        }
        return str
    }

    static func formatPreview(name: String, args: [String: Any]) -> String {
        var lines: [String] = [ANSI.style("\(ANSI.bold);\(ANSI.yellow)", "Tool request: \(name)")]
        switch name {
        case "run_command":
            let cmd = (args["command"] as? String) ?? ""
            if let cwd = args["cwd"] as? String, !cwd.isEmpty {
                lines.append(ANSI.style(ANSI.dim, "  cwd: \(cwd)"))
            }
            lines.append("  $ \(ANSI.style(ANSI.bold, cmd))")
        case "write_file":
            let path = (args["path"] as? String) ?? ""
            let content = (args["content"] as? String) ?? ""
            let contentLines = content.components(separatedBy: .newlines)
            lines.append("  path: \(ANSI.style(ANSI.bold, path)) (\(content.utf8.count) bytes, \(contentLines.count) lines)")
            for previewLine in contentLines.prefix(12) {
                lines.append(ANSI.style(ANSI.dim, "    | \(String(previewLine.prefix(120)))"))
            }
            if contentLines.count > 12 {
                lines.append(ANSI.style(ANSI.dim, "    | ... (\(contentLines.count - 12) more lines)"))
            }
        case "read_file":
            let path = (args["path"] as? String) ?? ""
            let start = args["start_line"] as? Int
            let end = args["end_line"] as? Int
            let range = (start != nil || end != nil)
                ? " (lines \(start ?? 1)-\(end.map(String.init) ?? "end"))"
                : ""
            lines.append("  path: \(ANSI.style(ANSI.bold, path))\(range)")
        case "list_dir":
            let path = (args["path"] as? String).flatMap { $0.isEmpty ? nil : $0 } ?? "."
            lines.append("  path: \(ANSI.style(ANSI.bold, path))")
        default:
            lines.append("  args: \(jsonString(args))")
        }
        return lines.joined(separator: "\n")
    }

    static func confirm(
        name: String,
        args: [String: Any],
        autoApproveAll: Bool,
        approvedTools: inout Set<String>
    ) -> ConfirmationDecision {
        TerminalIO.writeOut("\n\(formatPreview(name: name, args: args))\n")

        if autoApproveAll || approvedTools.contains(name) {
            TerminalIO.writeOut(ANSI.style(ANSI.dim, "  [auto-approved]\n"))
            return .allow
        }

        let prompt = ANSI.style(ANSI.yellow, "  Allow \(name)? [y/N/a(lways)/q(uit)] ")
        guard let raw = TerminalIO.readConfirmationLine(prompt) else {
            TerminalIO.writeOut(
                ANSI.style(ANSI.yellow, "  [denied: no interactive terminal for confirmation; pass --yes to auto-approve]\n")
            )
            return .deny
        }

        switch raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() {
        case "y", "yes":
            return .allow
        case "a", "always":
            approvedTools.insert(name)
            TerminalIO.writeOut(ANSI.style(ANSI.dim, "  [will auto-approve '\(name)' for the rest of this session]\n"))
            return .allow
        case "q", "quit":
            return .quit
        default:
            return .deny
        }
    }

    static func execute(name: String, args: [String: Any]) -> (result: String, summary: String) {
        switch name {
        case "run_command":
            return runCommand(args: args)
        case "read_file":
            return readFile(args: args)
        case "write_file":
            return writeFile(args: args)
        case "list_dir":
            return listDir(args: args)
        default:
            return (jsonString(["error": "Unknown tool: \(name)"]), "unknown tool: \(name)")
        }
    }

    private static func runCommand(args: [String: Any]) -> (String, String) {
        let command = ((args["command"] as? String) ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        guard !command.isEmpty else {
            return (jsonString(["error": "Empty command"]), "error: empty command")
        }

        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/bin/zsh")
        process.arguments = ["-lc", command]
        if let cwd = args["cwd"] as? String, !cwd.isEmpty {
            process.currentDirectoryURL = expandPath(cwd)
        }

        let outPipe = Pipe()
        let errPipe = Pipe()
        process.standardOutput = outPipe
        process.standardError = errPipe

        do {
            try process.run()
        } catch {
            return (jsonString(["error": error.localizedDescription]), "error: \(error.localizedDescription)")
        }

        let deadline = Date().addingTimeInterval(120)
        while process.isRunning && Date() < deadline {
            Thread.sleep(forTimeInterval: 0.05)
        }
        if process.isRunning {
            process.terminate()
            return (jsonString(["error": "Command timed out after 120 seconds"]), "timed out (120s)")
        }
        process.waitUntilExit()

        let stdout = truncate(String(data: outPipe.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8) ?? "")
        let stderr = truncate(String(data: errPipe.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8) ?? "")

        let payload: [String: Any] = [
            "exit_code": Int(process.terminationStatus),
            "stdout": stdout,
            "stderr": stderr
        ]
        let firstLine = (stdout.isEmpty ? stderr : stdout)
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .components(separatedBy: .newlines)
            .first ?? ""
        let preview = firstLine.isEmpty ? "" : " — \(String(firstLine.prefix(100)))"
        return (jsonString(payload), "exit \(process.terminationStatus)\(preview)")
    }

    private static func readFile(args: [String: Any]) -> (String, String) {
        let rawPath = (args["path"] as? String) ?? ""
        let url = expandPath(rawPath)
        guard FileManager.default.fileExists(atPath: url.path) else {
            return (jsonString(["error": "File not found: \(url.path)"]), "not found: \(url.path)")
        }
        do {
            let text = try String(contentsOf: url, encoding: .utf8)
            let allLines = text.components(separatedBy: .newlines)
            let start = max(1, (args["start_line"] as? Int) ?? 1)
            let end = min(allLines.count, (args["end_line"] as? Int) ?? allLines.count)
            let selected = start <= end ? Array(allLines[(start - 1)..<end]) : []
            let numbered = selected.enumerated().map { "\(start + $0.offset): \($0.element)" }.joined(separator: "\n")
            let payload: [String: Any] = [
                "path": url.path,
                "total_lines": allLines.count,
                "content": truncate(numbered)
            ]
            return (jsonString(payload), "read \(selected.count) lines from \(url.path)")
        } catch {
            return (jsonString(["error": error.localizedDescription]), "error: \(error.localizedDescription)")
        }
    }

    private static func writeFile(args: [String: Any]) -> (String, String) {
        let rawPath = (args["path"] as? String) ?? ""
        let content = (args["content"] as? String) ?? ""
        let url = expandPath(rawPath)
        do {
            try FileManager.default.createDirectory(
                at: url.deletingLastPathComponent(),
                withIntermediateDirectories: true
            )
            try content.write(to: url, atomically: true, encoding: .utf8)
            let payload: [String: Any] = [
                "ok": true,
                "path": url.path,
                "bytes_written": content.utf8.count
            ]
            return (jsonString(payload), "wrote \(content.count) chars to \(url.path)")
        } catch {
            return (jsonString(["error": error.localizedDescription]), "error: \(error.localizedDescription)")
        }
    }

    private static func listDir(args: [String: Any]) -> (String, String) {
        let rawPath = (args["path"] as? String).flatMap { $0.isEmpty ? nil : $0 } ?? "."
        let url = expandPath(rawPath)
        var isDir: ObjCBool = false
        guard FileManager.default.fileExists(atPath: url.path, isDirectory: &isDir), isDir.boolValue else {
            return (jsonString(["error": "Directory not found: \(url.path)"]), "not found: \(url.path)")
        }
        do {
            let urls = try FileManager.default.contentsOfDirectory(
                at: url,
                includingPropertiesForKeys: [.isDirectoryKey, .fileSizeKey],
                options: []
            )
            let sorted = urls.sorted { a, b in
                let aDir = (try? a.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) ?? false
                let bDir = (try? b.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) ?? false
                if aDir != bDir { return aDir }
                return a.lastPathComponent.lowercased() < b.lastPathComponent.lowercased()
            }
            let entries: [[String: Any]] = sorted.prefix(200).map { entry in
                let vals = try? entry.resourceValues(forKeys: [.isDirectoryKey, .fileSizeKey])
                let dir = vals?.isDirectory ?? false
                return [
                    "name": entry.lastPathComponent,
                    "type": dir ? "dir" : "file",
                    "size": dir ? 0 : (vals?.fileSize ?? 0)
                ]
            }
            let payload: [String: Any] = [
                "path": url.path,
                "entries": entries
            ]
            return (jsonString(payload), "\(entries.count) entries in \(url.path)")
        } catch {
            return (jsonString(["error": error.localizedDescription]), "error: \(error.localizedDescription)")
        }
    }
}
