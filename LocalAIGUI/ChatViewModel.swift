import AppKit
import Foundation
import SwiftUI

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
    @Published var showMemorySheet: Bool = false
    @Published var showSettingsSheet: Bool = false
    @Published var temperature: Double = 0.7
    @Published var pendingApproval: PendingToolApproval?

    let memoryStore: MemoryStore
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

    init(memoryStore: MemoryStore = .shared, autoLoadModel: Bool = true) {
        self.memoryStore = memoryStore
        refreshMemoryFiles()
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
        messages.removeAll()
        approvedTools.removeAll()
        refreshMemoryFiles()
        apiMessages = [ConversationStore.buildSystemMessage(base: baseSystemPrompt, toolsEnabled: enableTools, memoryStore: memoryStore)]
        if let eng = engine {
            Task { await eng.resetCache() }
        }
    }

    func stopGenerating() {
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
                    if !res.content.isEmpty {
                        apiMessages.append(["role": "assistant", "content": res.content])
                    }
                    return
                }

                if res.toolCalls.isEmpty {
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

                    let decision: LocalTools.ConfirmationDecision
                    if approvedTools.contains(tc.name)
                        || (autoApproveMemory && LocalTools.memoryToolNames.contains(tc.name)) {
                        decision = .allow
                    } else {
                        let preview = LocalTools.formatPreview(name: tc.name, args: parsedArgs)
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
                        apiMessages.append([
                            "role": "tool",
                            "tool_call_id": tc.id,
                            "content": LocalTools.jsonString(["error": "User cancelled tool execution."])
                        ])
                        return
                    case .deny:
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
