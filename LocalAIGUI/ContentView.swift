import AppKit
import SwiftUI

struct ContentView: View {
    @ObservedObject var viewModel: ChatViewModel

    var body: some View {
        VStack(spacing: 0) {
            statusBar
            Divider()
            messageList
            Divider()
            inputBar
        }
        .toolbar {
            ToolbarItemGroup(placement: .automatic) {
                Picker("Model", selection: Binding(
                    get: { viewModel.selectedModelURL },
                    set: { newURL in
                        viewModel.selectedModelURL = newURL
                        if let newURL { viewModel.loadModel(url: newURL) }
                    }
                )) {
                    ForEach(viewModel.availableModels, id: \.self) { url in
                        Text(url.lastPathComponent).tag(Optional(url))
                    }
                }
                .frame(maxWidth: 230)
                .disabled(viewModel.isGenerating || viewModel.isLoadingModel)

                Button {
                    viewModel.pickModelFile()
                } label: {
                    Label("Open GGUF", systemImage: "folder")
                }
                .help("Open a .gguf model file")
                .disabled(viewModel.isGenerating || viewModel.isLoadingModel)

                Toggle(isOn: $viewModel.enableThinking) {
                    Label("Thinking", systemImage: "brain")
                }
                .toggleStyle(.button)
                .help("Toggle model reasoning/thinking mode")

                Toggle(isOn: $viewModel.enableTools) {
                    Label("Tools", systemImage: "wrench.and.screwdriver")
                }
                .toggleStyle(.button)
                .help("Allow tool calls (with confirmation prompt)")

                Button {
                    viewModel.refreshMemoryFiles()
                    viewModel.showMemorySheet = true
                } label: {
                    Label("Memory", systemImage: "doc.text")
                }
                .help("View, create & edit Markdown (.md) memory files (⌘M)")

                Button {
                    viewModel.refreshModels()
                    viewModel.showSettingsSheet = true
                } label: {
                    Label("Settings", systemImage: "gearshape")
                }
                .help("Settings & Download GGUF Models (⌘,)")

                Button {
                    viewModel.clearConversation()
                } label: {
                    Label("Clear", systemImage: "trash")
                }
                .help("Clear conversation (⌘K)")
            }
        }
        .sheet(isPresented: $viewModel.showMemorySheet) {
            MemoryManagerSheet(viewModel: viewModel)
        }
        .sheet(isPresented: $viewModel.showSettingsSheet) {
            SettingsSheetView(viewModel: viewModel, downloader: viewModel.downloader)
        }
        .sheet(item: $viewModel.pendingApproval) { approval in
            ToolApprovalSheet(
                approval: approval,
                onAllow: { viewModel.resolveApproval(.allow) },
                onAlwaysAllow: { viewModel.approveAlways() },
                onDeny: { viewModel.resolveApproval(.deny) }
            )
        }
    }

    private var statusBar: some View {
        HStack(spacing: 8) {
            if viewModel.isLoadingModel {
                ProgressView()
                    .controlSize(.small)
            } else {
                Circle()
                    .fill(viewModel.isGenerating ? Color.orange : Color.green)
                    .frame(width: 8, height: 8)
            }
            Text(viewModel.modelStatus)
                .font(.caption)
                .foregroundStyle(.secondary)
                .lineLimit(1)
                .truncationMode(.middle)
            Spacer()
            Text("In-process Metal • Tools \(viewModel.enableTools ? "On" : "Off") • Memory \(viewModel.memoryFiles.count) .md")
                .font(.caption2)
                .foregroundStyle(.tertiary)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 6)
        .background(.bar)
    }

    private var messageList: some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 12) {
                    if viewModel.messages.isEmpty {
                        VStack(spacing: 8) {
                            Image(systemName: "cpu")
                                .font(.system(size: 36))
                                .foregroundStyle(.secondary)
                            Text("Local AI on Apple Silicon Metal")
                                .font(.headline)
                            Text("Ask anything, or ask it to inspect files or run scripts (with your approval).")
                                .font(.subheadline)
                                .foregroundStyle(.secondary)
                        }
                        .frame(maxWidth: .infinity)
                        .padding(.top, 80)
                    } else {
                        ForEach(viewModel.messages) { msg in
                            MessageBubble(item: msg)
                                .id(msg.id)
                        }
                    }
                }
                .padding(16)
            }
            .onChange(of: viewModel.messages.count) {
                if let last = viewModel.messages.last {
                    withAnimation(.easeOut(duration: 0.15)) {
                        proxy.scrollTo(last.id, anchor: .bottom)
                    }
                }
            }
            .onChange(of: viewModel.messages.last?.content) {
                if let last = viewModel.messages.last {
                    proxy.scrollTo(last.id, anchor: .bottom)
                }
            }
        }
    }

    private var inputBar: some View {
        HStack(alignment: .bottom, spacing: 10) {
            TextField("Message Local AI…", text: $viewModel.inputText, axis: .vertical)
                .textFieldStyle(.plain)
                .lineLimit(1...6)
                .padding(.horizontal, 12)
                .padding(.vertical, 8)
                .background(
                    RoundedRectangle(cornerRadius: 10)
                        .fill(Color(nsColor: .controlBackgroundColor))
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 10)
                        .stroke(Color.secondary.opacity(0.25), lineWidth: 1)
                )
                .onSubmit {
                    viewModel.sendMessage()
                }
                .disabled(viewModel.isLoadingModel)

            if viewModel.isGenerating {
                Button(role: .destructive) {
                    viewModel.stopGenerating()
                } label: {
                    Image(systemName: "stop.circle.fill")
                        .font(.system(size: 24))
                }
                .buttonStyle(.plain)
                .help("Stop generating (⌘.)")
            } else {
                Button {
                    viewModel.sendMessage()
                } label: {
                    Image(systemName: "arrow.up.circle.fill")
                        .font(.system(size: 24))
                }
                .buttonStyle(.plain)
                .foregroundStyle(canSend ? Color.accentColor : Color.secondary)
                .disabled(!canSend)
                .help("Send message")
            }
        }
        .padding(12)
        .background(.bar)
    }

    private var canSend: Bool {
        !viewModel.inputText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            && !viewModel.isLoadingModel
            && !viewModel.isGenerating
    }
}

private struct MessageBubble: View {
    let item: ChatMessageItem
    @State private var showThinking = false

    var body: some View {
        HStack {
            if item.role == .user { Spacer(minLength: 80) }

            VStack(alignment: .leading, spacing: 6) {
                switch item.role {
                case .user:
                    Text(item.content)
                        .textSelection(.enabled)
                        .padding(.horizontal, 12)
                        .padding(.vertical, 8)
                        .background(Color.accentColor.opacity(0.18))
                        .clipShape(RoundedRectangle(cornerRadius: 12))

                case .assistant:
                    VStack(alignment: .leading, spacing: 6) {
                        if !item.thinking.isEmpty {
                            DisclosureGroup("Thinking", isExpanded: $showThinking) {
                                Text(item.thinking)
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                                    .textSelection(.enabled)
                                    .frame(maxWidth: .infinity, alignment: .leading)
                                    .padding(.top, 4)
                            }
                            .font(.caption.weight(.medium))
                            .foregroundStyle(.secondary)
                        }

                        if item.content.isEmpty && item.thinking.isEmpty {
                            ProgressView()
                                .controlSize(.small)
                        } else if !item.content.isEmpty {
                            Text(item.content)
                                .textSelection(.enabled)
                                .frame(maxWidth: .infinity, alignment: .leading)
                        }

                        if !item.stats.isEmpty {
                            HStack {
                                Text(item.stats)
                                    .font(.caption2)
                                    .foregroundStyle(.tertiary)
                                Spacer()
                                Button {
                                    NSPasteboard.general.clearContents()
                                    NSPasteboard.general.setString(item.content, forType: .string)
                                } label: {
                                    Image(systemName: "doc.on.doc")
                                        .font(.caption2)
                                }
                                .buttonStyle(.plain)
                                .foregroundStyle(.secondary)
                                .help("Copy reply")
                            }
                        }
                    }
                    .padding(12)
                    .background(Color(nsColor: .controlBackgroundColor))
                    .clipShape(RoundedRectangle(cornerRadius: 12))
                    .overlay(
                        RoundedRectangle(cornerRadius: 12)
                            .stroke(Color.secondary.opacity(0.15), lineWidth: 1)
                    )

                case .tool:
                    HStack(spacing: 6) {
                        Image(systemName: "terminal")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                        Text("\(item.toolName ?? "tool"): \(item.content)")
                            .font(.caption.monospaced())
                            .foregroundStyle(.secondary)
                            .textSelection(.enabled)
                    }
                    .padding(.horizontal, 10)
                    .padding(.vertical, 6)
                    .background(Color.secondary.opacity(0.1))
                    .clipShape(RoundedRectangle(cornerRadius: 8))

                case .error:
                    Label(item.content, systemImage: "exclamationmark.triangle.fill")
                        .font(.callout)
                        .foregroundStyle(.red)
                        .padding(10)
                        .background(Color.red.opacity(0.1))
                        .clipShape(RoundedRectangle(cornerRadius: 10))
                }
            }

            if item.role != .user { Spacer(minLength: 40) }
        }
    }
}

private struct ToolApprovalSheet: View {
    let approval: PendingToolApproval
    let onAllow: () -> Void
    let onAlwaysAllow: () -> Void
    let onDeny: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 10) {
                Image(systemName: "shield.lefthalf.filled")
                    .font(.title2)
                    .foregroundStyle(.orange)
                VStack(alignment: .leading) {
                    Text("Approve Tool Execution")
                        .font(.headline)
                    Text("Local AI wants to run `\(approval.name)` on your Mac.")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }
            }

            ScrollView {
                Text(approval.preview)
                    .font(.system(.caption, design: .monospaced))
                    .textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(10)
            }
            .frame(minHeight: 110, maxHeight: 240)
            .background(Color(nsColor: .textBackgroundColor))
            .clipShape(RoundedRectangle(cornerRadius: 8))
            .overlay(
                RoundedRectangle(cornerRadius: 8)
                    .stroke(Color.secondary.opacity(0.25), lineWidth: 1)
            )

            HStack {
                Button("Deny", role: .cancel, action: onDeny)
                    .keyboardShortcut(.cancelAction)
                Spacer()
                Button("Always Allow \(approval.name)", action: onAlwaysAllow)
                Button("Allow Once", action: onAllow)
                    .keyboardShortcut(.defaultAction)
            }
        }
        .padding(20)
        .frame(width: 520)
    }
}

struct MemoryManagerSheet: View {
    @ObservedObject var viewModel: ChatViewModel
    @Environment(\.dismiss) private var dismiss

    @State private var selectedTopic: String = "memory"
    @State private var editorText: String = ""
    @State private var newTopicName: String = ""
    @State private var quickNoteText: String = ""
    @State private var feedbackMessage: String = ""

    var body: some View {
        VStack(spacing: 0) {
            // Header
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Markdown Memory (.md)")
                        .font(.title3.weight(.semibold))
                    Text(viewModel.memoryStore.directory.path)
                        .font(.caption.monospaced())
                        .foregroundStyle(.secondary)
                        .textSelection(.enabled)
                }
                Spacer()
                Button {
                    viewModel.openMemoryFolderInFinder()
                } label: {
                    Label("Open in Finder", systemImage: "folder")
                }
                .buttonStyle(.bordered)
                .controlSize(.small)

                Button("Done") { dismiss() }
                    .keyboardShortcut(.cancelAction)
            }
            .padding(14)

            Divider()

            HSplitView {
                // Left sidebar: .md memory files + create new topic
                VStack(spacing: 8) {
                    List(selection: $selectedTopic) {
                        if viewModel.memoryFiles.isEmpty {
                            Text("MEMORY.md (new)")
                                .foregroundStyle(.secondary)
                                .tag("memory")
                        } else {
                            ForEach(viewModel.memoryFiles) { file in
                                HStack {
                                    Image(systemName: file.name == MemoryStore.defaultMainFileName ? "star.fill" : "doc.text")
                                        .foregroundStyle(file.name == MemoryStore.defaultMainFileName ? .yellow : .secondary)
                                        .font(.caption)
                                    VStack(alignment: .leading, spacing: 1) {
                                        Text(file.name)
                                            .font(.subheadline)
                                            .lineLimit(1)
                                        Text("\(file.bytes) bytes")
                                            .font(.caption2)
                                            .foregroundStyle(.tertiary)
                                    }
                                }
                                .tag(file.topic)
                            }
                        }
                    }

                    Divider()

                    VStack(spacing: 6) {
                        TextField("New topic (e.g. projects)", text: $newTopicName)
                            .textFieldStyle(.roundedBorder)
                            .controlSize(.small)
                        Button {
                            createNewTopic()
                        } label: {
                            Label("New .md File", systemImage: "plus")
                                .frame(maxWidth: .infinity)
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                        .disabled(newTopicName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    }
                    .padding(.horizontal, 10)
                    .padding(.bottom, 10)
                }
                .frame(minWidth: 190, maxWidth: 230)

                // Right pane: quick bullet append + full Markdown editor
                VStack(alignment: .leading, spacing: 10) {
                    HStack(spacing: 8) {
                        TextField("Quick note to append to \(activeFilename)…", text: $quickNoteText)
                            .textFieldStyle(.roundedBorder)
                            .onSubmit { appendQuickNote() }
                        Button("Remember") { appendQuickNote() }
                            .buttonStyle(.borderedProminent)
                            .controlSize(.small)
                            .disabled(quickNoteText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    }

                    TextEditor(text: $editorText)
                        .font(.system(.body, design: .monospaced))
                        .padding(6)
                        .background(Color(nsColor: .textBackgroundColor))
                        .clipShape(RoundedRectangle(cornerRadius: 8))
                        .overlay(
                            RoundedRectangle(cornerRadius: 8)
                                .stroke(Color.secondary.opacity(0.2), lineWidth: 1)
                        )

                    HStack {
                        Toggle("Auto-approve AI memory saves", isOn: $viewModel.autoApproveMemory)
                            .toggleStyle(.checkbox)
                            .font(.caption)

                        Spacer()

                        if !feedbackMessage.isEmpty {
                            Text(feedbackMessage)
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }

                        if viewModel.memoryFiles.contains(where: { $0.topic == selectedTopic }) {
                            Button(role: .destructive) {
                                deleteSelectedFile()
                            } label: {
                                Image(systemName: "trash")
                            }
                            .buttonStyle(.bordered)
                            .controlSize(.small)
                            .help("Delete \(activeFilename)")
                        }

                        Button("Save .md") {
                            saveEditorText()
                        }
                        .buttonStyle(.borderedProminent)
                        .controlSize(.small)
                    }
                }
                .padding(14)
            }
        }
        .frame(width: 720, height: 480)
        .onAppear {
            viewModel.refreshMemoryFiles()
            if let first = viewModel.memoryFiles.first {
                selectedTopic = first.topic
            } else {
                selectedTopic = "memory"
            }
            loadSelectedTopic()
        }
        .onChange(of: selectedTopic) {
            loadSelectedTopic()
        }
    }

    private var activeFilename: String {
        (try? viewModel.memoryStore.resolveFileURL(topic: selectedTopic).lastPathComponent) ?? "MEMORY.md"
    }

    private func loadSelectedTopic() {
        feedbackMessage = ""
        if let text = try? viewModel.memoryStore.read(topic: selectedTopic) {
            editorText = text
        } else {
            let title = selectedTopic == "memory" ? "Local AI Memory" : selectedTopic.capitalized
            editorText = "# \(title)\n\n"
        }
    }

    private func appendQuickNote() {
        let note = quickNoteText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !note.isEmpty else { return }
        do {
            try viewModel.addMemoryNote(topic: selectedTopic, entry: note)
            quickNoteText = ""
            loadSelectedTopic()
            feedbackMessage = "Appended to \(activeFilename)"
        } catch {
            feedbackMessage = error.localizedDescription
        }
    }

    private func saveEditorText() {
        do {
            try viewModel.saveMemoryFile(topic: selectedTopic, content: editorText)
            feedbackMessage = "Saved \(activeFilename)"
        } catch {
            feedbackMessage = error.localizedDescription
        }
    }

    private func createNewTopic() {
        let raw = newTopicName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !raw.isEmpty else { return }
        do {
            let url = try viewModel.memoryStore.resolveFileURL(topic: raw)
            let topic = url.lastPathComponent == MemoryStore.defaultMainFileName
                ? "memory"
                : url.deletingPathExtension().lastPathComponent
            let title = topic == "memory" ? "Local AI Memory" : topic.replacingOccurrences(of: "-", with: " ").capitalized
            try viewModel.saveMemoryFile(topic: topic, content: "# \(title)\n\n")
            newTopicName = ""
            selectedTopic = topic
            loadSelectedTopic()
            feedbackMessage = "Created \(url.lastPathComponent)"
        } catch {
            feedbackMessage = error.localizedDescription
        }
    }

    private func deleteSelectedFile() {
        do {
            let removedName = activeFilename
            try viewModel.deleteMemoryFile(topic: selectedTopic)
            selectedTopic = viewModel.memoryFiles.first?.topic ?? "memory"
            loadSelectedTopic()
            feedbackMessage = "Deleted \(removedName)"
        } catch {
            feedbackMessage = error.localizedDescription
        }
    }
}

struct SettingsSheetView: View {
    @ObservedObject var viewModel: ChatViewModel
    @ObservedObject var downloader: ModelDownloadManager
    @Environment(\.dismiss) private var dismiss

    @State private var customURLText: String = ""
    @State private var statusMessage: String = ""

    var body: some View {
        VStack(spacing: 0) {
            // Header
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Local AI Settings & Models")
                        .font(.title3.weight(.semibold))
                    Text("Download Apple Silicon–ready .gguf models and customize chat behavior.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Spacer()
                Button {
                    viewModel.openModelsFolderInFinder()
                } label: {
                    Label("Models Folder", systemImage: "folder")
                }
                .buttonStyle(.bordered)
                .controlSize(.small)

                Button("Done") { dismiss() }
                    .keyboardShortcut(.defaultAction)
            }
            .padding(16)

            Divider()

            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    // 1. General Settings
                    GroupBox("Chat & Memory Settings") {
                        VStack(alignment: .leading, spacing: 10) {
                            HStack(spacing: 10) {
                                Text("Temperature")
                                    .font(.subheadline)
                                    .frame(width: 96, alignment: .leading)
                                Slider(value: $viewModel.temperature, in: 0.0...2.0, step: 0.05)
                                Text(String(format: "%.2f", viewModel.temperature))
                                    .font(.caption.monospacedDigit())
                                    .frame(width: 38, alignment: .trailing)
                            }

                            Toggle("Enable Thinking / Reasoning Mode (Qwen3.5)", isOn: $viewModel.enableThinking)
                            Toggle("Enable Local Tool-Calling", isOn: $viewModel.enableTools)
                            Toggle("Auto-approve AI Markdown (.md) Memory Saves", isOn: $viewModel.autoApproveMemory)
                        }
                        .padding(6)
                    }

                    // 2. Curated Model Catalog Downloader
                    GroupBox("Download GGUF Models (Saved to ~/Downloads/source/llm_modles)") {
                        VStack(alignment: .leading, spacing: 10) {
                            if let err = downloader.lastError {
                                Label(err, systemImage: "exclamationmark.triangle.fill")
                                    .font(.caption)
                                    .foregroundStyle(.red)
                            } else if !statusMessage.isEmpty {
                                Label(statusMessage, systemImage: "checkmark.circle.fill")
                                    .font(.caption)
                                    .foregroundStyle(.green)
                            }

                            ForEach(DownloadableModel.catalog) { item in
                                ModelCatalogRow(
                                    item: item,
                                    isInstalled: downloader.isInstalled(filename: item.filename),
                                    isActive: viewModel.selectedModelURL?.lastPathComponent == item.filename,
                                    activeDownload: downloader.activeDownloads[item.filename],
                                    onDownload: {
                                        statusMessage = ""
                                        downloader.startDownload(model: item)
                                    },
                                    onCancel: {
                                        downloader.cancelDownload(filename: item.filename)
                                    },
                                    onUse: {
                                        let url = viewModel.modelsDir.appendingPathComponent(item.filename)
                                        viewModel.refreshModels()
                                        viewModel.loadModel(url: url)
                                        statusMessage = "Loading \(item.name)…"
                                    },
                                    onDelete: {
                                        do {
                                            if viewModel.selectedModelURL?.lastPathComponent == item.filename {
                                                viewModel.stopGenerating()
                                            }
                                            try downloader.deleteModel(filename: item.filename)
                                            statusMessage = "Deleted \(item.filename)"
                                        } catch {
                                            downloader.lastError = error.localizedDescription
                                        }
                                    }
                                )
                            }

                            Divider().padding(.vertical, 4)

                            VStack(alignment: .leading, spacing: 6) {
                                Text("Download Custom .gguf URL (Hugging Face direct link)")
                                    .font(.caption.weight(.medium))
                                    .foregroundStyle(.secondary)
                                HStack(spacing: 8) {
                                    TextField("https://huggingface.co/.../model-Q4_K_M.gguf", text: $customURLText)
                                        .textFieldStyle(.roundedBorder)
                                    Button("Download") {
                                        statusMessage = ""
                                        downloader.startCustomDownload(urlString: customURLText)
                                        customURLText = ""
                                    }
                                    .buttonStyle(.borderedProminent)
                                    .controlSize(.small)
                                    .disabled(customURLText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                                }
                            }
                        }
                        .padding(6)
                    }
                }
                .padding(16)
            }
        }
        .frame(width: 680, height: 580)
        .onChange(of: downloader.lastCompletedFilename) {
            if let done = downloader.lastCompletedFilename {
                statusMessage = "Downloaded \(done) — ready to use!"
                viewModel.refreshModels()
            }
        }
    }
}

private struct ModelCatalogRow: View {
    let item: DownloadableModel
    let isInstalled: Bool
    let isActive: Bool
    let activeDownload: ActiveModelDownload?
    let onDownload: () -> Void
    let onCancel: () -> Void
    let onUse: () -> Void
    let onDelete: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .center, spacing: 10) {
                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 6) {
                        Text(item.name)
                            .font(.subheadline.weight(.semibold))
                        Text(item.sizeLabel)
                            .font(.caption2.monospacedDigit())
                            .padding(.horizontal, 6)
                            .padding(.vertical, 1)
                            .background(Color.secondary.opacity(0.18))
                            .clipShape(Capsule())
                        if isActive {
                            Text("Active")
                                .font(.caption2.weight(.semibold))
                                .foregroundStyle(.green)
                                .padding(.horizontal, 6)
                                .padding(.vertical, 1)
                                .background(Color.green.opacity(0.15))
                                .clipShape(Capsule())
                        }
                    }
                    Text(item.description)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }

                Spacer()

                if activeDownload != nil {
                    Button("Cancel", role: .destructive, action: onCancel)
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                } else if isInstalled {
                    HStack(spacing: 6) {
                        if !isActive {
                            Button("Use Model", action: onUse)
                                .buttonStyle(.borderedProminent)
                                .controlSize(.small)
                        }
                        Button(role: .destructive, action: onDelete) {
                            Image(systemName: "trash")
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                        .disabled(isActive)
                        .help(isActive ? "Switch to another model before deleting" : "Delete \(item.filename)")
                    }
                } else {
                    Button(action: onDownload) {
                        Label("Download", systemImage: "arrow.down.circle")
                    }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.small)
                }
            }

            if let dl = activeDownload {
                VStack(alignment: .leading, spacing: 3) {
                    ProgressView(value: dl.fraction)
                    Text(dl.progressLabel)
                        .font(.caption2.monospacedDigit())
                        .foregroundStyle(.secondary)
                }
            }
        }
        .padding(10)
        .background(Color(nsColor: .controlBackgroundColor))
        .clipShape(RoundedRectangle(cornerRadius: 8))
    }
}
