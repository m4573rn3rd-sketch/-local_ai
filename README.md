# local_ai

Native **Swift macOS GUI app (`LocalAI.app`) + Command Line Tool (`local-ai`)** powered directly in-process by `llama.cpp` (`Frameworks/llama.xcframework`) on Apple Silicon Metal — no background `llama-server` required.

## Open, Run & Test in Xcode

Open `local_ai.xcodeproj` in Xcode (`open ~/Code/local_ai/local_ai.xcodeproj`) and choose a scheme:

- **`LocalAIGUI` + `⌘R`** — launches the native SwiftUI macOS chat app (`LocalAI.app`) with model picker, thinking toggle, tools toggle, streaming output, and native tool-approval sheets.
- **`local_ai` + `⌘R`** — builds the Swift CLI (`local-ai`) and launches it in a clean Terminal window.
- **`local_ai (LLDB)` + `⌘R`** — runs the CLI inside Xcode's debug console with LLDB breakpoints.
- **`⌘U` (any scheme)** — runs all 34 XCTest unit & regression tests (~0.2s, no GPU model needed).

## Build & Install from Terminal

```sh
cd ~/Code/local_ai

# Run all tests
xcodebuild test -project local_ai.xcodeproj -scheme LocalAIGUI -destination 'platform=macOS,arch=arm64'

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
  - `Tools.swift` — Local tools (`run_command`, `read_file`, `write_file`, `list_dir`) with previews and confirmation prompts
  - `CLIOptions.swift` — CLI argument parser, `ModelStore`, `ConversationStore`, and `TurnRunner`
  - `ChatClient.swift` — Optional HTTP SSE backend (`--url`)
  - `LocalAI.swift` — `@main` CLI entry point, REPL, and signal handling
- `local_aiTests/` — 34 XCTests (`CLIOptionsTests`, `ToolsTests`, `ChatClientTests`, `QwenChatFormatterTests`, `AgentAndServerTests`)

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

Inside interactive chat, type `/help` for commands (`/clear`, `/system`, `/tools on|off`, `/think on|off|hide`, `/temp`, `/models`, `/save`, `exit`), or press `Control+C` to stop generation.
