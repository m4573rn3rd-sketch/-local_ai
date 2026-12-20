import AppKit
import SwiftUI

struct ContentView: View {
    @ObservedObject var viewModel: ChatViewModel
    @ObservedObject var voice: VoiceController
    @ObservedObject var externalAPIs: ExternalAPISettingsStore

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
                Picker("Model", selection: Binding<ModelSelection?>(
                    get: { viewModel.activeSelection },
                    set: { newSel in
                        if let newSel { viewModel.selectModel(newSel) }
                    }
                )) {
                    Section("Local Models (Apple Silicon Metal)") {
                        ForEach(viewModel.availableModels, id: \.self) { url in
                            Text(url.lastPathComponent)
                                .tag(Optional(ModelSelection.local(url)))
                        }
                    }
                    Section("External APIs (Cloud)") {
                        ForEach(ExternalAPIProvider.allCases) { provider in
                            let keyNote = externalAPIs.hasKey(for: provider) ? "" : " (Add Key)"
                            Text("\(provider.displayName) — \(externalAPIs.modelName(for: provider))\(keyNote)")
                                .tag(Optional(ModelSelection.external(provider)))
                        }
                    }
                }
                .frame(maxWidth: 260)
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
            SettingsSheetView(
                viewModel: viewModel,
                downloader: viewModel.downloader,
                voice: voice,
                externalAPIs: externalAPIs
            )
        }
        .sheet(isPresented: $viewModel.showHistorySheet) {
            HistorySheetView(viewModel: viewModel)
        }
        .sheet(isPresented: $viewModel.showHelpSheet) {
            HelpSheetView(viewModel: viewModel)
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
            if voice.isSpeaking {
                Button {
                    voice.stopSpeaking()
                } label: {
                    Label("Speaking", systemImage: "speaker.wave.2.fill")
                        .font(.caption2.weight(.medium))
                }
                .buttonStyle(.bordered)
                .controlSize(.mini)
                .help("Stop spoken response")
            }
            Text("\(viewModel.isUsingExternalAPI ? "Cloud API" : "In-process Metal") • Tools \(viewModel.enableTools ? "On" : "Off") • Memory \(viewModel.memoryFiles.count) .md\(voice.spokenResponsesEnabled ? " • Speech On" : "")\(voice.microphoneEnabled ? " • Mic On" : "")")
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
                            MessageBubble(item: msg, onSpeak: { text in
                                voice.speakText(text)
                            })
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
        VStack(spacing: 6) {
            if voice.isListening || voice.voiceStatus != nil {
                HStack(spacing: 8) {
                    if voice.isListening {
                        Circle()
                            .fill(Color.red)
                            .frame(width: 8, height: 8)
                        ProgressView(value: Double(voice.audioLevel))
                            .frame(width: 72)
                            .tint(.red)
                    } else {
                        Image(systemName: "waveform")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    Text(voice.voiceStatus ?? "Listening…")
                        .font(.caption)
                        .foregroundStyle(voice.isListening ? .primary : .secondary)
                        .lineLimit(2)
                    Spacer()
                    if voice.isListening {
                        Button("Stop Mic") {
                            voice.stopListening()
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.mini)
                    } else {
                        Button {
                            voice.voiceStatus = nil
                        } label: {
                            Image(systemName: "xmark")
                                .font(.caption2)
                        }
                        .buttonStyle(.plain)
                        .foregroundStyle(.secondary)
                    }
                }
                .padding(.horizontal, 4)
            }

            HStack(alignment: .bottom, spacing: 10) {
                if voice.microphoneEnabled {
                    Button {
                        voice.toggleListening(existingDraft: viewModel.inputText)
                    } label: {
                        Image(systemName: voice.isListening ? "mic.circle.fill" : "mic.circle")
                            .font(.system(size: 24))
                            .foregroundStyle(voice.isListening ? Color.red : Color.accentColor)
                    }
                    .buttonStyle(.plain)
                    .disabled(viewModel.isLoadingModel || viewModel.isGenerating)
                    .help(voice.isListening ? "Stop listening (⌘L)" : "Talk to Local AI with your microphone (⌘L)")
                }

                TextField(voice.isListening ? "Listening… speak now" : "Message Local AI…", text: $viewModel.inputText, axis: .vertical)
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
                            .stroke(voice.isListening ? Color.red.opacity(0.6) : Color.secondary.opacity(0.25), lineWidth: 1)
                    )
                    .onSubmit {
                        viewModel.sendMessage()
                    }
                    .disabled(viewModel.isLoadingModel)

                if voice.isSpeaking {
                    Button {
                        voice.stopSpeaking()
                    } label: {
                        Image(systemName: "speaker.slash.circle.fill")
                            .font(.system(size: 22))
                            .foregroundStyle(Color.orange)
                    }
                    .buttonStyle(.plain)
                    .help("Stop spoken response")
                }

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
    var onSpeak: ((String) -> Void)? = nil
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
                                if let onSpeak, !item.content.isEmpty {
                                    Button {
                                        onSpeak(item.content)
                                    } label: {
                                        Image(systemName: "speaker.wave.2")
                                            .font(.caption2)
                                    }
                                    .buttonStyle(.plain)
                                    .foregroundStyle(.secondary)
                                    .help("Read reply aloud")
                                }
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
    @ObservedObject var voice: VoiceController
    @ObservedObject var externalAPIs: ExternalAPISettingsStore
    @Environment(\.dismiss) private var dismiss

    @State private var customURLText: String = ""
    @State private var statusMessage: String = ""
    @State private var apiStatusMessage: String = ""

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

                    // 2. Voice & Audio (Spoken Responses + Microphone)
                    GroupBox("Voice & Audio (Spoken Responses & Microphone)") {
                        VStack(alignment: .leading, spacing: 10) {
                            Toggle("Spoken Responses (Read AI replies aloud)", isOn: $voice.spokenResponsesEnabled)

                            HStack(spacing: 10) {
                                Text("Voice")
                                    .font(.subheadline)
                                    .frame(width: 96, alignment: .leading)
                                Picker("Voice", selection: $voice.selectedVoiceIdentifier) {
                                    ForEach(voice.availableVoices) { option in
                                        Text(option.displayName).tag(option.id)
                                    }
                                }
                                .labelsHidden()
                                .disabled(!voice.spokenResponsesEnabled)

                                if voice.isSpeaking {
                                    Button("Stop") {
                                        voice.stopSpeaking()
                                    }
                                    .buttonStyle(.bordered)
                                    .controlSize(.small)
                                } else {
                                    Button("Test Voice") {
                                        voice.testVoice()
                                    }
                                    .buttonStyle(.bordered)
                                    .controlSize(.small)
                                    .disabled(!voice.spokenResponsesEnabled)
                                }
                            }

                            HStack(spacing: 10) {
                                Text("Speech Speed")
                                    .font(.subheadline)
                                    .frame(width: 96, alignment: .leading)
                                Slider(
                                    value: Binding(
                                        get: { Double(voice.speechRate) },
                                        set: { voice.speechRate = Float($0) }
                                    ),
                                    in: 0.35...0.65,
                                    step: 0.02
                                )
                                .disabled(!voice.spokenResponsesEnabled)
                                Text(String(format: "%.2fx", Double(voice.speechRate) / 0.5))
                                    .font(.caption.monospacedDigit())
                                    .frame(width: 42, alignment: .trailing)
                            }

                            Divider().padding(.vertical, 2)

                            Toggle("Enable Microphone (Talk to AI with your voice)", isOn: $voice.microphoneEnabled)

                            Toggle("Prefer On-Device Speech Recognition (Private / Offline)", isOn: $voice.preferOnDeviceRecognition)
                                .disabled(!voice.microphoneEnabled)

                            Toggle("Auto-Send Message After Speaking Pause", isOn: $voice.autoSendVoice)
                                .disabled(!voice.microphoneEnabled)

                            if let status = voice.voiceStatus {
                                Label(status, systemImage: "info.circle")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            } else if voice.microphoneEnabled {
                                Text("Click the microphone icon in the chat bar (or press ⌘L) to speak. macOS will ask once for Microphone & Speech Recognition permission.")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                        }
                        .padding(6)
                    }

                    // 3. External APIs (Gemini, ChatGPT, Claude)
                    GroupBox("External APIs (Google Gemini, OpenAI ChatGPT, Anthropic Claude)") {
                        VStack(alignment: .leading, spacing: 10) {
                            Text("Keys are saved privately on your Mac (0600 in ~/Library/Application Support/LocalAI/api_keys.json) and never uploaded to Git. Select any provider from the top Model dropdown to chat using its API.")
                                .font(.caption)
                                .foregroundStyle(.secondary)

                            if !apiStatusMessage.isEmpty {
                                Label(apiStatusMessage, systemImage: "checkmark.circle.fill")
                                    .font(.caption)
                                    .foregroundStyle(.green)
                            }

                            ExternalAPIProviderRow(
                                provider: .gemini,
                                apiKey: $externalAPIs.geminiKey,
                                modelName: $externalAPIs.geminiModel,
                                isActive: viewModel.activeSelection == .external(.gemini),
                                onSave: {
                                    externalAPIs.save()
                                    viewModel.refreshExternalAPIStatus()
                                    apiStatusMessage = "Saved Google Gemini API settings."
                                },
                                onUse: {
                                    externalAPIs.save()
                                    viewModel.selectModel(.external(.gemini))
                                    apiStatusMessage = "Switched to Google Gemini (\(externalAPIs.modelName(for: .gemini)))."
                                },
                                onClear: {
                                    externalAPIs.clearKey(for: .gemini)
                                    viewModel.refreshExternalAPIStatus()
                                    apiStatusMessage = "Cleared Google Gemini API key."
                                }
                            )

                            ExternalAPIProviderRow(
                                provider: .openai,
                                apiKey: $externalAPIs.openaiKey,
                                modelName: $externalAPIs.openaiModel,
                                isActive: viewModel.activeSelection == .external(.openai),
                                onSave: {
                                    externalAPIs.save()
                                    viewModel.refreshExternalAPIStatus()
                                    apiStatusMessage = "Saved OpenAI ChatGPT API settings."
                                },
                                onUse: {
                                    externalAPIs.save()
                                    viewModel.selectModel(.external(.openai))
                                    apiStatusMessage = "Switched to OpenAI ChatGPT (\(externalAPIs.modelName(for: .openai)))."
                                },
                                onClear: {
                                    externalAPIs.clearKey(for: .openai)
                                    viewModel.refreshExternalAPIStatus()
                                    apiStatusMessage = "Cleared OpenAI ChatGPT API key."
                                }
                            )

                            ExternalAPIProviderRow(
                                provider: .claude,
                                apiKey: $externalAPIs.claudeKey,
                                modelName: $externalAPIs.claudeModel,
                                isActive: viewModel.activeSelection == .external(.claude),
                                onSave: {
                                    externalAPIs.save()
                                    viewModel.refreshExternalAPIStatus()
                                    apiStatusMessage = "Saved Anthropic Claude API settings."
                                },
                                onUse: {
                                    externalAPIs.save()
                                    viewModel.selectModel(.external(.claude))
                                    apiStatusMessage = "Switched to Anthropic Claude (\(externalAPIs.modelName(for: .claude)))."
                                },
                                onClear: {
                                    externalAPIs.clearKey(for: .claude)
                                    viewModel.refreshExternalAPIStatus()
                                    apiStatusMessage = "Cleared Anthropic Claude API key."
                                }
                            )
                        }
                        .padding(6)
                    }

                    // 4. Curated Model Catalog Downloader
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
        .frame(width: 700, height: 640)
        .onDisappear {
            externalAPIs.save()
            viewModel.refreshExternalAPIStatus()
        }
        .onChange(of: downloader.lastCompletedFilename) {
            if let done = downloader.lastCompletedFilename {
                statusMessage = "Downloaded \(done) — ready to use!"
                viewModel.refreshModels()
            }
        }
    }
}

private struct ExternalAPIProviderRow: View {
    let provider: ExternalAPIProvider
    @Binding var apiKey: String
    @Binding var modelName: String
    let isActive: Bool
    let onSave: () -> Void
    let onUse: () -> Void
    let onClear: () -> Void
    @State private var revealKey = false

    private var hasKey: Bool {
        !apiKey.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                Text(provider.displayName)
                    .font(.subheadline.weight(.semibold))
                Text(hasKey ? "Key Saved" : "No Key")
                    .font(.caption2.weight(.medium))
                    .foregroundStyle(hasKey ? .green : .secondary)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 1)
                    .background((hasKey ? Color.green : Color.secondary).opacity(0.15))
                    .clipShape(Capsule())
                if isActive {
                    Text("Active")
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(.blue)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 1)
                        .background(Color.blue.opacity(0.15))
                        .clipShape(Capsule())
                }
                Spacer()
                if hasKey && !isActive {
                    Button("Use \(provider.shortName)", action: onUse)
                        .buttonStyle(.borderedProminent)
                        .controlSize(.small)
                }
            }

            HStack(spacing: 8) {
                Text("API Key")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .frame(width: 52, alignment: .leading)

                Group {
                    if revealKey {
                        TextField(provider.keyPlaceholder, text: $apiKey)
                    } else {
                        SecureField(provider.keyPlaceholder, text: $apiKey)
                    }
                }
                .textFieldStyle(.roundedBorder)
                .font(.caption.monospaced())
                .onSubmit { onSave() }

                Button {
                    revealKey.toggle()
                } label: {
                    Image(systemName: revealKey ? "eye.slash" : "eye")
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                .help(revealKey ? "Hide API key" : "Show API key")

                Button("Save", action: onSave)
                    .buttonStyle(.bordered)
                    .controlSize(.small)

                if hasKey {
                    Button(role: .destructive, action: onClear) {
                        Image(systemName: "trash")
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                    .help("Clear \(provider.shortName) API key")
                }
            }

            HStack(spacing: 8) {
                Text("Model")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .frame(width: 52, alignment: .leading)

                TextField(provider.defaultModel, text: $modelName)
                    .textFieldStyle(.roundedBorder)
                    .font(.caption.monospaced())
                    .onSubmit { onSave() }

                Menu("Presets") {
                    ForEach(provider.suggestedModels, id: \.self) { preset in
                        Button(preset) {
                            modelName = preset
                            onSave()
                        }
                    }
                }
                .controlSize(.small)
                .frame(width: 82)
            }
        }
        .padding(10)
        .background(Color(nsColor: .controlBackgroundColor))
        .clipShape(RoundedRectangle(cornerRadius: 8))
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

// MARK: - Tools -> History Sheet (Saved Conversations & Tool Execution Log)

struct HistorySheetView: View {
    @ObservedObject var viewModel: ChatViewModel
    @Environment(\.dismiss) private var dismiss
    @State private var selectedTab: Int = 0

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text("History")
                        .font(.title3.weight(.semibold))
                    Text("Resume past conversations, export transcripts, or review tool calls.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Spacer()
                Button {
                    dismiss()
                    viewModel.importConversationPanel()
                } label: {
                    Label("Import…", systemImage: "square.and.arrow.down")
                }
                .buttonStyle(.bordered)
                .controlSize(.small)

                Button("Done") { dismiss() }
                    .keyboardShortcut(.cancelAction)
            }
            .padding(14)

            Picker("History View", selection: $selectedTab) {
                Text("Conversations (\(viewModel.savedSessions.count))").tag(0)
                Text("Tool Calls (\(viewModel.toolHistory.count))").tag(1)
            }
            .pickerStyle(.segmented)
            .padding(.horizontal, 14)
            .padding(.bottom, 10)

            Divider()

            if selectedTab == 0 {
                if viewModel.savedSessions.isEmpty {
                    VStack(spacing: 8) {
                        Image(systemName: "clock.arrow.circlepath")
                            .font(.largeTitle)
                            .foregroundStyle(.secondary)
                        Text("No saved conversations yet")
                            .font(.headline)
                        Text("Chats are saved automatically after each reply, or use File → Import to load a .md / .json transcript.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .multilineTextAlignment(.center)
                            .frame(maxWidth: 360)
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else {
                    ScrollView {
                        LazyVStack(spacing: 8) {
                            ForEach(viewModel.savedSessions) { session in
                                HStack(spacing: 12) {
                                    VStack(alignment: .leading, spacing: 3) {
                                        Text(session.title)
                                            .font(.subheadline.weight(.semibold))
                                            .lineLimit(1)
                                        Text("\(session.modelName) • \(session.messages.count) messages • \(session.updatedAt.formatted(date: .abbreviated, time: .shortened))")
                                            .font(.caption2)
                                            .foregroundStyle(.secondary)
                                    }
                                    Spacer()
                                    Button("Resume") {
                                        viewModel.restoreSession(session)
                                        dismiss()
                                    }
                                    .buttonStyle(.borderedProminent)
                                    .controlSize(.small)

                                    Button {
                                        viewModel.exportConversationPanel(
                                            messagesToExport: session.messages,
                                            defaultTitle: session.title
                                        )
                                    } label: {
                                        Image(systemName: "square.and.arrow.up")
                                    }
                                    .buttonStyle(.bordered)
                                    .controlSize(.small)
                                    .help("Export session")

                                    Button(role: .destructive) {
                                        viewModel.deleteSavedSession(id: session.id)
                                    } label: {
                                        Image(systemName: "trash")
                                    }
                                    .buttonStyle(.bordered)
                                    .controlSize(.small)
                                    .help("Delete session")
                                }
                                .padding(10)
                                .background(Color(nsColor: .controlBackgroundColor))
                                .clipShape(RoundedRectangle(cornerRadius: 8))
                            }
                        }
                        .padding(14)
                    }
                }
            } else {
                if viewModel.toolHistory.isEmpty {
                    VStack(spacing: 8) {
                        Image(systemName: "wrench.and.screwdriver")
                            .font(.largeTitle)
                            .foregroundStyle(.secondary)
                        Text("No tool calls recorded yet")
                            .font(.headline)
                        Text("Every shell command, file read/write, and Markdown memory update will be logged here.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else {
                    VStack(spacing: 0) {
                        ScrollView {
                            LazyVStack(spacing: 8) {
                                ForEach(viewModel.toolHistory) { rec in
                                    VStack(alignment: .leading, spacing: 4) {
                                        HStack {
                                            Text(rec.toolName)
                                                .font(.caption.monospaced().weight(.semibold))
                                            Text(rec.status)
                                                .font(.caption2.weight(.medium))
                                                .foregroundStyle(statusColor(rec.status))
                                                .padding(.horizontal, 6)
                                                .padding(.vertical, 1)
                                                .background(statusColor(rec.status).opacity(0.15))
                                                .clipShape(Capsule())
                                            Spacer()
                                            Text(rec.timestamp.formatted(date: .abbreviated, time: .shortened))
                                                .font(.caption2)
                                                .foregroundStyle(.tertiary)
                                        }
                                        Text(rec.summary)
                                            .font(.caption)
                                            .foregroundStyle(.primary)
                                        if !rec.preview.isEmpty && rec.preview != "{}" {
                                            Text(rec.preview)
                                                .font(.caption2.monospaced())
                                                .foregroundStyle(.secondary)
                                                .lineLimit(2)
                                                .textSelection(.enabled)
                                        }
                                    }
                                    .padding(10)
                                    .background(Color(nsColor: .controlBackgroundColor))
                                    .clipShape(RoundedRectangle(cornerRadius: 8))
                                }
                            }
                            .padding(14)
                        }
                        Divider()
                        HStack {
                            Spacer()
                            Button("Clear Tool Log", role: .destructive) {
                                viewModel.clearToolHistory()
                            }
                            .buttonStyle(.bordered)
                            .controlSize(.small)
                        }
                        .padding(10)
                    }
                }
            }
        }
        .frame(width: 660, height: 500)
        .onAppear {
            viewModel.refreshHistory()
        }
    }

    private func statusColor(_ status: String) -> Color {
        switch status {
        case "Allowed": return .green
        case "Auto-approved": return .blue
        case "Denied": return .orange
        default: return .secondary
        }
    }
}

// MARK: - Help -> Local AI Help Sheet

struct HelpSheetView: View {
    @ObservedObject var viewModel: ChatViewModel
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                HStack(spacing: 10) {
                    Image(systemName: "questionmark.circle.fill")
                        .font(.title2)
                        .foregroundStyle(Color.accentColor)
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Local AI Help & Guide")
                            .font(.title3.weight(.semibold))
                        Text("Native Apple Silicon Metal AI • v\(AppMetadata.version) by \(AppMetadata.developerName)")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
                Spacer()
                Button("Close") { dismiss() }
                    .keyboardShortcut(.cancelAction)
            }
            .padding(16)

            Divider()

            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    GroupBox("Models, External APIs & Downloads (Settings ⌘,)") {
                        VStack(alignment: .leading, spacing: 6) {
                            Text("• Switch between local Apple Silicon .gguf models and External APIs (Google Gemini, OpenAI ChatGPT, Anthropic Claude) directly from the top Model dropdown.")
                            Text("• Add your Gemini, ChatGPT, or Claude API keys in Settings (⌘,) → External APIs. Keys are stored privately on your Mac and never committed to Git.")
                            Text("• Open File → Settings & Models (⌘,) to download Qwen 3.5, Microsoft Phi-4-mini, Google Gemma 3n (E2B / E4B), Gemma 3, Llama 3.2, or any custom Hugging Face .gguf URL.")
                            Text("• Local AI automatically detects each local model's native chat template (Qwen/ChatML, Gemma, Phi-4, Llama 3) and adjusts context size safely for 8 GB unified-memory Macs.")
                        }
                        .font(.callout)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(6)
                    }

                    GroupBox("Persistent Markdown (.md) Memory (⌘M)") {
                        VStack(alignment: .leading, spacing: 6) {
                            Text("• Notes are stored as plain Markdown files inside ~/Documents/LocalAI/memory/ (default MEMORY.md plus custom topic .md files).")
                            Text("• Ask the AI \"remember that...\" or open Tools → Memory Files (⌘M) to view, create, edit, or delete .md notes manually.")
                            Text("• Both LocalAI.app and the local-ai CLI share the exact same memory folder.")
                        }
                        .font(.callout)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(6)
                    }

                    GroupBox("Tools, History, Import & Export") {
                        VStack(alignment: .leading, spacing: 6) {
                            Text("• File → Import Conversation (⌘I) loads saved .md or .json transcripts so you can continue chatting right where you left off.")
                            Text("• File → Export Conversation (⌘E) saves your chat as clean Markdown (.md) or JSON (.json).")
                            Text("• Tools → History (⌘Y) lets you resume past chat sessions and audit every local tool execution.")
                            Text("• Shell commands (run_command) and file writes (write_file) always prompt for your explicit approval before running.")
                        }
                        .font(.callout)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(6)
                    }

                    GroupBox("Voice Input & Spoken Responses (Settings ⌘,)") {
                        VStack(alignment: .leading, spacing: 6) {
                            Text("• Turn Spoken Responses on or off in Settings (⌘,) or the Tools menu to hear replies read aloud using macOS native voices.")
                            Text("• Turn Enable Microphone on in Settings (⌘,) to show the mic button in the chat bar (or press ⌘L) and talk to the AI using Apple Silicon on-device speech recognition.")
                            Text("• Enable Auto-Send After Speaking Pause for hands-free voice conversations, or leave it off to edit transcripts before sending.")
                        }
                        .font(.callout)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(6)
                    }

                    GroupBox("Keyboard Shortcuts") {
                        Grid(alignment: .leading, horizontalSpacing: 20, verticalSpacing: 6) {
                            ShortcutRow(keys: "⌘ ,", desc: "Open Settings, Voice & Model Downloads")
                            ShortcutRow(keys: "⌘ L", desc: "Start / Stop Microphone Voice Input")
                            ShortcutRow(keys: "⌘ M", desc: "Open Markdown (.md) Memory Manager")
                            ShortcutRow(keys: "⌘ Y", desc: "Open Conversation & Tool History")
                            ShortcutRow(keys: "⌘ I", desc: "Import Conversation (.md / .json)")
                            ShortcutRow(keys: "⌘ E", desc: "Export Conversation (.md / .json)")
                            ShortcutRow(keys: "⌘ O", desc: "Open Local .gguf Model File")
                            ShortcutRow(keys: "⌘ K", desc: "Start New Conversation (saves current to History)")
                            ShortcutRow(keys: "⌘ .", desc: "Stop Generating Current Reply")
                            ShortcutRow(keys: "⌘ ?", desc: "Show Local AI Help")
                        }
                        .padding(6)
                    }
                }
                .padding(16)
            }

            Divider()

            HStack {
                Button {
                    if let url = URL(string: "https://github.com/m4573rn3rd-sketch/-local_ai/wiki") {
                        NSWorkspace.shared.open(url)
                    }
                } label: {
                    Label("Open GitHub Wiki", systemImage: "safari")
                }

                Button {
                    viewModel.openMemoryFolderInFinder()
                } label: {
                    Label("Open Memory Folder", systemImage: "folder")
                }

                Spacer()

                Button("Done") { dismiss() }
                    .keyboardShortcut(.defaultAction)
            }
            .padding(14)
        }
        .frame(width: 640, height: 560)
    }
}

private struct ShortcutRow: View {
    let keys: String
    let desc: String

    var body: some View {
        GridRow {
            Text(keys)
                .font(.caption.monospaced().weight(.semibold))
                .padding(.horizontal, 8)
                .padding(.vertical, 2)
                .background(Color.secondary.opacity(0.18))
                .clipShape(RoundedRectangle(cornerRadius: 5))
            Text(desc)
                .font(.callout)
                .foregroundStyle(.secondary)
        }
    }
}
