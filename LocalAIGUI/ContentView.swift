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
                    viewModel.clearConversation()
                } label: {
                    Label("Clear", systemImage: "trash")
                }
                .help("Clear conversation (⌘K)")
            }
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
            Text("In-process Metal • Tools \(viewModel.enableTools ? "On" : "Off")")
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
