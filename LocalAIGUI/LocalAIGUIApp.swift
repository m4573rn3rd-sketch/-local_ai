import AppKit
import SwiftUI

final class LocalAIAppDelegate: NSObject, NSApplicationDelegate {
    var onWillTerminate: (() -> Void)?

    func applicationWillTerminate(_ notification: Notification) {
        onWillTerminate?()
    }
}

@main
struct LocalAIGUIApp: App {
    @NSApplicationDelegateAdaptor(LocalAIAppDelegate.self) private var appDelegate
    @Environment(\.openWindow) private var openWindow
    @StateObject private var viewModel: ChatViewModel

    init() {
        let isScreenshotMode = CommandLine.arguments.contains("--render-screenshots")
        _viewModel = StateObject(wrappedValue: ChatViewModel(autoLoadModel: !isScreenshotMode))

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

    var body: some Scene {
        WindowGroup("Local AI") {
            ContentView(
                viewModel: viewModel,
                voice: viewModel.voice,
                externalAPIs: viewModel.externalAPIs,
                mcpStore: viewModel.mcpStore
            )
                .frame(minWidth: 760, minHeight: 480)
                .preferredColorScheme(viewModel.appearance.colorScheme)
                .onAppear {
                    let vm = viewModel
                    vm.applyAppearance()
                    appDelegate.onWillTerminate = {
                        MainActor.assumeIsolated {
                            vm.persistCurrentSession()
                            vm.shutdownForTermination()
                        }
                    }
                }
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
                    viewModel.refreshModels()
                    viewModel.showSettingsSheet = true
                }
                .keyboardShortcut(",", modifiers: .command)
            }

            // File Menu: New Chat, Import, Export, Settings
            CommandGroup(after: .newItem) {
                Button("New Conversation") {
                    viewModel.clearConversation()
                }
                .keyboardShortcut("k", modifiers: .command)

                Button("New Conversation Folder…") {
                    viewModel.showSidebar = true
                    viewModel.showNewFolderSheet = true
                }
                .keyboardShortcut("n", modifiers: [.command, .shift])

                Divider()

                Button("Attach Files…") {
                    viewModel.attachFilesPanel()
                }
                .keyboardShortcut("u", modifiers: .command)

                Divider()

                Button("Import Conversation…") {
                    viewModel.importConversationPanel()
                }
                .keyboardShortcut("i", modifiers: .command)

                Button("Export Conversation…") {
                    viewModel.exportConversationPanel()
                }
                .keyboardShortcut("e", modifiers: .command)
                .disabled(viewModel.messages.isEmpty)

                Divider()

                Button("Open GGUF Model…") {
                    viewModel.pickModelFile()
                }
                .keyboardShortcut("o", modifiers: .command)

                Button("Settings & Models…") {
                    viewModel.refreshModels()
                    viewModel.showSettingsSheet = true
                }
            }

            // View Menu: Toggle Conversations Sidebar & Appearance (Light / Dark / System)
            CommandGroup(after: .sidebar) {
                Button(viewModel.showSidebar ? "Hide Conversations Sidebar" : "Show Conversations Sidebar") {
                    withAnimation(.easeInOut(duration: 0.16)) {
                        viewModel.showSidebar.toggle()
                    }
                }
                .keyboardShortcut("\\", modifiers: .command)

                Button(viewModel.showInspector ? "Hide Model Controls Panel" : "Show Model Controls Panel") {
                    withAnimation(.easeInOut(duration: 0.16)) {
                        viewModel.showInspector.toggle()
                    }
                }
                .keyboardShortcut("\\", modifiers: [.command, .option])

                Divider()

                Picker("Appearance", selection: $viewModel.appearance) {
                    ForEach(AppAppearance.allCases) { mode in
                        Label(mode.label, systemImage: mode.icon).tag(mode)
                    }
                }

                Button("Toggle Light / Dark Mode") {
                    viewModel.toggleLightDarkAppearance()
                }
                .keyboardShortcut("d", modifiers: [.command, .shift])
            }

            // Tools Menu: History, Memory, Toggles, Approvals
            CommandMenu("Tools") {
                Button("History…") {
                    viewModel.persistCurrentSession()
                    viewModel.refreshHistory()
                    viewModel.showHistorySheet = true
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
                    viewModel.refreshMemoryFiles()
                    viewModel.showMemorySheet = true
                }
                .keyboardShortcut("m", modifiers: .command)

                Button("Open Memory Folder in Finder") {
                    viewModel.openMemoryFolderInFinder()
                }

                Divider()

                Toggle("Enable Local Tool-Calling", isOn: $viewModel.enableTools)
                Toggle("Enable Thinking / Reasoning Mode", isOn: $viewModel.enableThinking)
                Toggle("Auto-Approve Markdown Memory Saves", isOn: $viewModel.autoApproveMemory)

                Divider()

                Toggle("Spoken Responses (Text-to-Speech)", isOn: Binding(
                    get: { viewModel.voice.spokenResponsesEnabled },
                    set: { viewModel.voice.spokenResponsesEnabled = $0 }
                ))
                Toggle("Voice Input (Microphone)", isOn: Binding(
                    get: { viewModel.voice.microphoneEnabled },
                    set: { viewModel.voice.microphoneEnabled = $0 }
                ))

                Button("Toggle Microphone Listening") {
                    viewModel.voice.toggleListening(existingDraft: viewModel.inputText)
                }
                .keyboardShortcut("l", modifiers: .command)
                .disabled(!viewModel.voice.microphoneEnabled || viewModel.isLoadingModel)

                Button("Stop Speaking") {
                    viewModel.voice.stopSpeaking()
                }
                .disabled(!viewModel.voice.isSpeaking)

                Divider()

                Button("Reset Session Tool Approvals") {
                    viewModel.resetSessionToolApprovals()
                }

                Divider()

                Button("Stop Generating") {
                    viewModel.stopGenerating()
                }
                .keyboardShortcut(".", modifiers: .command)
                .disabled(!viewModel.isGenerating)
            }

            // Help Menu: Native Help Guide + GitHub Wiki
            CommandGroup(replacing: .help) {
                Button("Local AI Help") {
                    viewModel.showHelpSheet = true
                }
                .keyboardShortcut("?", modifiers: .command)

                Button("Open GitHub Wiki") {
                    if let url = URL(string: "https://github.com/m4573rn3rd-sketch/-local_ai/wiki") {
                        NSWorkspace.shared.open(url)
                    }
                }

                Button("Open LocalAI Memory Folder") {
                    viewModel.openMemoryFolderInFinder()
                }
            }
        }

        Window("LLM Trainer — Swift .gguf Studio", id: "llm-trainer") {
            LLMTrainerWindowView(chatViewModel: viewModel)
                .preferredColorScheme(viewModel.appearance.colorScheme)
        }
        .defaultSize(width: 920, height: 640)

        Window("Media Manager", id: "media-manager") {
            MediaManagerWindowView(media: viewModel.mediaManager)
                .preferredColorScheme(viewModel.appearance.colorScheme)
        }
        .defaultSize(width: 960, height: 640)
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
