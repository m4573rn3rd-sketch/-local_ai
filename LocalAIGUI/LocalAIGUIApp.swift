import AppKit
import SwiftUI

@main
struct LocalAIGUIApp: App {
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
            ContentView(viewModel: viewModel)
                .frame(minWidth: 640, minHeight: 480)
        }
        .defaultSize(width: 820, height: 640)
        .commands {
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

            CommandGroup(after: .newItem) {
                Button("Memory Files (.md)") {
                    viewModel.refreshMemoryFiles()
                    viewModel.showMemorySheet = true
                }
                .keyboardShortcut("m", modifiers: .command)

                Button("Clear Conversation") {
                    viewModel.clearConversation()
                }
                .keyboardShortcut("k", modifiers: .command)

                Button("Stop Generating") {
                    viewModel.stopGenerating()
                }
                .keyboardShortcut(".", modifiers: .command)
                .disabled(!viewModel.isGenerating)
            }
        }
    }
}
