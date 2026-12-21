import AppKit
import SwiftUI

final class LocalAIAppDelegate: NSObject, NSApplicationDelegate {
    var onWillTerminate: (() -> Void)?

    func applicationWillTerminate(_ notification: Notification) {
        onWillTerminate?()
    }
}

/// Tracks all open independent Local AI windows, routes Menu Bar commands to the focused window,
/// and shares settings/API keys/MCP servers/Media Manager safely across windows.
@MainActor
final class AppWindowRegistry: ObservableObject {
    let externalAPIs = ExternalAPISettingsStore()
    let mcpStore = MCPSettingsStore()
    let primaryViewModel: ChatViewModel
    lazy var sharedMediaManager: MediaManagerViewModel = {
        let mgr = MediaManagerViewModel(externalAPIs: externalAPIs, mcpStore: mcpStore)
        mgr.onAttachImageToChat = { [weak self] url in
            self?.activeViewModel.addAttachments(urls: [url])
        }
        return mgr
    }()

    @Published private(set) var focusedViewModel: ChatViewModel?
    private var openWindows: [UUID: WeakWindowBox] = [:]
    private var nsWindowsByID: [UUID: WeakNSWindowBox] = [:]
    private var primaryClaimed = false

    private final class WeakWindowBox {
        weak var vm: ChatViewModel?
        init(_ vm: ChatViewModel) { self.vm = vm }
    }

    private final class WeakNSWindowBox {
        weak var window: NSWindow?
        init(_ window: NSWindow) { self.window = window }
    }

    init(autoLoadModel: Bool) {
        self.primaryViewModel = ChatViewModel(
            externalAPIs: externalAPIs,
            mcpStore: mcpStore,
            autoLoadModel: autoLoadModel,
            isSecondaryWindow: false
        )
        self.focusedViewModel = primaryViewModel
        self.openWindows[primaryViewModel.windowID] = WeakWindowBox(primaryViewModel)
    }

    var activeViewModel: ChatViewModel {
        focusedViewModel ?? primaryViewModel
    }

    func viewModel(for windowID: UUID) -> ChatViewModel? {
        if let vm = openWindows[windowID]?.vm {
            return vm
        }
        if primaryViewModel.windowID == windowID {
            return primaryViewModel
        }
        return focusedViewModel ?? primaryViewModel
    }

    func registerNSWindow(_ window: NSWindow, for windowID: UUID) {
        nsWindowsByID[windowID] = WeakNSWindowBox(window)
    }

    func bringMainWindowToFront(windowID: UUID) {
        if let win = nsWindowsByID[windowID]?.window {
            win.makeKeyAndOrderFront(nil)
            return
        }
        if let fallback = nsWindowsByID[primaryViewModel.windowID]?.window {
            fallback.makeKeyAndOrderFront(nil)
        }
    }

    /// Returns the primary ViewModel for the very first window, and a brand-new independent
    /// ViewModel for every additional window opened via File → New Window (`⌘N`).
    func makeWindowViewModel(autoLoadModel: Bool) -> ChatViewModel {
        if !primaryClaimed {
            primaryClaimed = true
            openWindows[primaryViewModel.windowID] = WeakWindowBox(primaryViewModel)
            return primaryViewModel
        }
        let vm = ChatViewModel(
            externalAPIs: externalAPIs,
            mcpStore: mcpStore,
            autoLoadModel: autoLoadModel,
            isSecondaryWindow: true
        )
        openWindows[vm.windowID] = WeakWindowBox(vm)
        return vm
    }

    func markFocused(_ vm: ChatViewModel) {
        openWindows[vm.windowID] = WeakWindowBox(vm)
        if focusedViewModel?.windowID != vm.windowID {
            focusedViewModel = vm
        }
    }

    func unregister(_ vm: ChatViewModel) {
        openWindows.removeValue(forKey: vm.windowID)
        nsWindowsByID.removeValue(forKey: vm.windowID)
        if vm.windowID == primaryViewModel.windowID {
            primaryClaimed = false
        }
        if focusedViewModel?.windowID == vm.windowID {
            focusedViewModel = openWindows.values.compactMap(\.vm).first ?? primaryViewModel
        }
    }

    func shutdownAllForTermination() {
        for box in openWindows.values {
            box.vm?.persistCurrentSession()
            box.vm?.saveWorkspaceState()
            box.vm?.stopBuiltInMCPServer()
            box.vm?.voice.shutdown()
            box.vm?.stopGenerating()
            box.vm?.stopSubchatGenerating()
        }
        SharedLocalMetalPool.shared.shutdownAll()
    }
}

/// Observes when its host `NSWindow` attaches and becomes key so Menu Bar commands and Sub-Chat returns target the exact window.
private struct WindowKeyObserver: NSViewRepresentable {
    var onAttach: (NSWindow) -> Void = { _ in }
    var onBecomeKey: () -> Void

    func makeCoordinator() -> Coordinator {
        Coordinator(onAttach: onAttach, onBecomeKey: onBecomeKey)
    }

    func makeNSView(context: Context) -> NSView {
        let view = NSView()
        DispatchQueue.main.async { [weak view] in
            if let win = view?.window {
                context.coordinator.attach(to: win)
            }
        }
        return view
    }

    func updateNSView(_ nsView: NSView, context: Context) {
        context.coordinator.onAttach = onAttach
        context.coordinator.onBecomeKey = onBecomeKey
        if let win = nsView.window {
            context.coordinator.attach(to: win)
        }
    }

    final class Coordinator: NSObject {
        var onAttach: (NSWindow) -> Void
        var onBecomeKey: () -> Void
        private weak var observedWindow: NSWindow?
        private var observer: NSObjectProtocol?

        init(onAttach: @escaping (NSWindow) -> Void, onBecomeKey: @escaping () -> Void) {
            self.onAttach = onAttach
            self.onBecomeKey = onBecomeKey
        }

        func attach(to window: NSWindow) {
            guard observedWindow !== window else { return }
            if let obs = observer {
                NotificationCenter.default.removeObserver(obs)
            }
            observedWindow = window
            onAttach(window)
            observer = NotificationCenter.default.addObserver(
                forName: NSWindow.didBecomeKeyNotification,
                object: window,
                queue: .main
            ) { [weak self] _ in
                self?.onBecomeKey()
            }
            if window.isKeyWindow {
                onBecomeKey()
            }
        }

        deinit {
            if let obs = observer {
                NotificationCenter.default.removeObserver(obs)
            }
        }
    }
}

/// Hosts one completely independent Local AI chat/media window.
private struct ChatWindowHostView: View {
    @ObservedObject var registry: AppWindowRegistry
    @StateObject private var viewModel: ChatViewModel

    init(registry: AppWindowRegistry, autoLoadModel: Bool) {
        self.registry = registry
        _viewModel = StateObject(wrappedValue: registry.makeWindowViewModel(autoLoadModel: autoLoadModel))
    }

    var body: some View {
        ContentView(
            viewModel: viewModel,
            voice: viewModel.voice,
            externalAPIs: viewModel.externalAPIs,
            mcpStore: viewModel.mcpStore
        )
        .frame(minWidth: 760, minHeight: 480)
        .preferredColorScheme(viewModel.appearance.colorScheme)
        .background(
            WindowKeyObserver(
                onAttach: { win in
                    registry.registerNSWindow(win, for: viewModel.windowID)
                },
                onBecomeKey: {
                    registry.markFocused(viewModel)
                }
            )
        )
        .onAppear {
            viewModel.applyAppearance()
            registry.markFocused(viewModel)
        }
        .onDisappear {
            if viewModel.isSecondaryWindow {
                viewModel.shutdownWindow()
            } else {
                viewModel.persistCurrentSession()
                viewModel.saveWorkspaceState()
            }
            registry.unregister(viewModel)
        }
    }
}

@main
struct LocalAIGUIApp: App {
    @NSApplicationDelegateAdaptor(LocalAIAppDelegate.self) private var appDelegate
    @Environment(\.openWindow) private var openWindow
    @StateObject private var registry: AppWindowRegistry
    private let autoLoadModel: Bool

    init() {
        let isScreenshotMode = CommandLine.arguments.contains("--render-screenshots")
        self.autoLoadModel = !isScreenshotMode
        let reg = AppWindowRegistry(autoLoadModel: !isScreenshotMode)
        _registry = StateObject(wrappedValue: reg)

        DispatchQueue.main.async {
            if let icon = NSImage(named: "AppIcon") {
                NSApplication.shared.applicationIconImage = icon
            } else if let url = Bundle.main.url(forResource: "AppIcon", withExtension: "icns"),
                      let icon = NSImage(contentsOf: url) {
                NSApplication.shared.applicationIconImage = icon
            }

            if let idx = CommandLine.arguments.firstIndex(of: "--render-screenshots"),
               idx + 1 < CommandLine.arguments.count {
                let outDir = URL(fileURLWithPath: CommandLine.arguments[idx + 1])
                Task { @MainActor in
                    try? await Task.sleep(nanoseconds: 300_000_000)
                    await ScreenshotExporter.renderAll(to: outDir)
                    NSApplication.shared.terminate(nil)
                    Foundation.exit(0)
                }
            }
        }
    }

    private var activeVM: ChatViewModel {
        registry.activeViewModel
    }

    var body: some Scene {
        // Value-keyed WindowGroup guarantees `openWindow(id: "chat-window", value: UUID())` ALWAYS opens
        // a brand-new simultaneous window without closing or replacing any existing window!
        WindowGroup("Local AI", id: "chat-window", for: UUID.self) { _ in
            ChatWindowHostView(registry: registry, autoLoadModel: autoLoadModel)
                .onAppear {
                    let reg = registry
                    appDelegate.onWillTerminate = {
                        MainActor.assumeIsolated {
                            reg.shutdownAllForTermination()
                        }
                    }
                }
        } defaultValue: {
            UUID()
        }
        .defaultSize(width: 1240, height: 700)
        .commands {
            // App Menu: About & Settings
            CommandGroup(replacing: .appInfo) {
                Button("About \(AppMetadata.appName)") {
                    let credits = NSMutableAttributedString(
                        string: "Developer: \(AppMetadata.developerName)\nEmail: \(AppMetadata.developerEmail)\n\(AppMetadata.repositoryURL)\n\nPowered in-process by llama.cpp on Apple Silicon Metal.",
                        attributes: [
                            .font: NSFont.systemFont(ofSize: 11),
                            .foregroundColor: NSColor.secondaryLabelColor
                        ]
                    )
                    NSApplication.shared.orderFrontStandardAboutPanel(options: [
                        .applicationName: AppMetadata.appName,
                        .applicationVersion: AppMetadata.version,
                        .credits: credits,
                        .init(rawValue: "Copyright"): AppMetadata.copyright
                    ])
                }
            }

            CommandGroup(replacing: .appSettings) {
                Button("Settings & Model Downloads…") {
                    activeVM.refreshModels()
                    activeVM.showSettingsSheet = true
                }
                .keyboardShortcut(",", modifiers: .command)
            }

            // File Menu: New Window (⌘N), New Chat (⌘K), Import, Export, Settings
            CommandGroup(replacing: .newItem) {
                Button("New Window") {
                    openWindow(id: "chat-window", value: UUID())
                }
                .keyboardShortcut("n", modifiers: .command)

                Button("New Conversation") {
                    activeVM.clearConversation()
                }
                .keyboardShortcut("k", modifiers: .command)

                Button("New Conversation Folder…") {
                    activeVM.showSidebar = true
                    activeVM.showNewFolderSheet = true
                }
                .keyboardShortcut("n", modifiers: [.command, .shift])

                Divider()

                Button("Attach Files…") {
                    activeVM.attachFilesPanel()
                }
                .keyboardShortcut("u", modifiers: .command)

                Divider()

                Button("Import Conversation…") {
                    activeVM.importConversationPanel()
                }
                .keyboardShortcut("i", modifiers: .command)

                Button("Export Conversation…") {
                    activeVM.exportConversationPanel()
                }
                .keyboardShortcut("e", modifiers: .command)
                .disabled(activeVM.messages.isEmpty)

                Divider()

                Button("Open GGUF Model…") {
                    activeVM.pickModelFile()
                }
                .keyboardShortcut("o", modifiers: .command)

                Button("Settings & Models…") {
                    activeVM.refreshModels()
                    activeVM.showSettingsSheet = true
                }
            }

            // View Menu: Toggle Conversations Sidebar & Appearance (Light / Dark / System)
            CommandGroup(after: .sidebar) {
                Button(activeVM.showSidebar ? "Hide Conversations Sidebar" : "Show Conversations Sidebar") {
                    withAnimation(.easeInOut(duration: 0.16)) {
                        activeVM.showSidebar.toggle()
                    }
                }
                .keyboardShortcut("\\", modifiers: .command)

                Button(activeVM.showInspector ? "Hide Model Controls Panel" : "Show Model Controls Panel") {
                    withAnimation(.easeInOut(duration: 0.16)) {
                        activeVM.showInspector.toggle()
                    }
                }
                .keyboardShortcut("\\", modifiers: [.command, .option])

                Divider()

                Picker("Appearance", selection: Binding(
                    get: { activeVM.appearance },
                    set: { activeVM.appearance = $0 }
                )) {
                    ForEach(AppAppearance.allCases) { mode in
                        Label(mode.label, systemImage: mode.icon).tag(mode)
                    }
                }

                Button("Toggle Light / Dark Mode") {
                    activeVM.toggleLightDarkAppearance()
                }
                .keyboardShortcut("d", modifiers: [.command, .shift])
            }

            // Tools Menu: History, Memory, Toggles, Approvals
            CommandMenu("Tools") {
                Button("History…") {
                    activeVM.persistCurrentSession()
                    activeVM.refreshHistory()
                    activeVM.showHistorySheet = true
                }
                .keyboardShortcut("y", modifiers: .command)

                Menu("LLM") {
                    Button("Train…") {
                        openWindow(id: "llm-trainer")
                    }
                    .keyboardShortcut("t", modifiers: [.command, .shift])
                }

                Menu("Media") {
                    Button("Manager…") {
                        openWindow(id: "media-manager")
                    }
                    .keyboardShortcut("i", modifiers: [.command, .shift])
                }

                Divider()

                Button("Memory Files (.md)…") {
                    activeVM.refreshMemoryFiles()
                    activeVM.showMemorySheet = true
                }
                .keyboardShortcut("m", modifiers: .command)

                Button("Open Memory Folder in Finder") {
                    activeVM.openMemoryFolderInFinder()
                }

                Divider()

                Toggle("Enable Local Tool-Calling", isOn: Binding(
                    get: { activeVM.enableTools },
                    set: { activeVM.enableTools = $0 }
                ))
                Toggle("Enable Thinking / Reasoning Mode", isOn: Binding(
                    get: { activeVM.enableThinking },
                    set: { activeVM.enableThinking = $0 }
                ))
                Toggle("Auto-Approve Markdown Memory Saves", isOn: Binding(
                    get: { activeVM.autoApproveMemory },
                    set: { activeVM.autoApproveMemory = $0 }
                ))

                Divider()

                Toggle("Spoken Responses (Text-to-Speech)", isOn: Binding(
                    get: { activeVM.voice.spokenResponsesEnabled },
                    set: { activeVM.voice.spokenResponsesEnabled = $0 }
                ))
                Toggle("Voice Input (Microphone)", isOn: Binding(
                    get: { activeVM.voice.microphoneEnabled },
                    set: { activeVM.voice.microphoneEnabled = $0 }
                ))

                Button("Toggle Microphone Listening") {
                    activeVM.voice.toggleListening(existingDraft: activeVM.inputText)
                }
                .keyboardShortcut("l", modifiers: .command)
                .disabled(!activeVM.voice.microphoneEnabled || activeVM.isLoadingModel)

                Button("Stop Speaking") {
                    activeVM.voice.stopSpeaking()
                }
                .disabled(!activeVM.voice.isSpeaking)

                Divider()

                Button("Reset Session Tool Approvals") {
                    activeVM.resetSessionToolApprovals()
                }

                Divider()

                Button("Stop Generating") {
                    activeVM.stopGenerating()
                }
                .keyboardShortcut(".", modifiers: .command)
                .disabled(!activeVM.isGenerating)
            }

            // Help Menu: Native Help Guide + GitHub Wiki
            CommandGroup(replacing: .help) {
                Button("Local AI Help") {
                    activeVM.showHelpSheet = true
                }
                .keyboardShortcut("?", modifiers: .command)

                Button("Open GitHub Wiki") {
                    if let url = URL(string: "https://github.com/m4573rn3rd-sketch/-local_ai/wiki") {
                        NSWorkspace.shared.open(url)
                    }
                }

                Button("Open LocalAI Memory Folder") {
                    activeVM.openMemoryFolderInFinder()
                }
            }
        }

        Window("LLM Trainer — Swift .gguf Studio", id: "llm-trainer") {
            LLMTrainerWindowView(chatViewModel: registry.primaryViewModel)
                .preferredColorScheme(registry.primaryViewModel.appearance.colorScheme)
        }
        .defaultSize(width: 920, height: 640)

        Window("Media Manager", id: "media-manager") {
            MediaManagerWindowView(media: registry.sharedMediaManager)
                .preferredColorScheme(registry.primaryViewModel.appearance.colorScheme)
        }
        .defaultSize(width: 960, height: 640)

        WindowGroup("Sub-Conversation", id: "subchat-window", for: SubchatWindowRequest.self) { $req in
            if let req, let targetVM = registry.viewModel(for: req.windowID) {
                SubConversationWindowView(
                    parentMessageID: req.parentMessageID,
                    viewModel: targetVM,
                    voice: targetVM.voice,
                    externalAPIs: targetVM.externalAPIs,
                    mcpStore: targetVM.mcpStore,
                    onReturnToMain: {
                        registry.bringMainWindowToFront(windowID: req.windowID)
                    }
                )
                .preferredColorScheme(targetVM.appearance.colorScheme)
            } else {
                Text("Sub-Conversation parent chat is no longer open.")
                    .foregroundStyle(.secondary)
                    .frame(minWidth: 400, minHeight: 240)
            }
        }
        .defaultSize(width: 780, height: 620)
    }
}

@MainActor
private enum ScreenshotExporter {
    static func renderAll(to outputDir: URL) async {
        let fm = FileManager.default
        try? fm.createDirectory(at: outputDir, withIntermediateDirectories: true)

        let tempRoot = fm.temporaryDirectory.appendingPathComponent("localai-shot-\(UUID().uuidString)")
        defer { try? fm.removeItem(at: tempRoot) }

        let memStore = MemoryStore(directory: tempRoot.appendingPathComponent("memory"))
        _ = try? memStore.appendEntry(topic: nil, entry: "Developer: Brandon McClain — prefers native Swift & Apple Silicon Metal.")
        _ = try? memStore.appendEntry(topic: nil, entry: "Runs 8 GB Apple Silicon Mac with Qwen3.5-4B, Phi-4-mini, and Gemma 3n.")
        _ = try? memStore.appendEntry(topic: "projects", entry: "Building local_ai (SwiftUI + llama.cpp) and MOPy Fish macOS.")

        let histStore = ChatHistoryStore(directory: tempRoot.appendingPathComponent("history"))
        let (workFolder, _) = histStore.createFolder(name: "Coding", icon: "terminal")
        let (researchFolder, _) = histStore.createFolder(name: "Research", icon: "sparkles")
        _ = histStore.createFolder(name: "Personal", icon: "star")

        let mainSession = SavedChatSession(
            title: "Summarize release notes & check git status",
            createdAt: Date().addingTimeInterval(-900),
            updatedAt: Date().addingTimeInterval(-60),
            modelName: "Qwen3.5-4B-Q4_K_M.gguf",
            messages: [
                PersistedChatMessage(role: .user, content: "Summarize the attached notes and check my git branch."),
                PersistedChatMessage(role: .tool, content: "exit 0 — main (clean working tree)", toolName: "run_command"),
                PersistedChatMessage(
                    role: .assistant,
                    content: "You're on branch **main** with a clean working tree.\n\n**Summary of `release-notes.md`:**\n- Collapsible left **Conversations & Folders** sidebar (`⌘\\`)\n- Collapsible right **Model Controls & Token Usage** panel (`⌥⌘\\`)\n- File attachments for text, code, PDFs, and vision images (`⌘U`)\n- Native Swift **Voice Input (`⌘L`)** & **Spoken Responses**",
                    thinking: "Checked the current git branch and summarized the attached Markdown file concisely.",
                    stats: "[92 tok @ 21.4 tok/s | prompt 418 tok @ 265 tok/s]"
                )
            ],
            folderID: workFolder.id,
            isPinned: true
        )
        let s2 = SavedChatSession(
            title: "Compare Gemma 3n E4B vs Gemini 2.5 Flash",
            createdAt: Date().addingTimeInterval(-3600),
            updatedAt: Date().addingTimeInterval(-1800),
            modelName: "Gemini: gemini-2.5-flash",
            messages: [
                PersistedChatMessage(role: .user, content: "Compare Gemma 3n E4B locally vs Gemini 2.5 Flash in the cloud."),
                PersistedChatMessage(role: .assistant, content: "Gemma 3n E4B runs 100% offline on Metal; Gemini 2.5 Flash adds fast multimodal vision & large context.")
            ],
            folderID: researchFolder.id
        )
        let s3 = SavedChatSession(
            title: "What is the speed of light?",
            createdAt: Date().addingTimeInterval(-7200),
            updatedAt: Date().addingTimeInterval(-5400),
            modelName: "Phi-4-mini-instruct-Q4_K_M.gguf",
            messages: [
                PersistedChatMessage(role: .user, content: "What is the speed of light?"),
                PersistedChatMessage(role: .assistant, content: "Approximately 299,792 kilometers per second in a vacuum.")
            ],
            folderID: nil
        )
        _ = histStore.upsertSession(s3)
        _ = histStore.upsertSession(s2)
        _ = histStore.upsertSession(mainSession)
        _ = histStore.recordTokenUsage(isCloud: false, providerKey: nil, promptTokens: 4820, completionTokens: 1640)
        _ = histStore.recordTokenUsage(isCloud: true, providerKey: "gemini", promptTokens: 2150, completionTokens: 890)
        _ = histStore.recordTokenUsage(isCloud: true, providerKey: "claude", promptTokens: 960, completionTokens: 410)

        let apiStore = ExternalAPISettingsStore(storageURL: tempRoot.appendingPathComponent("api_keys.json"))
        apiStore.geminiKey = "demo-masked-key-placeholder"
        apiStore.claudeKey = "demo-masked-key-placeholder"
        apiStore.geminiModel = "gemini-2.5-flash"
        apiStore.openaiModel = "gpt-4o-mini"
        apiStore.claudeModel = "claude-sonnet-4-20250514"

        let demoMCP = MCPSettingsStore(storageURL: tempRoot.appendingPathComponent("mcp_servers.json"))
        _ = demoMCP.addServer(name: "MCP Server", url: "http://mcp-host.local:8090/mcp", modelName: "qwen2.5:0.5b")

        let vm = ChatViewModel(
            memoryStore: memStore,
            historyStore: histStore,
            externalAPIs: apiStore,
            mcpStore: demoMCP,
            autoLoadModel: false
        )
        vm.refreshHistory()
        vm.refreshMemoryFiles()
        let demoModelURL = vm.modelsDir.appendingPathComponent("Qwen3.5-4B-Q4_K_M.gguf")
        vm.activeSelection = .local(demoModelURL)
        vm.selectedModelURL = demoModelURL
        vm.isLoadingModel = false
        vm.modelStatus = "Qwen3.5-4B-Q4_K_M.gguf (qwen35 4B Q4_K_M, ctx 4096) — Metal ready"
        vm.showSidebar = true
        vm.showInspector = true
        vm.messages = [
            ChatMessageItem(
                role: .user,
                content: "Summarize the attached notes and check my git branch.",
                attachmentLabels: ["release-notes.md (2.4 KB)"]
            ),
            ChatMessageItem(role: .tool, content: "exit 0 — main (clean working tree)", toolName: "run_command"),
            ChatMessageItem(
                role: .assistant,
                content: "You're on branch **main** with a clean working tree.\n\n**Summary of `release-notes.md`:**\n- Collapsible left **Conversations & Folders** sidebar (`⌘\\`)\n- Collapsible right **Model Controls & Token Usage** panel (`⌥⌘\\`)\n- File attachments for text, code, PDFs, and vision images (`⌘U`)\n- Native Swift **Voice Input (`⌘L`)** & **Spoken Responses**",
                thinking: "Checked the current git branch and summarized the attached Markdown file concisely.",
                stats: "[92 tok @ 21.4 tok/s | prompt 418 tok @ 265 tok/s]"
            )
        ]
        vm.pendingAttachments = [
            ChatAttachment(
                filename: "architecture.pdf",
                fileExtension: "pdf",
                byteCount: 48_200,
                originalPath: "/tmp/architecture.pdf",
                kind: .text("Demo PDF")
            )
        ]

        // 1. Dark Mode 3-pane Chat Window
        await renderView(
            ContentView(viewModel: vm, voice: vm.voice, externalAPIs: vm.externalAPIs, mcpStore: vm.mcpStore),
            size: NSSize(width: 1240, height: 720),
            appearance: .darkAqua,
            to: outputDir.appendingPathComponent("localai-chat.png")
        )

        // 2. Light Mode 3-pane Chat Window
        await renderView(
            ContentView(viewModel: vm, voice: vm.voice, externalAPIs: vm.externalAPIs, mcpStore: vm.mcpStore),
            size: NSSize(width: 1240, height: 720),
            appearance: .aqua,
            to: outputDir.appendingPathComponent("localai-chat-light.png")
        )

        // 3. Settings Sheet (Appearance, Voice & Audio, External APIs, External MCP, Model Downloader)
        await renderView(
            SettingsSheetView(viewModel: vm, downloader: vm.downloader, voice: vm.voice, externalAPIs: vm.externalAPIs, mcpStore: vm.mcpStore),
            size: NSSize(width: 700, height: 640),
            appearance: .darkAqua,
            to: outputDir.appendingPathComponent("localai-settings.png")
        )

        // 4. Persistent Markdown Memory Manager Sheet
        await renderView(
            MemoryManagerSheet(viewModel: vm),
            size: NSSize(width: 740, height: 520),
            appearance: .darkAqua,
            to: outputDir.appendingPathComponent("localai-memory.png")
        )
    }

    private static func renderView<V: View>(
        _ view: V,
        size: NSSize,
        appearance name: NSAppearance.Name,
        to url: URL
    ) async {
        let nsApp = NSAppearance(named: name)
        NSApplication.shared.appearance = nsApp
        let scheme: ColorScheme = (name == .darkAqua) ? .dark : .light

        let wrapped = view
            .frame(width: size.width, height: size.height)
            .background(Color(nsColor: .windowBackgroundColor))
            .environment(\.colorScheme, scheme)

        let hosting = NSHostingView(rootView: wrapped)
        hosting.frame = NSRect(origin: .zero, size: size)
        hosting.appearance = nsApp

        let window = NSWindow(
            contentRect: NSRect(origin: NSPoint(x: -4000, y: -4000), size: size),
            styleMask: [.titled, .closable, .resizable],
            backing: .buffered,
            defer: false
        )
        window.appearance = nsApp
        window.backgroundColor = .windowBackgroundColor
        window.title = "Local AI"
        window.contentView = hosting
        window.orderFront(nil)

        // Let SwiftUI complete layout & state updates
        for _ in 0..<5 {
            hosting.layoutSubtreeIfNeeded()
            try? await Task.sleep(nanoseconds: 80_000_000)
        }
        hosting.layoutSubtreeIfNeeded()

        let bounds = hosting.bounds
        let scale: CGFloat = 2.0
        guard let rep = NSBitmapImageRep(
            bitmapDataPlanes: nil,
            pixelsWide: Int(bounds.width * scale),
            pixelsHigh: Int(bounds.height * scale),
            bitsPerSample: 8,
            samplesPerPixel: 4,
            hasAlpha: true,
            isPlanar: false,
            colorSpaceName: .deviceRGB,
            bytesPerRow: 0,
            bitsPerPixel: 0
        ) else {
            window.orderOut(nil)
            return
        }
        rep.size = bounds.size

        // Paint opaque window background first so transparent ScrollView/Sheet regions never turn white
        if let ctx = NSGraphicsContext(bitmapImageRep: rep) {
            NSGraphicsContext.saveGraphicsState()
            NSGraphicsContext.current = ctx
            nsApp?.performAsCurrentDrawingAppearance {
                NSColor.windowBackgroundColor.setFill()
                bounds.fill()
            }
            NSGraphicsContext.restoreGraphicsState()
        }

        hosting.cacheDisplay(in: bounds, to: rep)

        if let png = rep.representation(using: .png, properties: [:]) {
            try? png.write(to: url, options: .atomic)
        }
        window.orderOut(nil)
    }
}
