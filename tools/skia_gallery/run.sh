#!/usr/bin/env bash
set -euo pipefail

ROOT="$(cd "$(dirname "$0")" && pwd)"
DEPS="$ROOT/.deps"
SKIA_HEADERS="$DEPS/headers/package/cpp/skia"
SKIA_LIB="$DEPS/apple/package/libs/libskia.xcframework/macos-arm64_x86_64/libskia.a"
if [[ ! -f "$SKIA_LIB" || ! -f "$SKIA_HEADERS/include/core/SkCanvas.h" ]]; then
  mkdir -p "$DEPS/apple" "$DEPS/headers"
  (cd "$DEPS" && npm pack --silent react-native-skia-apple-macos@150.0.0 >/dev/null &&
    npm pack --silent @shopify/react-native-skia@2.8.0 >/dev/null)
  tar -xzf "$DEPS/react-native-skia-apple-macos-150.0.0.tgz" -C "$DEPS/apple"
  tar -xzf "$DEPS/shopify-react-native-skia-2.8.0.tgz" -C "$DEPS/headers"
fi

APP="$ROOT/build/Keeplune Skia Gallery.app"
mkdir -p "$APP/Contents/MacOS"
cat > "$APP/Contents/Info.plist" <<'EOF'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
<key>CFBundleExecutable</key><string>Keeplune Skia Gallery</string>
<key>CFBundleIdentifier</key><string>dev.keeplune.skia-gallery</string>
<key>CFBundleName</key><string>Keeplune Skia Gallery</string>
<key>CFBundlePackageType</key><string>APPL</string>
<key>NSHighResolutionCapable</key><true/>
</dict></plist>
EOF
clang++ -std=c++20 -O2 -fobjc-arc -x objective-c++ "$ROOT/main.mm" \
  -x c++ "$ROOT/components.cpp" "$ROOT/page.cpp" -x none -I "$SKIA_HEADERS" -I "$ROOT" \
  "$SKIA_LIB" -framework AppKit -framework CoreGraphics -framework CoreText \
  -framework ImageIO -framework Metal -framework QuartzCore -licucore -lz \
  -o "$APP/Contents/MacOS/Keeplune Skia Gallery"
open "$APP"
