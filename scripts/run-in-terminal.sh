#!/bin/zsh
set -euo pipefail

BIN="${1:-}"
if [[ -z "$BIN" || ! -x "$BIN" ]]; then
  BIN=$(ls -t "$HOME"/Library/Developer/Xcode/DerivedData/local_ai-*/Build/Products/Debug/local-ai 2>/dev/null | head -n 1 || true)
fi
if [[ -z "$BIN" || ! -x "$BIN" ]]; then
  BIN="$HOME/.local/bin/local-ai"
fi

if [[ ! -x "$BIN" ]]; then
  echo "Could not find built local-ai binary." >&2
  exit 1
fi

# Escape single quotes for shell safety
ESCAPED_BIN="${BIN//\'/\'\\\'\'}"

osascript <<EOF
tell application "Terminal"
  activate
  do script "clear && '${ESCAPED_BIN}'"
end tell
EOF
