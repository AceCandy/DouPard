#!/usr/bin/env bash
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
SRC="$ROOT/Sources"
RES="$ROOT/Resources"
DIST="$ROOT/dist"
APP="$DIST/DouPard.app"
BIN="$APP/Contents/MacOS/doupard-agent"

DO_INSTALL=false
DO_ZIP=false

for arg in "$@"; do
  case "$arg" in
    --install) DO_INSTALL=true ;;
    --zip)     DO_ZIP=true ;;
    -h|--help)
      echo "Usage: ./scripts/build.sh [--install] [--zip]"
      echo "  --install  Copy built DouPard.app to /Applications/ and relaunch"
      echo "  --zip      Package dist/DouPard.zip"
      exit 0
      ;;
  esac
done

rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp -f "$RES/Info.plist" "$APP/Contents/Info.plist"
cp -f "$RES/AppIcon.icns" "$APP/Contents/Resources/AppIcon.icns"

echo "Compiling DouPard / 斗豹划词 (arm64-apple-macos14.0)..."
swiftc \
  -O \
  -target arm64-apple-macos14.0 \
  -framework Cocoa \
  -framework SwiftUI \
  -framework WebKit \
  -framework Vision \
  -framework ScreenCaptureKit \
  -framework CoreGraphics \
  -framework ApplicationServices \
  -framework AVFoundation \
  -framework UniformTypeIdentifiers \
  "$SRC/AppModel.swift" \
  "$SRC/DoubaoAPIBridge.swift" \
  "$SRC/NativeResultPanel.swift" \
  "$SRC/FloatingToolbarPanel.swift" \
  "$SRC/SelectionMonitor.swift" \
  "$SRC/TextExtractor.swift" \
  "$SRC/ScreenCapture.swift" \
  "$SRC/OCREngine.swift" \
  "$SRC/SettingsView.swift" \
  "$SRC/MainWindowController.swift" \
  "$SRC/main.swift" \
  -o "$BIN"

chmod +x "$BIN"
touch "$APP"
codesign --force --deep --sign - "$APP"
codesign --verify --deep --strict "$APP"
echo "Built: $APP"

if $DO_ZIP; then
  rm -f "$DIST/DouPard.zip" "$DIST/DoubaoSelect.zip"
  (cd "$DIST" && ditto -c -k --sequesterRsrc --keepParent "DouPard.app" "DouPard.zip")
  echo "Packaged: $DIST/DouPard.zip"
fi

if $DO_INSTALL; then
  pkill -x doupard-agent 2>/dev/null || true
  pkill -x doubao-select-agent 2>/dev/null || true
  sleep 0.5
  rm -rf "/Applications/Doubao Select.app"
  rm -rf "/Applications/DouPard.app"
  cp -R "$APP" "/Applications/DouPard.app"
  touch "/Applications/DouPard.app"
  codesign --verify --deep --strict "/Applications/DouPard.app"
  open -a "/Applications/DouPard.app"
  echo "Installed and launched: /Applications/DouPard.app"
fi
