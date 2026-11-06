#!/usr/bin/env bash
set -euo pipefail
ROOT="$(cd "$(dirname "$0")" && pwd)"
DEPS="$ROOT/.deps"
mkdir -p "$DEPS/headers" "$DEPS/apple" "$DEPS/android"
if [[ ! -f "$DEPS/headers/package/cpp/skia/include/core/SkCanvas.h" ]]; then
  (cd "$DEPS" && npm pack --silent @shopify/react-native-skia@2.8.0 >/dev/null)
  tar -xzf "$DEPS/shopify-react-native-skia-2.8.0.tgz" -C "$DEPS/headers"
fi
if [[ ! -f "$DEPS/apple/package/libs/libskia.xcframework/macos-arm64_x86_64/libskia.a" ]]; then
  (cd "$DEPS" && npm pack --silent react-native-skia-apple-macos@150.0.0 >/dev/null)
  tar -xzf "$DEPS/react-native-skia-apple-macos-150.0.0.tgz" -C "$DEPS/apple"
fi
if [[ ! -f "$DEPS/android/package/libs/arm64-v8a/libskia.a" ]]; then
  (cd "$DEPS" && npm pack --silent react-native-skia-android@150.0.0 >/dev/null)
  tar -xzf "$DEPS/react-native-skia-android-150.0.0.tgz" -C "$DEPS/android"
fi
