#!/usr/bin/env bash
set -euo pipefail
ROOT="$(cd "$(dirname "$0")" && pwd)"
SKIA="$ROOT/.deps"
HEADERS="$SKIA/headers/package/cpp/skia"
LIB="$SKIA/apple/package/libs/libskia.xcframework/macos-arm64_x86_64/libskia.a"
if [[ ! -f "$LIB" || ! -f "$HEADERS/include/core/SkCanvas.h" ]]; then "$ROOT/fetch-skia.sh"; fi
APP="$ROOT/build/Light UI Core.app"
mkdir -p "$APP/Contents/MacOS"
cat > "$APP/Contents/Info.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?><plist version="1.0"><dict><key>CFBundleExecutable</key><string>Light UI Core</string><key>CFBundleIdentifier</key><string>dev.lightui.core</string><key>CFBundlePackageType</key><string>APPL</string><key>NSHighResolutionCapable</key><true/></dict></plist>
PLIST
clang++ -std=c++20 -O2 -fobjc-arc -x objective-c++ "$ROOT/platform/macos/main.mm" -x c++ "$ROOT/core/ui.cpp" "$ROOT/skia/skia_canvas.cpp" -x none -I "$HEADERS" "$LIB" -framework AppKit -framework CoreGraphics -framework CoreText -framework ImageIO -framework Metal -framework QuartzCore -licucore -lz -o "$APP/Contents/MacOS/Light UI Core"
open "$APP"
