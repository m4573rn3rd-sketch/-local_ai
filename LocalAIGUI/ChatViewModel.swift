import AppKit
import Foundation
import SwiftUI
import UniformTypeIdentifiers

struct ChatMessageItem: Identifiable {
    enum Role {
        case user
        case assistant
        case tool
        case error
    }

    let id = UUID()
    let role: Role
    var content: String
    var thinking: String = ""
    var stats: String = ""
    var toolName: String?
}

struct PendingToolApproval: Identifiable {
    let id = UUID()
    let name: String
    let preview: String
    let continuation: CheckedContinuation<LocalTools.ConfirmationDecision, Never>
}

@MainActor
final class ChatViewModel: ObservableObject {
    @Published var messages: [ChatMessageItem] = []
    @Published var inputText: String = ""
    @Published var availableModels: [URL] = []
    @Published var selectedModelURL: URL?
    @Published var modelStatus: String = "Loading model…"
    @Published var isLoadingModel: Bool = false
    @Published var isGenerating: Bool = false
    @Published var enableThinking: Bool = false
    @Published var enableTools: Bool = true
    @Published var autoApproveMemory: Bool = UserDefaults.standard.object(forKey: "local_ai_auto_approve_memory") as? Bool ?? true {
        didSet {
            UserDefaults.standard.set(autoApproveMemory, forKey: "local_ai_auto_approve_memory")
        }
    }
    @Published var memoryFiles: [MemoryFileInfo] = []
    @Published var savedSessions: [SavedChatSession] = []
    @Published var toolHistory: [ToolExecutionRecord] = []
    @Published var showMemorySheet: Bool = false
    @Published var showSettingsSheet: Bool = false
    @Published var showHistorySheet: Bool = false
    @Published var showHelpSheet: Bool = false
    @Published var temperature: Double = 0.7
    @Published var pendingApproval: PendingToolApproval?

    let memoryStore: MemoryStore
    let historyStore: ChatHistoryStore
    let voice = VoiceController()
    let modelsDir = expandPath("~/Downloads/source/llm_modles")
    lazy var downloader: ModelDownloadManager = {
        let mgr = ModelDownloadManager(modelsDir: modelsDir)
        mgr.onModelsChanged = { [weak self] in
            self?.refreshModels()
        }
        return mgr
    }()
    private let baseSystemPrompt = "You are a helpful, concise, and accurate local AI assistant."
    private var engine: NativeLlamaActor?
    private var apiMessages: [[String: Any]] = []
    private var approvedTools: Set<String> = []
    private var activeTask: Task<Void, Never>?
    private var currentSessionID = UUID()
    private var currentSessionCreatedAt = Date()

    init(
        memoryStore: MemoryStore = .shared,
        historyStore: ChatHistoryStore = .shared,
        autoLoadModel: Bool = true
    ) {
        self.memoryStore = memoryStore
        self.historyStore = historyStore
        voice.onTranscriptUpdate = { [weak self] transcript in
            self?.inputText = transcript
        }
        voice.onAutoSend = { [weak self] transcript in
            guard let self else { return }
            self.inputText = transcript
            self.sendMessage()
        }
        refreshMemoryFiles()
        refreshHistory()
        apiMessages = [ConversationStore.buildSystemMessage(base: baseSystemPrompt, toolsEnabled: enableTools, memoryStore: memoryStore)]
        refreshModels()
        if autoLoadModel {
            if let initial = selectedModelURL {
                loadModel(url: initial)
            } else {
                modelStatus = "No .gguf model found — click Open GGUF"
            }
        }
    }

    func refreshHistory() {
        let archive = historyStore.loadArchive()
        savedSessions = archive.sessions
        toolHistory = archive.toolRecords
    }

    func persistCurrentSession() {
        let persisted = messages.map { m -> PersistedChatMessage in
            let role: PersistedChatMessage.Role
            switch m.role {
            case .user: role = .user
            case .assistant: role = .assistant
            case .tool: role = .tool
            case .error: role = .error
            }
            return PersistedChatMessage(
                id: m.id,
                role: role,
                content: m.content,
                thinking: m.thinking,
                stats: m.stats,
                toolName: m.toolName
            )
        }
        guard !persisted.isEmpty else { return }
        let firstUser = persisted.first(where: { $0.role == .user })?.content ?? "Conversation"
        let title = String(firstUser.replacingOccurrences(of: "\n", with: " ").prefix(64))
        let modelName = selectedModelURL?.lastPathComponent ?? "Local AI"
        let session = SavedChatSession(
            id: currentSessionID,
            title: title.isEmpty ? "Conversation" : title,
            createdAt: currentSessionCreatedAt,
            updatedAt: Date(),
            modelName: modelName,
            messages: persisted
        )
        let archive = historyStore.upsertSession(session)
        savedSessions = archive.sessions
    }

    func restoreSession(_ session: SavedChatSession) {
        stopGenerating()
        persistCurrentSession()
        currentSessionID = session.id
        currentSessionCreatedAt = session.createdAt
        messages = session.messages.map { pm in
            let role: ChatMessageItem.Role
            switch pm.role {
            case .user: role = .user
            case .assistant: role = .assistant
            case .tool: role = .tool
            case .error: role = .error
            }
            return ChatMessageItem(
                role: role,
                content: pm.content,
                thinking: pm.thinking,
                stats: pm.stats,
                toolName: pm.toolName
            )
        }
        rebuildAPIMessagesFromUI()
        if let eng = engine {
            Task { await eng.resetCache() }
        }
    }

    func deleteSavedSession(id: UUID) {
        let archive = historyStore.deleteSession(id: id)
        savedSessions = archive.sessions
    }

    func clearToolHistory() {
        let archive = historyStore.clearToolRecords()
        toolHistory = archive.toolRecords
    }

    func resetSessionToolApprovals() {
        approvedTools.removeAll()
    }

    private func rebuildAPIMessagesFromUI() {
        var rebuilt: [[String: Any]] = [
            ConversationStore.buildSystemMessage(base: baseSystemPrompt, toolsEnabled: enableTools, memoryStore: memoryStore)
        ]
        for msg in messages {
            switch msg.role {
            case .user:
                rebuilt.append(["role": "user", "content": msg.content])
            case .assistant:
                if !msg.content.isEmpty {
                    rebuilt.append(["role": "assistant", "content": msg.content])
                }
            case .tool, .error:
                break
            }
        }
        apiMessages = rebuilt
    }

    func importConversationPanel() {
        let panel = NSOpenPanel()
        panel.title = "Import Conversation (.md or .json)"
        panel.allowsMultipleSelection = false
        panel.canChooseDirectories = false
        panel.allowedContentTypes = [UTType.json, UTType.plainText, UTType(filenameExtension: "md") ?? .plainText]
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            let (title, imported) = try ChatHistoryStore.importMessages(from: url)
            guard !imported.isEmpty else { return }
            let session = SavedChatSession(
                title: title,
                modelName: selectedModelURL?.lastPathComponent ?? "Imported",
                messages: imported
            )
            let archive = historyStore.upsertSession(session)
            savedSessions = archive.sessions
            restoreSession(session)
        } catch {
            messages.append(ChatMessageItem(role: .error, content: "Import failed: \(error.localizedDescription)"))
        }
    }

    func exportConversationPanel(messagesToExport: [PersistedChatMessage]? = nil, defaultTitle: String? = nil) {
        let items: [PersistedChatMessage] = messagesToExport ?? messages.map { m in
            let r: PersistedChatMessage.Role
            switch m.role {
            case .user: r = .user
            case .assistant: r = .assistant
            case .tool: r = .tool
            case .error: r = .error
            }
            return PersistedChatMessage(id: m.id, role: r, content: m.content, thinking: m.thinking, stats: m.stats, toolName: m.toolName)
        }
        guard !items.isEmpty else { return }

        let panel = NSSavePanel()
        panel.title = "Export Conversation"
        let fmt = DateFormatter()
        fmt.dateFormat = "yyyyMMdd-HHmmss"
        let baseName = defaultTitle?.replacingOccurrences(of: "/", with: "-") ?? "local-ai-chat-\(fmt.string(from: Date()))"
        panel.nameFieldStringValue = "\(baseName).md"
        panel.allowedContentTypes = [UTType(filenameExtension: "md") ?? .plainText, UTType.json]
        panel.canCreateDirectories = true

        guard panel.runModal() == .OK, let url = panel.url else { return }
        let modelName = selectedModelURL?.lastPathComponent ?? "Local AI"
        do {
            if url.pathExtension.lowercased() == "json" {
                let data = try ChatHistoryStore.exportJSON(messages: items, modelName: modelName, title: baseName)
                try data.write(to: url, options: .atomic)
            } else {
                let md = ChatHistoryStore.exportMarkdown(messages: items, modelName: modelName)
                try md.write(to: url, atomically: true, encoding: .utf8)
            }
        } catch {
            messages.append(ChatMessageItem(role: .error, content: "Export failed: \(error.localizedDescription)"))
        }
    }

    func refreshMemoryFiles() {
        memoryFiles = memoryStore.listFiles()
    }

    func addMemoryNote(topic: String?, entry: String) throws {
        _ = try memoryStore.appendEntry(topic: topic, entry: entry)
        refreshMemoryFiles()
        refreshSystemMessage()
    }

    func saveMemoryFile(topic: String?, content: String) throws {
        _ = try memoryStore.writeFull(topic: topic, content: content)
        refreshMemoryFiles()
        refreshSystemMessage()
    }

    func deleteMemoryFile(topic: String) throws {
        try memoryStore.deleteFile(topic: topic)
        refreshMemoryFiles()
        refreshSystemMessage()
    }

    func openMemoryFolderInFinder() {
        try? memoryStore.ensureDirectory()
        NSWorkspace.shared.open(memoryStore.directory)
    }

    private func refreshSystemMessage() {
        let sys = ConversationStore.buildSystemMessage(base: baseSystemPrompt, toolsEnabled: enableTools, memoryStore: memoryStore)
        if apiMessages.isEmpty {
            apiMessages = [sys]
        } else {
            apiMessages[0] = sys
        }
    }

    func refreshModels() {
        availableModels = ModelStore.listGGUFModels(in: modelsDir)
        if selectedModelURL == nil {
            if let def = availableModels.first(where: { $0.lastPathComponent == CLIOptions.defaultModelName }) {
                selectedModelURL = def
            } else {
                selectedModelURL = availableModels.first
            }
        }
    }

    func pickModelFile() {
        let panel = NSOpenPanel()
        panel.title = "Choose a GGUF Model"
        panel.allowsMultipleSelection = false
        panel.canChooseDirectories = false
        panel.directoryURL = modelsDir
        if panel.runModal() == .OK, let url = panel.url {
            if !availableModels.contains(url) {
                availableModels.append(url)
            }
            selectedModelURL = url
            loadModel(url: url)
        }
    }

    func openModelsFolderInFinder() {
        try? FileManager.default.createDirectory(at: modelsDir, withIntermediateDirectories: true)
        NSWorkspace.shared.open(modelsDir)
    }

    func shutdownForTermination() {
        voice.shutdown()
        stopGenerating()
        let old = engine
        engine = nil
        old?.releaseResourcesSync()
        NativeLlamaActor.shutdownBackend()
    }

    func loadModel(url: URL) {
        stopGenerating()
        isLoadingModel = true
        modelStatus = "Loading \(url.lastPathComponent) on Metal…"
        // Explicitly release the previous Metal model before allocating the next one (vital on 8 GB RAM!)
        let previousEngine = engine
        engine = nil
        previousEngine?.releaseResourcesSync()

        let fileBytes = (try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0
        let physicalGB = Double(ProcessInfo.processInfo.physicalMemory) / pow(1024.0, 3.0)
        // On 8 GB unified-memory Macs, use 2048 ctx for >3.6 GiB models (e.g. Gemma 3n E4B) to stay safely within Metal limits
        let chosenCtx = (physicalGB <= 9.0 && Double(fileBytes) > 3.6 * pow(1024.0, 3.0)) ? 2048 : 4096

        Task.detached(priority: .userInitiated) {
            do {
                let loaded = try NativeLlamaActor(modelPath: url, ctxSize: chosenCtx, gpuLayers: 99, verbose: false)
                let desc = await loaded.modelDescription()
                await MainActor.run {
                    self.engine = loaded
                    self.selectedModelURL = url
                    self.isLoadingModel = false
                    self.modelStatus = "\(url.lastPathComponent) (\(desc), ctx \(chosenCtx)) — Metal ready"
                }
            } catch {
                await MainActor.run {
                    self.isLoadingModel = false
                    self.modelStatus = "Failed to load model"
                    self.messages.append(ChatMessageItem(role: .error, content: error.localizedDescription))
                }
            }
        }
    }

    func clearConversation() {
        stopGenerating()
        persistCurrentSession()
        currentSessionID = UUID()
        currentSessionCreatedAt = Date()
        messages.removeAll()
        approvedTools.removeAll()
        refreshMemoryFiles()
        apiMessages = [ConversationStore.buildSystemMessage(base: baseSystemPrompt, toolsEnabled: enableTools, memoryStore: memoryStore)]
        if let eng = engine {
            Task { await eng.resetCache() }
        }
    }

    func stopGenerating() {
        voice.stopSpeaking()
        activeTask?.cancel()
        activeTask = nil
        isGenerating = false
        if let pending = pendingApproval {
            pendingApproval = nil
            pending.continuation.resume(returning: .quit)
        }
    }

    func resolveApproval(_ decision: LocalTools.ConfirmationDecision) {
        guard let pending = pendingApproval else { return }
        pendingApproval = nil
        if decision == .allow {
            pending.continuation.resume(returning: .allow)
        } else {
            pending.continuation.resume(returning: decision)
        }
    }

    func approveAlways() {
        guard let pending = pendingApproval else { return }
        approvedTools.insert(pending.name)
        pendingApproval = nil
        pending.continuation.resume(returning: .allow)
    }

    func sendMessage() {
        let trimmed = inputText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, !isGenerating, !isLoadingModel else { return }
        guard let engine else {
            messages.append(ChatMessageItem(role: .error, content: "No model loaded yet."))
            return
        }

        voice.stopListening()
        voice.beginStreamingSpeech()
        inputText = ""
        messages.append(ChatMessageItem(role: .user, content: trimmed))
        refreshSystemMessage()
        apiMessages.append(["role": "user", "content": trimmed])
        isGenerating = true

        activeTask = Task {
            await runConversationTurn(engine: engine)
            await MainActor.run {
                self.isGenerating = false
                self.activeTask = nil
                self.persistCurrentSession()
            }
        }
    }

    private func runConversationTurn(engine: NativeLlamaActor) async {
        for _ in 0..<LocalTools.maxToolRounds {
            if Task.isCancelled { return }

            let assistantItem = ChatMessageItem(role: .assistant, content: "")
            let assistantID = assistantItem.id
            messages.append(assistantItem)

            let snapshot = apiMessages
            let temp = temperature
            let thinking = enableThinking
            let tools = enableTools ? LocalTools.schema : nil

            let callbacks = StreamCallbacks(
                onThinking: { [weak self] chunk in
                    Task { @MainActor in
                        guard let self, let idx = self.messages.firstIndex(where: { $0.id == assistantID }) else { return }
                        self.messages[idx].thinking += chunk
                    }
                },
                onContent: { [weak self] chunk in
                    Task { @MainActor in
                        guard let self, let idx = self.messages.firstIndex(where: { $0.id == assistantID }) else { return }
                        self.messages[idx].content += chunk
                        self.voice.enqueueStreamingChunk(chunk)
                    }
                }
            )

            do {
                let res = try await engine.generate(
                    messages: snapshot,
                    tools: tools,
                    temperature: temp,
                    maxTokens: 2048,
                    enableThinking: thinking,
                    callbacks: callbacks
                )

                if let idx = messages.firstIndex(where: { $0.id == assistantID }) {
                    messages[idx].content = res.content
                    messages[idx].thinking = res.thinking
                    messages[idx].stats = formatStats(timings: res.timings).trimmingCharacters(in: .whitespaces)
                    if res.content.isEmpty && res.thinking.isEmpty && !res.toolCalls.isEmpty {
                        messages.remove(at: idx)
                    }
                }

                if res.interrupted {
                    voice.stopSpeaking()
                    if !res.content.isEmpty {
                        apiMessages.append(["role": "assistant", "content": res.content])
                    }
                    return
                }

                if res.toolCalls.isEmpty {
                    voice.flushStreamingSpeech()
                    if !res.content.isEmpty {
                        apiMessages.append(["role": "assistant", "content": res.content])
                    }
                    return
                }

                var assistantAPI: [String: Any] = [
                    "role": "assistant",
                    "tool_calls": res.toolCalls.map { $0.toJSON() }
                ]
                assistantAPI["content"] = res.content.isEmpty ? NSNull() : res.content
                apiMessages.append(assistantAPI)

                for tc in res.toolCalls {
                    let parsedArgs: [String: Any]
                    if let data = tc.arguments.data(using: .utf8),
                       let dict = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
                        parsedArgs = dict
                    } else {
                        parsedArgs = [:]
                    }

                    let preview = LocalTools.formatPreview(name: tc.name, args: parsedArgs)
                    let wasAutoApproved = approvedTools.contains(tc.name)
                        || (autoApproveMemory && LocalTools.memoryToolNames.contains(tc.name))
                    let decision: LocalTools.ConfirmationDecision
                    if wasAutoApproved {
                        decision = .allow
                    } else {
                        decision = await withCheckedContinuation { cont in
                            self.pendingApproval = PendingToolApproval(
                                name: tc.name,
                                preview: preview,
                                continuation: cont
                            )
                        }
                    }

                    switch decision {
                    case .quit:
                        toolHistory = historyStore.appendToolRecord(
                            ToolExecutionRecord(toolName: tc.name, preview: tc.arguments, status: "Cancelled", summary: "User cancelled tool execution")
                        ).toolRecords
                        apiMessages.append([
                            "role": "tool",
                            "tool_call_id": tc.id,
                            "content": LocalTools.jsonString(["error": "User cancelled tool execution."])
                        ])
                        return
                    case .deny:
                        toolHistory = historyStore.appendToolRecord(
                            ToolExecutionRecord(toolName: tc.name, preview: tc.arguments, status: "Denied", summary: "Denied by user")
                        ).toolRecords
                        messages.append(ChatMessageItem(role: .tool, content: "Denied by user", toolName: tc.name))
                        apiMessages.append([
                            "role": "tool",
                            "tool_call_id": tc.id,
                            "content": LocalTools.jsonString([
                                "error": "User denied execution of this tool. Do not retry this tool call; reply directly to the user."
                            ])
                        ])
                    case .allow:
                        let toolName = tc.name
                        let store = memoryStore
                        let (resultStr, summary) = await Task.detached(priority: .userInitiated) {
                            LocalTools.execute(name: toolName, args: parsedArgs, memoryStore: store)
                        }.value
                        toolHistory = historyStore.appendToolRecord(
                            ToolExecutionRecord(
                                toolName: toolName,
                                preview: tc.arguments,
                                status: wasAutoApproved ? "Auto-approved" : "Allowed",
                                summary: summary
                            )
                        ).toolRecords
                        if LocalTools.memoryToolNames.contains(toolName) {
                            refreshMemoryFiles()
                            refreshSystemMessage()
                        }
                        messages.append(ChatMessageItem(role: .tool, content: summary, toolName: tc.name))
                        apiMessages.append([
                            "role": "tool",
                            "tool_call_id": tc.id,
                            "content": resultStr
                        ])
                    }
                }
            } catch {
                if let idx = messages.firstIndex(where: { $0.id == assistantID }),
                   messages[idx].content.isEmpty && messages[idx].thinking.isEmpty {
                    messages.remove(at: idx)
                }
                messages.append(ChatMessageItem(role: .error, content: error.localizedDescription))
                return
            }
        }
    }
}
