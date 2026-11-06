#!/usr/bin/env bash
set -euo pipefail
ROOT="$(cd "$(dirname "$0")" && pwd)"
if [[ ! -f "$ROOT/.deps/skia-linux-src/include/core/SkCanvas.h" ]]; then
  mkdir -p "$ROOT/.deps"
  git clone --depth 1 --branch chrome/m150 https://github.com/google/skia.git "$ROOT/.deps/skia-linux-src"
fi
docker build -t lightui-linux-builder:24.04 -f "$ROOT/Dockerfile.linux" "$ROOT" >/dev/null
docker run --rm -v "$ROOT:/work" -w /work lightui-linux-builder:24.04 bash -lc '
  set -euo pipefail
  cd .deps/skia-linux-src
  python3 bin/fetch-gn
  mkdir -p out/lightui
  cat > out/lightui/args.gn <<GN
is_official_build = true
is_debug = false
target_cpu = "arm64"
cc = "clang"
cxx = "clang++"
skia_enable_ganesh = true
skia_enable_graphite = false
skia_use_gl = true
skia_use_egl = true
skia_use_vulkan = false
skia_use_dawn = false
skia_use_fontconfig = true
skia_use_freetype = true
skia_use_system_freetype2 = true
skia_use_harfbuzz = true
skia_use_icu = true
skia_use_system_icu = true
skia_use_system_libpng = true
skia_use_system_zlib = true
skia_use_system_libjpeg_turbo = true
skia_use_system_libwebp = true
skia_use_libavif = false
skia_use_libjxl_decode = false
skia_use_dng_sdk = false
skia_use_piex = false
skia_use_wuffs = false
skia_use_libgrapheme = false
skia_enable_pdf = false
skia_enable_svg = false
skia_enable_skparagraph = false
skia_enable_skshaper = false
skia_enable_skunicode = false
skia_enable_tools = false
GN
  bin/gn gen out/lightui
  ninja -C out/lightui skia
  cd /work
  cmake -S platform/linux -B build/linux -DSKIA_ROOT=/work/.deps/skia-linux-src -DSKIA_LIBRARY=/work/.deps/skia-linux-src/out/lightui/libskia.a
  cmake --build build/linux -j 4
'
