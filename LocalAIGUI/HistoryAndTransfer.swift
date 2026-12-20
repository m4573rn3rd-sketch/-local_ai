import Foundation

struct PersistedChatMessage: Codable, Identifiable, Equatable {
    enum Role: String, Codable {
        case user
        case assistant
        case tool
        case error
    }

    var id: UUID = UUID()
    var role: Role
    var content: String
    var thinking: String = ""
    var stats: String = ""
    var toolName: String? = nil
}

struct SavedChatSession: Codable, Identifiable, Equatable {
    var id: UUID = UUID()
    var title: String
    var createdAt: Date = Date()
    var updatedAt: Date = Date()
    var modelName: String
    var messages: [PersistedChatMessage]
}

struct ToolExecutionRecord: Codable, Identifiable, Equatable {
    var id: UUID = UUID()
    var timestamp: Date = Date()
    var toolName: String
    var preview: String
    var status: String   // "Allowed", "Auto-approved", "Denied", "Cancelled"
    var summary: String
}

struct PersistedHistoryArchive: Codable {
    var sessions: [SavedChatSession] = []
    var toolRecords: [ToolExecutionRecord] = []
}

/// Manages persistent chat session history, tool execution logs, and Markdown/JSON conversation import & export.
final class ChatHistoryStore {
    static var shared: ChatHistoryStore {
        ChatHistoryStore(directory: expandPath("~/Documents/LocalAI/history"))
    }

    let directory: URL
    private let archiveURL: URL

    init(directory: URL) {
        self.directory = directory.standardizedFileURL
        self.archiveURL = self.directory.appendingPathComponent("history.json")
    }

    func loadArchive() -> PersistedHistoryArchive {
        guard let data = try? Data(contentsOf: archiveURL),
              let decoded = try? JSONDecoder().decode(PersistedHistoryArchive.self, from: data) else {
            return PersistedHistoryArchive()
        }
        return decoded
    }

    func saveArchive(_ archive: PersistedHistoryArchive) {
        do {
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
            let data = try encoder.encode(archive)
            try data.write(to: archiveURL, options: .atomic)
        } catch {
            // Non-fatal persistence failure
        }
    }

    func upsertSession(_ session: SavedChatSession) -> PersistedHistoryArchive {
        var archive = loadArchive()
        if let idx = archive.sessions.firstIndex(where: { $0.id == session.id }) {
            archive.sessions[idx] = session
        } else {
            archive.sessions.insert(session, at: 0)
        }
        archive.sessions.sort { $0.updatedAt > $1.updatedAt }
        if archive.sessions.count > 100 {
            archive.sessions = Array(archive.sessions.prefix(100))
        }
        saveArchive(archive)
        return archive
    }

    func deleteSession(id: UUID) -> PersistedHistoryArchive {
        var archive = loadArchive()
        archive.sessions.removeAll { $0.id == id }
        saveArchive(archive)
        return archive
    }

    func appendToolRecord(_ record: ToolExecutionRecord) -> PersistedHistoryArchive {
        var archive = loadArchive()
        archive.toolRecords.insert(record, at: 0)
        if archive.toolRecords.count > 250 {
            archive.toolRecords = Array(archive.toolRecords.prefix(250))
        }
        saveArchive(archive)
        return archive
    }

    func clearToolRecords() -> PersistedHistoryArchive {
        var archive = loadArchive()
        archive.toolRecords.removeAll()
        saveArchive(archive)
        return archive
    }

    // MARK: - Conversation Export / Import (.md & .json)

    static func exportMarkdown(messages: [PersistedChatMessage], modelName: String) -> String {
        var lines: [String] = [
            "# Local AI Conversation",
            "",
            "- Model: `\(modelName)`",
            "- Exported: \(ISO8601DateFormatter().string(from: Date()))",
            ""
        ]
        for msg in messages {
            switch msg.role {
            case .user:
                lines.append("## User\n\n\(msg.content)\n")
            case .assistant:
                var body = msg.content
                if !msg.thinking.isEmpty {
                    body = "<details><summary>Thinking</summary>\n\n\(msg.thinking)\n</details>\n\n" + body
                }
                lines.append("## Assistant\n\n\(body)\n")
            case .tool:
                let label = msg.toolName ?? "tool"
                lines.append("## Tool (`\(label)`)\n\n\(msg.content)\n")
            case .error:
                lines.append("## Error\n\n\(msg.content)\n")
            }
        }
        return lines.joined(separator: "\n")
    }

    static func exportJSON(messages: [PersistedChatMessage], modelName: String, title: String) throws -> Data {
        let session = SavedChatSession(title: title, modelName: modelName, messages: messages)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        return try encoder.encode(session)
    }

    /// Imports a previously exported `.json` session or Markdown (`.md`) transcript (`## User` / `## Assistant`).
    static func importMessages(from url: URL) throws -> (title: String, messages: [PersistedChatMessage]) {
        let ext = url.pathExtension.lowercased()
        let fallbackTitle = url.deletingPathExtension().lastPathComponent

        if ext == "json" {
            let data = try Data(contentsOf: url)
            if let session = try? JSONDecoder().decode(SavedChatSession.self, from: data) {
                return (session.title, session.messages)
            }
            if let list = try? JSONDecoder().decode([PersistedChatMessage].self, from: data) {
                return (fallbackTitle, list)
            }
            throw NSError(
                domain: "ChatHistoryStore",
                code: 1,
                userInfo: [NSLocalizedDescriptionKey: "Unrecognized JSON conversation format."]
            )
        }

        // Parse Markdown transcript (`## User`, `## Assistant`, `## Tool (...)`)
        let raw = try String(contentsOf: url, encoding: .utf8)
        let lines = raw.replacingOccurrences(of: "\r\n", with: "\n").components(separatedBy: "\n")
        var imported: [PersistedChatMessage] = []
        var currentRole: PersistedChatMessage.Role?
        var currentToolName: String?
        var buffer: [String] = []

        func flush() {
            guard let role = currentRole else { return }
            let body = buffer.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
            if !body.isEmpty {
                imported.append(PersistedChatMessage(role: role, content: body, toolName: currentToolName))
            }
            buffer.removeAll()
            currentToolName = nil
        }

        for line in lines {
            if line.hasPrefix("## ") {
                let heading = String(line.dropFirst(3)).trimmingCharacters(in: .whitespaces)
                let lower = heading.lowercased()
                if lower == "user" {
                    flush()
                    currentRole = .user
                    continue
                } else if lower == "assistant" {
                    flush()
                    currentRole = .assistant
                    continue
                } else if lower.hasPrefix("tool") {
                    flush()
                    currentRole = .tool
                    if let s = heading.firstIndex(of: "`"), let e = heading[heading.index(after: s)...].firstIndex(of: "`") {
                        currentToolName = String(heading[heading.index(after: s)..<e])
                    } else {
                        currentToolName = "tool"
                    }
                    continue
                } else if lower == "system" {
                    flush()
                    currentRole = nil
                    continue
                }
            }
            if currentRole != nil {
                buffer.append(line)
            }
        }
        flush()

        if imported.isEmpty {
            let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            if !trimmed.isEmpty {
                imported.append(PersistedChatMessage(role: .user, content: trimmed))
            }
        }

        return (fallbackTitle, imported)
    }
}
