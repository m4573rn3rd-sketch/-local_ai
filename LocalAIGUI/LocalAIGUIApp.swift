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
    @StateObject private var viewModel = ChatViewModel()

    init() {
        DispatchQueue.main.async {
            if let icon = NSImage(named: "AppIcon") {
                NSApplication.shared.applicationIconImage = icon
            } else if let url = Bundle.main.url(forResource: "AppIcon", withExtension: "icns"),
                      let icon = NSImage(contentsOf: url) {
                NSApplication.shared.applicationIconImage = icon
            }
        }
    }

    var body: some Scene {
        WindowGroup("Local AI") {
            ContentView(viewModel: viewModel, voice: viewModel.voice, externalAPIs: viewModel.externalAPIs)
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
    }
}
