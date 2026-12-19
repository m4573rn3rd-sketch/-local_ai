#!/bin/zsh
set -euo pipefail

LLAMA_DIR="${1:-$HOME/Downloads/source/llama.cpp}"
DEST_DIR="$(cd "$(dirname "$0")/.." && pwd)/Frameworks"

if [[ ! -x "$LLAMA_DIR/build-xcframework.sh" ]]; then
  echo "llama.cpp not found at $LLAMA_DIR" >&2
  echo "Clone it first: git clone https://github.com/ggml-org/llama.cpp.git \"$LLAMA_DIR\"" >&2
  exit 1
fi

(cd "$LLAMA_DIR" && ./build-xcframework.sh macos)
mkdir -p "$DEST_DIR"
rm -rf "$DEST_DIR/llama.xcframework"
cp -R "$LLAMA_DIR/build-apple/llama.xcframework" "$DEST_DIR/llama.xcframework"
echo "Installed llama.xcframework to $DEST_DIR/llama.xcframework"
