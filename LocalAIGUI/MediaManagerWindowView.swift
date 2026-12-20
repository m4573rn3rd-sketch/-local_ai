import AppKit
import SwiftUI

/// Dedicated **Tools → Media → Manager** window for generating AI images (Nano Banana 3 Cloud + Local Metal Diffusion)
/// and managing all media created across the app, main chats, and sub-conversations.
struct MediaManagerWindowView: View {
    @ObservedObject var media: MediaManagerViewModel
    @State private var showModelDownloader: Bool = false

    private let columns = [
        GridItem(.adaptive(minimum: 130, maximum: 170), spacing: 10)
    ]

    var body: some View {
        HSplitView {
            // Left: Image Generation Studio
            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    HStack(spacing: 8) {
                        Image(systemName: "photo.stack.fill")
                            .font(.title2)
                            .foregroundStyle(Color.accentColor)
                        VStack(alignment: .leading, spacing: 1) {
                            Text("Media Manager")
                                .font(.headline)
                            Text("Nano Banana 3 & Local Metal Diffusion")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    }

                    GroupBox("Image Backend") {
                        VStack(alignment: .leading, spacing: 8) {
                            Picker("Backend", selection: $media.selectedBackend) {
                                ForEach(ImageGenerationBackend.allCases) { b in
                                    Text(b.displayName).tag(b)
                                }
                            }
                            .labelsHidden()

                            if media.selectedBackend == .localMetal {
                                if media.availableLocalModels.isEmpty {
                                    Text("No local image models found yet. Download one below to generate offline on Metal.")
                                        .font(.caption2)
                                        .foregroundStyle(.orange)
                                } else {
                                    Picker("Local Model", selection: $media.selectedLocalModelURL) {
                                        ForEach(media.availableLocalModels, id: \.self) { url in
                                            Text(url.lastPathComponent).tag(Optional(url))
                                        }
                                    }
                                    .font(.caption)
                                }

                                HStack {
                                    Text("Steps: \(Int(media.localSteps))")
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                    Slider(value: $media.localSteps, in: 4...30, step: 1)
                                }

                                HStack(spacing: 6) {
                                    Circle()
                                        .fill(media.sdCLIAvailable ? Color.green : Color.orange)
                                        .frame(width: 7, height: 7)
                                    Text(media.sdCLIAvailable ? "Metal sd-cli ready" : "sd-cli not found in ~/.local/bin")
                                        .font(.caption2)
                                        .foregroundStyle(.secondary)
                                }
                            } else {
                                Text("Uses your Google Gemini API key (Settings ⌘,) with `\(media.selectedBackend.rawValue)`.")
                                    .font(.caption2)
                                    .foregroundStyle(.secondary)
                            }
                        }
                        .padding(4)
                    }

                    GroupBox("Prompt") {
                        VStack(alignment: .leading, spacing: 8) {
                            TextEditor(text: $media.promptText)
                                .font(.body)
                                .frame(minHeight: 74, maxHeight: 120)
                                .padding(4)
                                .background(Color(nsColor: .textBackgroundColor))
                                .clipShape(RoundedRectangle(cornerRadius: 6))

                            if media.selectedBackend == .localMetal {
                                TextField("Negative prompt (optional, e.g. blurry, watermark)", text: $media.negativePromptText)
                                    .textFieldStyle(.roundedBorder)
                                    .font(.caption)
                            }

                            Picker("Aspect Ratio", selection: $media.selectedAspectRatio) {
                                ForEach(ImageAspectRatio.allCases) { r in
                                    Text(r.label).tag(r)
                                }
                            }
                            .font(.caption)

                            Button {
                                media.generateFromUI()
                            } label: {
                                HStack {
                                    if media.isGenerating {
                                        ProgressView().controlSize(.small)
                                        Text("Generating…")
                                    } else {
                                        Image(systemName: "wand.and.stars")
                                        Text("Generate Image")
                                    }
                                }
                                .frame(maxWidth: .infinity)
                            }
                            .buttonStyle(.borderedProminent)
                            .disabled(media.isGenerating || media.promptText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)

                            if !media.statusMessage.isEmpty {
                                Text(media.statusMessage)
                                    .font(.caption2)
                                    .foregroundStyle(.secondary)
                            }
                            if let err = media.errorMessage {
                                Text(err)
                                    .font(.caption2)
                                    .foregroundStyle(.red)
                                    .textSelection(.enabled)
                            }
                        }
                        .padding(4)
                    }

                    DisclosureGroup("Local Image Models (\(media.availableLocalModels.count) installed)", isExpanded: $showModelDownloader) {
                        VStack(alignment: .leading, spacing: 8) {
                            ForEach(DownloadableImageModel.catalog) { m in
                                let installed = media.isLocalModelInstalled(m)
                                HStack(alignment: .top, spacing: 8) {
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text(m.name)
                                            .font(.caption.weight(.semibold))
                                        Text("\(m.sizeLabel) • \(m.summary)")
                                            .font(.caption2)
                                            .foregroundStyle(.secondary)
                                    }
                                    Spacer()
                                    if installed {
                                        Label("Installed", systemImage: "checkmark.circle.fill")
                                            .font(.caption2)
                                            .foregroundStyle(.green)
                                    } else if media.activeDownloadID == m.id {
                                        Button("Cancel") {
                                            media.cancelDownload()
                                        }
                                        .buttonStyle(.bordered)
                                        .controlSize(.mini)
                                    } else {
                                        Button("Download") {
                                            media.startDownload(m)
                                        }
                                        .buttonStyle(.bordered)
                                        .controlSize(.mini)
                                        .disabled(media.activeDownloadID != nil)
                                    }
                                }
                                .padding(6)
                                .background(Color(nsColor: .controlBackgroundColor))
                                .clipShape(RoundedRectangle(cornerRadius: 6))
                            }

                            if media.activeDownloadID != nil {
                                ProgressView(value: media.downloadProgress)
                                Text(media.downloadStatusText)
                                    .font(.caption2.monospacedDigit())
                                    .foregroundStyle(.secondary)
                            }
                        }
                        .padding(.top, 6)
                    }
                    .font(.caption.weight(.semibold))
                }
                .padding(14)
            }
            .frame(minWidth: 300, idealWidth: 330, maxWidth: 390)

            // Right: Media Library Gallery + Selected Image Preview
            VStack(spacing: 0) {
                HStack(spacing: 8) {
                    Image(systemName: "magnifyingglass")
                        .foregroundStyle(.secondary)
                    TextField("Search generated images by prompt or model…", text: $media.searchQuery)
                        .textFieldStyle(.plain)
                    Spacer()
                    Text("\(media.filteredItems.count) item\(media.filteredItems.count == 1 ? "" : "s")")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Button {
                        media.refreshLibrary()
                        media.refreshLocalModels()
                    } label: {
                        Image(systemName: "arrow.clockwise")
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                    .help("Refresh Media Library")

                    Button {
                        media.openMediaFolderInFinder()
                    } label: {
                        Label("Folder", systemImage: "folder")
                            .font(.caption)
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 10)
                .background(.bar)

                Divider()

                if media.filteredItems.isEmpty {
                    VStack(spacing: 10) {
                        Image(systemName: "photo.on.rectangle.angled")
                            .font(.system(size: 40))
                            .foregroundStyle(.secondary)
                        Text("No generated images yet")
                            .font(.headline)
                        Text("Generate an image on the left with Nano Banana 3 or Local Metal Diffusion, or ask the AI inside any chat or sub-conversation to generate one.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .multilineTextAlignment(.center)
                            .frame(maxWidth: 360)
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else {
                    VSplitView {
                        // Selected full preview
                        if let current = media.selectedItem {
                            HStack(spacing: 16) {
                                if let nsImg = NSImage(contentsOf: media.fileURL(for: current)) {
                                    Image(nsImage: nsImg)
                                        .resizable()
                                        .aspectRatio(contentMode: .fit)
                                        .frame(maxWidth: 360, maxHeight: 280)
                                        .clipShape(RoundedRectangle(cornerRadius: 10))
                                        .overlay(
                                            RoundedRectangle(cornerRadius: 10)
                                                .stroke(Color.secondary.opacity(0.2), lineWidth: 1)
                                        )
                                }

                                VStack(alignment: .leading, spacing: 8) {
                                    HStack(spacing: 6) {
                                        Text(current.backend)
                                            .font(.caption.weight(.semibold))
                                            .padding(.horizontal, 7)
                                            .padding(.vertical, 2)
                                            .background(Color.accentColor.opacity(0.16))
                                            .foregroundStyle(Color.accentColor)
                                            .clipShape(Capsule())
                                        Text("\(current.width)×\(current.height) • \(current.aspectRatio)")
                                            .font(.caption2.monospacedDigit())
                                            .foregroundStyle(.secondary)
                                    }

                                    Text(current.modelName)
                                        .font(.caption2.monospaced())
                                        .foregroundStyle(.secondary)

                                    ScrollView {
                                        Text(current.prompt)
                                            .font(.caption)
                                            .textSelection(.enabled)
                                            .frame(maxWidth: .infinity, alignment: .leading)
                                    }
                                    .frame(maxHeight: 110)

                                    Spacer()

                                    HStack(spacing: 8) {
                                        Button {
                                            media.attachToChat(current)
                                        } label: {
                                            Label("Attach to Chat", systemImage: "paperclip")
                                                .font(.caption)
                                        }
                                        .buttonStyle(.borderedProminent)
                                        .controlSize(.small)

                                        Button("Copy") {
                                            media.copyImageToClipboard(current)
                                        }
                                        .buttonStyle(.bordered)
                                        .controlSize(.small)

                                        Button("Reuse") {
                                            media.reusePrompt(current)
                                        }
                                        .buttonStyle(.bordered)
                                        .controlSize(.small)

                                        Button("Finder") {
                                            media.openInFinder(current)
                                        }
                                        .buttonStyle(.bordered)
                                        .controlSize(.small)

                                        Button(role: .destructive) {
                                            media.deleteItem(current)
                                        } label: {
                                            Image(systemName: "trash")
                                        }
                                        .buttonStyle(.bordered)
                                        .controlSize(.small)
                                    }
                                }
                                .frame(maxWidth: .infinity, alignment: .leading)
                            }
                            .padding(14)
                            .frame(minHeight: 220)
                        }

                        // Thumbnail grid
                        ScrollView {
                            LazyVGrid(columns: columns, spacing: 10) {
                                ForEach(media.filteredItems) { item in
                                    let isSelected = media.selectedItem?.id == item.id
                                    VStack(alignment: .leading, spacing: 4) {
                                        if let nsImg = NSImage(contentsOf: media.fileURL(for: item)) {
                                            Image(nsImage: nsImg)
                                                .resizable()
                                                .aspectRatio(contentMode: .fill)
                                                .frame(height: 110)
                                                .clipped()
                                                .clipShape(RoundedRectangle(cornerRadius: 8))
                                        } else {
                                            RoundedRectangle(cornerRadius: 8)
                                                .fill(Color.secondary.opacity(0.15))
                                                .frame(height: 110)
                                        }
                                        Text(item.prompt)
                                            .font(.caption2)
                                            .lineLimit(2)
                                            .foregroundStyle(.primary)
                                        Text(item.backend)
                                            .font(.caption2)
                                            .foregroundStyle(.secondary)
                                    }
                                    .padding(6)
                                    .background(isSelected ? Color.accentColor.opacity(0.14) : Color(nsColor: .controlBackgroundColor))
                                    .clipShape(RoundedRectangle(cornerRadius: 10))
                                    .overlay(
                                        RoundedRectangle(cornerRadius: 10)
                                            .stroke(isSelected ? Color.accentColor : Color.secondary.opacity(0.15), lineWidth: isSelected ? 1.5 : 1)
                                    )
                                    .onTapGesture {
                                        media.selectedItemID = item.id
                                    }
                                }
                            }
                            .padding(14)
                        }
                    }
                }
            }
            .frame(minWidth: 500)
        }
        .frame(minWidth: 880, minHeight: 580)
        .onAppear {
            media.refreshLibrary()
            media.refreshLocalModels()
        }
    }
}
