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
            CommandGroup(after: .newItem) {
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
