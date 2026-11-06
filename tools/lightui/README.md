# LightUI prototype

An isolated C++20 UI core with Skia renderers for macOS, Linux, and Android. It does not connect to Keeplune or user data. The same `sampleTree()` drives each host: text, button, native text input, toggle, slider, and a scrollable list of 1,000 rows. The core owns layout, clipping, hit testing, focus, scroll position, and control state. Platform hosts own windows, GPU surfaces, text input, and event delivery.

## Run

- macOS (Apple Silicon): `./tools/lightui/run-macos.sh`. This creates and opens `tools/lightui/build/Light UI Core.app`.
- Linux arm64: `./tools/lightui/run-linux-container.sh`. Requires Docker. The binary is `tools/lightui/build/linux/lightui_linux`; run it in a graphical Linux session. The script fetches Skia m150 source and builds it in a container.
- Android: run `./tools/lightui/fetch-skia.sh`, then `apps/desktop/android/gradlew -p tools/lightui/platform/android :app:assembleRelease -PskiaRoot="$PWD/tools/lightui/.deps/headers/package/cpp/skia" -PskiaLibDir="$PWD/tools/lightui/.deps/android/package/libs"`. The sample APK is `tools/lightui/platform/android/app/build/outputs/apk/release/app-release.apk`. It is locally signed for prototype installation.
- Core checks and layout microbenchmark: `./tools/lightui/tests/run.sh`.
- Flutter comparison: `cd tools/lightui/flutter_compare && fvm flutter build macos --release` or `fvm flutter build apk --release`. The comparison uses the same controls and 1,000 list rows.

The prebuilt macOS and Android libraries are pinned to React Native Skia m150; `fetch-skia.sh` downloads them from npm. Linux builds Skia m150 from source. Build artifacts and downloaded dependencies stay in ignored local directories.

## Performance observations (2026-11-06)

| Environment | Implementation | Sample | p95 | p99 |
| --- | --- | ---: | ---: | ---: |
| macOS Release, 120 Hz | Flutter `FrameTiming.totalSpan` | 964 frames | 2.406 ms | 3.163 ms |
| macOS Release, 120 Hz | LightUI drawable acquire through GPU commit | 961 submissions | 1.892 ms | 2.080 ms |
| Android arm64 API 37 emulator, software GPU | Flutter `FrameTiming.totalSpan` | 485 frames | 7.29 ms | 11.245 ms |
| Android arm64 API 37 emulator, software GPU | LightUI native draw call | 480 calls | 2.982 ms | 7.785 ms |

Each run automatically scrolls the list for about eight seconds. These timings measure different spans and **do not establish a speed ratio or equivalent displayed frame intervals**. The Android emulator uses software rendering. Linux was verified in Xvfb with llvmpipe, without a comparable GPU timing. The C++ layout plus scroll microbenchmark took 9.49 ms for 1,000 iterations (about 0.009 ms per iteration); it excludes rendering.

## Current scope

This is a framework prototype, not a product UI. The basic controls render and respond on all three hosts. The text input is native; other controls are Skia drawn. Layout geometry is shared, while fonts and rasterization come from each platform. Text shaping, semantic accessibility nodes for drawn controls, IME composition contracts, and real device GPU measurements remain to be implemented before product use.
