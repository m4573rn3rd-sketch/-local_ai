# local_ai

Native **Swift macOS GUI app (`LocalAI.app`) + Command Line Tool (`local-ai`)** powered directly in-process by `llama.cpp` (`Frameworks/llama.xcframework`) on Apple Silicon Metal — no background `llama-server` required — with confirmation-gated local tools and persistent **Markdown (`.md`) memory**.

> **Full Documentation:** See the [local_ai GitHub Wiki](https://github.com/m4573rn3rd-sketch/-local_ai/wiki) for detailed guides on the Markdown Memory System, Local Tools & Safety, CLI Reference, and Building from Source.

## Screenshots

### Native macOS App (`LocalAI.app` — Dark Mode, 3-Pane Workspace)
![LocalAI.app Dark Mode 3-Pane Workspace](docs/screenshots/localai-chat.png)

### Native macOS App (`LocalAI.app` — Light Mode)
![LocalAI.app Light Mode](docs/screenshots/localai-chat-light.png)

### Settings — Appearance, Voice & Audio, External APIs & Model Downloader (`⌘,`)
![LocalAI Settings, Voice & External APIs](docs/screenshots/localai-settings.png)

### Persistent Markdown (`.md`) Memory Manager (`⌘M`)
![LocalAI Markdown Memory Manager](docs/screenshots/localai-memory.png)

### Command Line Interface (`local-ai`)
![local-ai CLI with Markdown Memory](docs/screenshots/localai-cli.png)

## Features

- **In-Process Apple Silicon Metal + Optional Cloud APIs** — Runs `.gguf` models (`Qwen3.5-4B`, `Phi-4-mini`, `Gemma 3n E2B/E4B`, `Llama 3`) locally on Metal with safe single-model switching, OR switch to **Google Gemini**, **OpenAI ChatGPT**, or **Anthropic Claude** directly from the top Model dropdown.
- **Native 3-Pane macOS SwiftUI App (`LocalAI.app`)** — Collapsible left **Conversations & Folders Sidebar (`⌘\`)**, collapsible right **Model Controls & Token Usage Inspector (`⌥⌘\`)**, **File Attachments (`⌘U` + drag-and-drop for Text, Code, PDF, and Images)**, **Light / Dark / System mode (`⇧⌘D`)**, **Voice Input (`⌘L`) & Spoken Responses**, built-in **GGUF Model Downloader (`⌘,`)**, **History (`⌘Y`)**, **Import/Export (`⌘I`/`⌘E`)**, and **Help (`⌘?`)**.
- **Persistent Markdown (`.md`) Memory** — Saves human-readable dated notes in `~/Documents/LocalAI/memory/` (`MEMORY.md` + custom topic `.md` files). Auto-injected into every new conversation, editable live via **`⌘M`** in `LocalAI.app` or `/memory`, `/remember`, and `/forget` in `local-ai`.
- **Confirmation-Gated Local Tools** — `run_command`, `read_file`, `write_file`, `list_dir`, plus sandboxed memory tools (`save_memory`, `read_memory`, `list_memories`, `forget_memory`).
- **48 XCTest Unit & Regression Tests** — Fast (~0.2s) test suite covering CLI parsing, tool execution, Markdown memory, folders & sorting, file attachments, Local vs. Cloud token usage, External API payloads, voice sanitization, and SSE streaming.

## Open, Run & Test in Xcode

Open `local_ai.xcodeproj` in Xcode (`open ~/Code/local_ai/local_ai.xcodeproj`) and choose a scheme:

- **`LocalAIGUI` + `⌘R`** — launches `LocalAI.app` with model picker, thinking toggle, tools toggle, Markdown Memory manager (`⌘M`), and native tool-approval sheets.
- **`local_ai` + `⌘R`** — builds the Swift CLI (`local-ai`) and launches it in a clean Terminal window.
- **`local_ai (LLDB)` + `⌘R`** — runs the CLI inside Xcode's debug console with LLDB breakpoints.
- **`⌘U` (any scheme)** — runs all **48 XCTest** unit & regression tests (~0.2s, no GPU model needed).

## Build & Install from Terminal

```sh
cd ~/Code/local_ai

# Run all 48 tests
xcodebuild test -project local_ai.xcodeproj -scheme local_ai -destination 'platform=macOS,arch=arm64'

# Build & install LocalAI.app (GUI)
xcodebuild -project local_ai.xcodeproj -scheme LocalAIGUI -configuration Release -destination 'platform=macOS,arch=arm64' -derivedDataPath build build
rm -rf ~/Applications/LocalAI.app && cp -R build/Build/Products/Release/LocalAI.app ~/Applications/LocalAI.app

# Build & install local-ai (CLI)
xcodebuild -project local_ai.xcodeproj -scheme local_ai -configuration Release -destination 'platform=macOS,arch=arm64' -derivedDataPath build build
mkdir -p ~/.local/bin ~/.local/lib
rm -rf ~/.local/lib/llama.framework && cp -R Frameworks/llama.xcframework/macos-arm64_x86_64/llama.framework ~/.local/lib/llama.framework
install -m 755 build/Build/Products/Release/local-ai ~/.local/bin/local-ai
rm -rf build
```

## Project Structure

- `Frameworks/llama.xcframework` — macOS Universal (`arm64` + `x86_64`) `llama.cpp` framework built with Metal + Accelerate BLAS from `~/Downloads/source/llama.cpp`
- `LocalAIGUI/` — Native SwiftUI macOS app (`LocalAIGUIApp.swift`, `ChatViewModel.swift`, `ContentView.swift`, `LocalAIGUI.entitlements`)
- `local_ai/` — Shared Swift engine & CLI:
  - `NativeLlamaEngine.swift` — In-process Swift `actor` over `import llama` with Metal, Flash Attention, `q8_0` KV cache, and prefix-cache reuse
  - `QwenChatFormatter.swift` — Qwen3.5 / ChatML prompt builder, streaming `<think>` splitter, and `<tool_call>` XML/JSON parser
  - `MemoryStore.swift` — Persistent Markdown (`.md`) memory store (`~/Documents/LocalAI/memory/`) with path-traversal protection and context-window truncation guard
  - `Tools.swift` — Local tools (`run_command`, `read_file`, `write_file`, `list_dir`, `save_memory`, `read_memory`, `list_memories`, `forget_memory`) with previews and confirmation prompts
  - `CLIOptions.swift` — CLI argument parser, `ModelStore`, `ConversationStore`, and `TurnRunner`
  - `ChatClient.swift` — Optional HTTP SSE backend (`--url`)
  - `LocalAI.swift` — `@main` CLI entry point, REPL, slash commands, and signal handling
- `local_aiTests/` — **40 XCTests** (`CLIOptionsTests`, `ToolsTests`, `MemoryStoreTests`, `ChatClientTests`, `QwenChatFormatterTests`, `AgentAndServerTests`)
- `docs/screenshots/` — Retina screenshots used in this README and the GitHub Wiki

## CLI Usage

```sh
# Interactive chat (in-process Metal, loads Qwen3.5-4B-Q4_K_M.gguf)
local-ai

# Faster direct replies (thinking off)
local-ai --no-think

# Pure text chat (tools off)
local-ai --no-tools

# Single-shot prompt
local-ai "Explain Metal unified memory in 3 bullets"

# Pipe input
cat README.md | local-ai "Summarize this file"

# List available .gguf models in ~/Downloads/source/llm_modles
local-ai --list-models
```

Inside interactive chat, type `/help` for commands (`/clear`, `/system`, `/tools on|off`, `/think on|off|hide`, `/temp`, `/models`, `/memory [topic|open]`, `/remember <note>`, `/forget <text>`, `/save [file.md]`, `exit`), or press `Control+C` to stop generation.

## Developer

Brandon McClain (<m4573rn3rd@gmail.com>) — [github.com/m4573rn3rd-sketch/-local_ai](https://github.com/m4573rn3rd-sketch/-local_ai)
