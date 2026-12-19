#!/bin/zsh
set -euo pipefail

VERSION="${1:-1.0.0}"
ARCH="arm64"
ROOT_DIR="$(cd "$(dirname "$0")/.." && pwd)"
BUILD_DIR="$ROOT_DIR/build"
DIST_DIR="$ROOT_DIR/dist"
STAGE_DIR="$BUILD_DIR/stage"

cd "$ROOT_DIR"

echo "=== 1. Running XCTest suite ==="
xcodebuild test \
  -project local_ai.xcodeproj \
  -scheme LocalAIGUI \
  -destination "platform=macOS,arch=$ARCH" \
  -derivedDataPath "$BUILD_DIR" \
  | grep -E "Test Suite|Executed|TEST SUCCEEDED|TEST FAILED|error:"

echo "=== 2. Building Release LocalAI.app ==="
xcodebuild \
  -project local_ai.xcodeproj \
  -scheme LocalAIGUI \
  -configuration Release \
  -destination "platform=macOS,arch=$ARCH" \
  -derivedDataPath "$BUILD_DIR" \
  build \
  | grep -E "BUILD SUCCEEDED|BUILD FAILED|error:"

echo "=== 3. Building Release local-ai CLI ==="
xcodebuild \
  -project local_ai.xcodeproj \
  -scheme local_ai \
  -configuration Release \
  -destination "platform=macOS,arch=$ARCH" \
  -derivedDataPath "$BUILD_DIR" \
  build \
  | grep -E "BUILD SUCCEEDED|BUILD FAILED|error:"

rm -rf "$DIST_DIR" "$STAGE_DIR"
mkdir -p "$DIST_DIR" "$STAGE_DIR/dmg" "$STAGE_DIR/cli/local-ai-$VERSION/bin" "$STAGE_DIR/cli/local-ai-$VERSION/lib"

echo "=== 4. Packaging LocalAI-$VERSION-macos-$ARCH.dmg ==="
cp -R "$BUILD_DIR/Build/Products/Release/LocalAI.app" "$STAGE_DIR/dmg/LocalAI.app"
ln -s /Applications "$STAGE_DIR/dmg/Applications"

DMG_PATH="$DIST_DIR/LocalAI-$VERSION-macos-$ARCH.dmg"
hdiutil create \
  -volname "Local AI $VERSION" \
  -srcfolder "$STAGE_DIR/dmg" \
  -ov \
  -format UDZO \
  "$DMG_PATH"

echo "=== 5. Packaging local-ai-$VERSION-macos-$ARCH.tar.gz ==="
CLI_PKG="$STAGE_DIR/cli/local-ai-$VERSION"
install -m 755 "$BUILD_DIR/Build/Products/Release/local-ai" "$CLI_PKG/bin/local-ai"
cp -R "$ROOT_DIR/Frameworks/llama.xcframework/macos-arm64_x86_64/llama.framework" "$CLI_PKG/lib/llama.framework"
cp "$ROOT_DIR/README.md" "$CLI_PKG/"
[ -f "$ROOT_DIR/LICENSE" ] && cp "$ROOT_DIR/LICENSE" "$CLI_PKG/"

cat > "$CLI_PKG/install.sh" <<'EOF'
#!/bin/zsh
set -euo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"
mkdir -p "$HOME/.local/bin" "$HOME/.local/lib"
install -m 755 "$HERE/bin/local-ai" "$HOME/.local/bin/local-ai"
rm -rf "$HOME/.local/lib/llama.framework"
cp -R "$HERE/lib/llama.framework" "$HOME/.local/lib/llama.framework"
echo "Installed local-ai to $HOME/.local/bin/local-ai"
EOF
chmod +x "$CLI_PKG/install.sh"

TAR_PATH="$DIST_DIR/local-ai-$VERSION-macos-$ARCH.tar.gz"
tar -C "$STAGE_DIR/cli" -czf "$TAR_PATH" "local-ai-$VERSION"

echo "=== 6. Generating SHA256SUMS.txt ==="
(cd "$DIST_DIR" && shasum -a 256 "LocalAI-$VERSION-macos-$ARCH.dmg" "local-ai-$VERSION-macos-$ARCH.tar.gz" > SHA256SUMS.txt)

echo "=== 7. Updating local installs ==="
mkdir -p "$HOME/Applications" "$HOME/.local/bin" "$HOME/.local/lib"
rm -rf "$HOME/Applications/LocalAI.app"
cp -R "$BUILD_DIR/Build/Products/Release/LocalAI.app" "$HOME/Applications/LocalAI.app"
install -m 755 "$BUILD_DIR/Build/Products/Release/local-ai" "$HOME/.local/bin/local-ai"
rm -rf "$HOME/.local/lib/llama.framework"
cp -R "$ROOT_DIR/Frameworks/llama.xcframework/macos-arm64_x86_64/llama.framework" "$HOME/.local/lib/llama.framework"

rm -rf "$BUILD_DIR"

echo "=== Release artifacts ready in $DIST_DIR ==="
ls -lh "$DIST_DIR"
cat "$DIST_DIR/SHA256SUMS.txt"
