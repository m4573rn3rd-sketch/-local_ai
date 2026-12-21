# local_ai

Native **Swift macOS GUI app (`LocalAI.app`) + cross-platform Swift CLI & MCP Server (`local-ai`)** powered directly in-process by `llama.cpp` (`Frameworks/llama.xcframework`) on Apple Silicon Metal (and Linux ARM64 via SwiftPM) — no background `llama-server` required — with Cloud APIs, Antigravity (`agy`) CLI, AI image generation, confirmation-gated local tools, and persistent **Markdown (`.md`) memory**.

> **Full Documentation:** See the [local_ai GitHub Wiki](https://github.com/m4573rn3rd-sketch/-local_ai/wiki) for detailed guides on every GUI control, Markdown Memory, Local Tools & Safety, CLI Reference, and Building from Source.

## Screenshots & Animated GIFs

### Full App Walkthrough (Animated GIF)
![LocalAI.app Animated Walkthrough — Dark & Light Modes, Media Mode, Media Manager, Settings & Memory](docs/screenshots/localai-walkthrough.gif)

### 3-Pane Workspace — Dark & Light Mode (`⇧⌘D`) (Animated GIF)
![LocalAI.app Dark and Light Mode 3-Pane Workspace](docs/screenshots/localai-themes.gif)

### Media Generation Mode & Media Manager Studio (`⇧⌘I`) (Animated GIF)
![LocalAI.app Media Generation Mode and Media Manager](docs/screenshots/localai-media-workflow.gif)

### Native macOS App (`LocalAI.app` — Dark Mode, 3-Pane Workspace)
![LocalAI.app Dark Mode 3-Pane Workspace](docs/screenshots/localai-chat.gif)

### Native macOS App (`LocalAI.app` — Light Mode)
![LocalAI.app Light Mode](docs/screenshots/localai-chat-light.gif)

### Media Generation Mode — Inline Artwork & Adaptive Media Controls
![LocalAI.app Media Generation Mode](docs/screenshots/localai-media-mode.gif)

### Media Manager Studio (`Tools → Media → Manager…` / `⇧⌘I`)
![LocalAI Media Manager Studio](docs/screenshots/localai-media-manager.gif)

### Settings — Appearance, Storage Locations, Voice, External APIs, MCP & Model Downloader (`⌘,`)
![LocalAI Settings, Storage Locations, Voice & External APIs](docs/screenshots/localai-settings.gif)

### Persistent Markdown (`.md`) Memory Manager (`⌘M`)
![LocalAI Markdown Memory Manager](docs/screenshots/localai-memory.gif)

### Command Line Interface (`local-ai`)
![local-ai CLI with Markdown Memory](docs/screenshots/localai-cli.gif)

## Features

- **In-Process Apple Silicon Metal + Cloud APIs + Antigravity (`agy` CLI) + 100% Swift MCP Server** — Runs `.gguf` models (`Qwen3.5-4B`, `Phi-4-mini`, `Gemma 3n E2B/E4B`, `Llama 3`) locally on Metal with safe single-model switching and automatic context-window trimming, switches seamlessly to **Google Gemini**, **OpenAI ChatGPT**, **Anthropic Claude**, or **Antigravity CLI (`agy`)**, or connects to / hosts a cross-platform **100% Swift MCP Server** (macOS & Linux/ARM64).
- **AI Image Generation, Toolbar Media Mode & Media Manager (`⇧⌘I`)** — Click the **Media** icon right next to the top model picker to switch the model dropdown and right-side panel into **Media Generation Mode** (generating images directly inline in chat with live progress & ETA), or open **Tools → Media → Manager… (`⇧⌘I`)** to generate, browse, copy, attach, reuse prompts, and double-click images to inspect full-screen. Supports **Google Nano Banana 3 / 2 / Pro**, **Local Metal Diffusion (`sd-cli`)**, and **Remote MCP Server Image Generation (`/v1/images/generations` & `generate_image`)**.
- **True Multi-Window (`⌘N`) & Native Sub-Conversation Windows** — Open multiple independent simultaneous Local AI windows (chat with Cloud or `agy` in one window while a Local Metal or MCP image renders in another; shared `.gguf` windows safely reuse a single Metal engine via `SharedLocalMetalPool`). Double-click any assistant response to launch a resizable, minimizable, maximizable **Sub-Conversation** window with full surrounding context — closing it returns to the main chat while letting any active sub-chat work finish in the background.
- **Nested Color-Coded Folders, `#tag` Grouping & Workspace Memory** — Organize chats under collapsible color-coded folders (rename & pick custom colors via double-click or right-click), tag threads with the **`+` Tag** button in the sidebar or status bar to group/filter by `#tag`, switch models mid-chat without losing attachments or tool outputs, and automatically restore your last chat, sub-chat, model, folder tab, panel layout, working directory, and draft across restarts.
- **Custom Storage Locations, 100% Swift `.gguf` Trainer & Voice** — Configure custom save folders in **File → Settings & Models (`⌘,`)** for LLM Models, Image Models, Generated Media, Markdown Memory, Chat History, and Working Folder; train your own `.gguf` natively in Swift + Accelerate BLAS (**Tools → LLM → Train**, `⇧⌘T`); attach files (`⌘U` + drag-and-drop); toggle **Light / Dark / System (`⇧⌘D`)**; and talk hands-free with native macOS **Voice Input (`⌘L`) & Spoken Responses**.
- **Persistent Markdown (`.md`) Memory & Confirmation-Gated Tools** — Saves human-readable dated notes in `MEMORY.md` + custom topic `.md` files (`⌘M`), and runs `run_command`, `read_file`, `write_file`, `list_dir`, `generate_image`, and sandboxed memory tools safely with previews, confirmation sheets, truncated tool-call recovery, and anti-cycling circuit breakers.
- **60 Automated Unit & Regression Tests (56 macOS XCTests + 4 Linux ARM64 SwiftPM Tests)** — Covers CLI parsing, cross-platform MCP server & image endpoints, tool execution, Markdown memory, sub-conversations, workspace persistence, cross-model handoff, Media Library & Media Mode, nested colored folders, `#tags`, `agy` CLI streaming & model discovery, custom storage locations, file attachments, token ledger, External API payloads, Swift GGUF training + Metal round-trip, voice sanitization, and SSE streaming.

## Controls Reference (Quick Guide)

Every major control is also documented inside the app via **Help → Local AI Help (`⌘?`)**:

| Area | Controls | What They Do |
| :--- | :--- | :--- |
| **Top Toolbar** | **Left / Right Panel Icons** (`⌘\` / `⌥⌘\`) | Collapse or expand the Conversations sidebar and Model/Media Controls inspector. |
| | **Model Picker** | Switch between Local Metal `.gguf`, Cloud APIs (Gemini, ChatGPT, Claude), Antigravity (`agy` CLI), and External MCP Servers — or Image Backends in Media Mode. |
| | **Media Mode Toggle** (sparkle photo icon) | Flips the Model Picker, right inspector, and composer between **Chat Mode** and **Media Generation Mode**. |
| | **Think** / **Tools** / **Mic (`⌘L`)** / **Speak** | Toggle `<think>` reasoning, local tool-calling, microphone dictation, and sentence-by-sentence TTS. |
| | **Light/Dark (`⇧⌘D`)**, **Media (`⇧⌘I`)**, **Memory (`⌘M`)**, **History (`⌘Y`)**, **Settings (`⌘,`)**, **New Chat (`⌘K`)** | Quick-access toggles and sheets/windows for appearance, studio tools, and starting a new chat. |
| **Left Sidebar (`⌘\`)** | **Folder Filter Strip & `+ Folder` (`⇧⌘N`)** | Filter by **All**, **Unfiled**, or color-coded folder tabs. Double-click or right-click a folder to rename or recolor it; drag chats onto folders to organize. |
| | **Search, Sort & `#tag` Bar (`+` Tag)** | Live full-text search, 5 sort orders, `+` button to create/assign `#tags`, and clickable `#tag` filter chips. |
| | **Nested Collapsible Folders & Rows** | Expand/collapse folders, click `+` on a folder header to start a chat inside it, or right-click any row to **Pin**, **Rename**, **Edit Tags…**, **Move to Folder**, **Export**, or **Delete**. |
| **Chat Area & Composer** | **Status Bar (`#tags` + `+` Tag)** | Displays active model status, clickable `#tag` chips + `+` Tag editor, backend, shared context turns, Local/Cloud token counts, and Memory count. |
| | **Message Bubbles** | Expand **Thinking**, **Double-click** (or click **Sub-chat**) to open a native Sub-Conversation window, replay TTS, copy text, or **double-click inline generated images** to open full-screen. |
| | **Paperclip (`⌘U`) / Mic (`⌘L`) / Send / Stop (`⌘.`)** | Attach text, code, PDFs, or vision images (or drag-and-drop), dictate by voice, send/generate, or cancel immediately. |
| **Right Inspector (`⌥⌘\`)** | **Active Model, Working Folder & Token Usage** | Reload/unload Metal model, pick Cloud/`agy`/MCP model, change tool Working Folder, inspect capabilities, and monitor All-Time vs. Session Local/Cloud token counts. |
| | **Adaptive Parameters** | **Chat:** Temperature, Top-P, Top-K, Max Tokens, Context Window, Thinking, System Prompt, `agy` Mode/Effort/Conversation ID, MCP Remote Tools. **Media:** Backend, Model, Aspect Ratio, Steps, MCP Resolution, Negative Prompt. |

## Open, Run & Test in Xcode

Open `local_ai.xcodeproj` in Xcode (`open ~/Code/local_ai/local_ai.xcodeproj`) and choose a scheme:

- **`LocalAIGUI` + `⌘R`** — launches `LocalAI.app` with 3-pane workspace, Media Mode, Sub-Conversation windows, Markdown Memory (`⌘M`), and native tool-approval sheets.
- **`local_ai` + `⌘R`** — builds the Swift CLI (`local-ai`) and launches it in a clean Terminal window.
- **`local_ai (LLDB)` + `⌘R`** — runs the CLI inside Xcode's debug console with LLDB breakpoints.
- **`⌘U` (any scheme)** — runs all **56 macOS XCTests** (~7s including full Swift GGUF training & Metal round-trip).

## Build & Install from Terminal

```sh
cd ~/Code/local_ai

# Run all 56 macOS tests
xcodebuild test -project local_ai.xcodeproj -scheme local_ai -destination 'platform=macOS,arch=arm64'

# Build & install LocalAI.app (GUI)
xcodebuild -project local_ai.xcodeproj -scheme LocalAIGUI -configuration Release -destination 'platform=macOS,arch=arm64' -derivedDataPath build build
rm -rf ~/Applications/LocalAI.app && cp -R build/Build/Products/Release/LocalAI.app ~/Applications/LocalAI.app

# Build & install local-ai (CLI + Built-in MCP Server)
xcodebuild -project local_ai.xcodeproj -scheme local_ai -configuration Release -destination 'platform=macOS,arch=arm64' -derivedDataPath build build
mkdir -p ~/.local/bin ~/.local/lib
rm -rf ~/.local/lib/llama.framework && cp -R Frameworks/llama.xcframework/macos-arm64_x86_64/llama.framework ~/.local/lib/llama.framework
install -m 755 build/Build/Products/Release/local-ai ~/.local/bin/local-ai
rm -rf build

# On Linux ARM64 (SwiftPM build + 4 Linux tests):
swift test && swift build -c release
```

## Project Structure

- `Frameworks/llama.xcframework` — macOS Universal (`arm64` + `x86_64`) `llama.cpp` framework built with Metal + Accelerate BLAS
- `LocalAIGUI/` — Native SwiftUI macOS app (`LocalAIGUIApp.swift`, `ChatViewModel.swift`, `ContentView.swift`, `MediaManager.swift`, `MediaManagerWindowView.swift`, `SubConversationWindowView.swift`, `ExternalAPIClient.swift`, `MCPClient.swift`, `GGUFTrainer.swift`, `GGUFTrainerWindowView.swift`, `ChatHistoryStore.swift`, `StorageLocations.swift`, `VoiceController.swift`, `ModelDownloader.swift`, `TokenUsageLedger.swift`)
- `local_ai/` — Cross-platform Swift engine, CLI & built-in MCP Server (`NativeLlamaEngine.swift`, `MCPServer.swift`, `QwenChatFormatter.swift`, `MemoryStore.swift`, `Tools.swift`, `CLIOptions.swift`, `ChatClient.swift`, `LocalAI.swift`)
- `local_aiTests/` & `Tests/LocalAILinuxTests/` — **60 automated tests** (`56` macOS XCTests + `4` Linux SwiftPM tests)
- `docs/screenshots/` — Retina 2× screenshots and GIMP-generated animated walkthrough GIF used in this README and the GitHub Wiki

## CLI Usage

```sh
# Interactive chat (in-process Metal, loads Qwen3.5-4B-Q4_K_M.gguf)
local-ai

# Start the built-in 100% Swift MCP Server (chat + MCP tools + remote sd-cli image generation)
local-ai --serve-mcp --port 8090 --ctx-size 4096

# Faster direct replies (thinking off) or pure text chat (tools off)
local-ai --no-think
local-ai --no-tools

# Single-shot prompt or piped input
local-ai "Explain Metal unified memory in 3 bullets"
cat README.md | local-ai "Summarize this file"

# List available .gguf models
local-ai --list-models
```

Inside interactive chat, type `/help` for commands (`/clear`, `/system`, `/tools on|off`, `/think on|off|hide`, `/temp`, `/models`, `/memory [topic|open]`, `/remember <note>`, `/forget <text>`, `/save [file.md]`, `exit`), or press `Control+C` to stop generation.

## Developer

Brandon McClain (<m4573rn3rd@gmail.com>) — [github.com/m4573rn3rd-sketch/-local_ai](https://github.com/m4573rn3rd-sketch/-local_ai)
