# Keelune UI prototype

An isolated C++20 UI core with Skia renderers for macOS, Linux, and Android. It does not connect to Keeplune or user data. The same `sampleTree()` drives each host: text, button, native text input, toggle, slider, and a scrollable list of 1,000 rows. The core owns layout, clipping, hit testing, focus, scroll position, and control state. Platform hosts own windows, GPU surfaces, text input, and event delivery.

## Run

- macOS (Apple Silicon): `./tools/lightui/run-macos.sh`. This creates and opens `tools/lightui/build/Keelune.app`.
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

This is a framework prototype with a Keeplune welcome screen. The basic controls render and respond on all three hosts. The text input is native; other controls are Skia drawn. Layout geometry is shared, while fonts and rasterization come from each platform. Text shaping, semantic accessibility nodes for drawn controls, IME composition contracts, and real device GPU measurements remain to be implemented before product use.

## Welcome screen slice

The shared C++ tree renders the Keeplune title, short description, and the two entry actions at a centered desktop width and a fluid narrow width. macOS, Linux, and Android hosts render the same tree. Action IDs 20 and 21 identify **Open vault** and **Create vault**; they currently stop at the UI event boundary. The production file picker, Rust session flow, recent locations, errors, and retry are not yet connected. The earlier 1,000 row workload remains available for benchmarks.

## Design baseline from the welcome screen

Shared roles now cover brand title, supporting text, primary action, and secondary action. `Theme` holds neutral surface, ink, muted text, and paired primary/secondary action colors; the renderer applies one 12 dp button radius and a darker pressed color. The welcome content is capped at 400 dp on wide windows and uses available width on narrow windows. This is the first visual baseline, not complete design acceptance: font metrics, large text wrapping, keyboard focus outline, safe area handling, and actual platform text shaping need further work.

Reusable UI pieces to extract next: an action button with semantic role, busy/disabled/focus states; a centered task panel with responsive width and safe area; brand heading and supporting text; inline feedback with retry; a recent vault row/list with independent open and forget actions. The page controller should request the Rust authoritative recent-vault state and route Open/Create into platform file capabilities and typed Rust flows. It must preserve the current page and input after cancellation or failure.
