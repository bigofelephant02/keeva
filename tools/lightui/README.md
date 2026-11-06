# Keelune UI prototype

An isolated C++20 UI core with Skia renderers for macOS, Linux, and Android. It does not connect to Keeplune or user data. The same `welcomeTree()` drives each host by default. `sampleTree()` retains text, button, native text input, toggle, slider, and a scrollable list of 1,000 rows as a benchmark workload. The core owns layout, clipping, hit testing, focus, scroll position, and control state. Platform hosts own windows, GPU surfaces, text input, and event delivery.

## Run

- macOS (Apple Silicon): `./tools/lightui/run-macos.sh`. This creates and opens `tools/lightui/build/Keelune.app`.
- Linux arm64: `./tools/lightui/run-linux-container.sh`. Requires Docker. The binary is `tools/lightui/build/linux/lightui-linux`; run it in a graphical Linux session. The script fetches Skia m150 source and builds it in a container.
- Android: run `./tools/lightui/fetch-skia.sh`, then `apps/desktop/android/gradlew -p tools/lightui/platform/android :app:assembleRelease -PskiaRoot="$PWD/tools/lightui/.deps/headers/package/cpp/skia" -PskiaLibDir="$PWD/tools/lightui/.deps/android/package/libs"`. The sample APK is `tools/lightui/platform/android/app/build/outputs/apk/release/app-release.apk`. It is locally signed for prototype installation.
- Core checks and layout microbenchmark: `./tools/lightui/tests/run.sh`.
- Flutter comparison: `cd tools/lightui/flutter_compare && fvm flutter build macos --release` or `fvm flutter build apk --release`. The comparison uses the same controls and 1,000 list rows.

The prebuilt macOS and Android libraries are pinned to React Native Skia m150; `fetch-skia.sh` downloads them from npm. Linux builds Skia m150 from source. Build artifacts and downloaded dependencies stay in ignored local directories.

## Historical performance observations (2026-11-06)

| Environment | Implementation | Sample | p95 | p99 |
| --- | --- | ---: | ---: | ---: |
| macOS Release, 120 Hz | Flutter `FrameTiming.totalSpan` | 964 frames | 2.406 ms | 3.163 ms |
| macOS Release, 120 Hz | LightUI drawable acquire through GPU commit | 961 submissions | 1.892 ms | 2.080 ms |
| Android arm64 API 37 emulator, software GPU | Flutter `FrameTiming.totalSpan` | 485 frames | 7.29 ms | 11.245 ms |
| Android arm64 API 37 emulator, software GPU | LightUI native draw call | 480 calls | 2.982 ms | 7.785 ms |

Each run automatically scrolls the list for about eight seconds. These timings measure different spans and **do not establish a speed ratio or equivalent displayed frame intervals**. The Android emulator uses software rendering. Linux was verified in Xvfb with llvmpipe, without a comparable GPU timing. The C++ layout plus scroll microbenchmark took 9.49 ms for 1,000 iterations (about 0.009 ms per iteration); it excludes rendering.

## Current scope

This is a framework prototype with a Keeplune welcome screen. The welcome controls render on all three hosts; Android touch scrolling and macOS keyboard focus are wired. The comparison workload uses a native text input; welcome content is Skia drawn. Layout geometry is shared, while fonts and rasterization come from each platform. Text shaping, platform accessibility adapters beyond the macOS bridge, IME composition contracts, and real device GPU measurements remain to be implemented before product use.

## Welcome screen slice

The shared C++ tree renders the Keeplune mark, title, short description, and the two entry actions at a centered desktop width and a fluid narrow width. macOS, Linux, and Android hosts render the same tree. Action IDs 20 and 21 identify **Open vault** and **Create vault**; they currently stop at the UI event boundary. The production file picker, Rust session flow, recent locations, errors, and retry are not yet connected. The earlier 1,000 row workload remains available for benchmarks.

## Design baseline from the welcome screen

Shared roles now cover brand title, supporting text, primary action, and secondary action. `Theme` holds neutral surface, ink, muted text, and paired primary/secondary action colors; the renderer applies one 12 dp button radius and a darker pressed color. The welcome content is capped at 400 dp on wide windows, uses available width on narrow windows, and scrolls when height is insufficient. This is the first visual baseline, not complete design acceptance: large text wrapping, Android/Linux accessibility adapters, and actual platform text shaping need further work.

Reusable UI pieces to extract next: an action button with semantic role, busy/disabled/focus states; a centered task panel with responsive width and safe area; brand heading and supporting text; inline feedback with retry; a recent vault row/list with independent open and forget actions. The page controller should request the Rust authoritative recent-vault state and route Open/Create into platform file capabilities and typed Rust flows. It must preserve the current page and input after cancellation or failure.

## Current framework work

The layout tree now has a reusable centered container and scroll viewport. Scroll events update geometry before repaint. Pointer movement cancels a non-slider press after 10 dp; keyboard focus is independent of touch. Buttons expose enabled state, primary/secondary roles, and Tab/Shift-Tab/Enter/Space navigation. The semantic projection includes labels, roles, bounds, and enabled state; macOS exposes it through AppKit accessibility children. Android uses the bundled HarmonyOS Sans SC 3500 font for Chinese and applies system bar insets once at the host. The image node loads the Keeplune mark from each host asset directory.

The performance table above predates these changes. It remains historical evidence only and must be rerun before claiming current performance.

## 2026-11-06 follow-up

Welcome text and action labels now wrap at narrow widths and larger text scales, with heights returned to layout. A 240 dp / 2× text case is checked. Desktop hover and disabled-state hit testing are shared. The macOS host uses transparent native accessibility controls over the Skia buttons and text; System Events reports the two buttons by their Chinese names. The Android emulator screenshot confirms the bundled CJK font and brand image render. Linux builds and renders under Xvfb. Android/Linux platform accessibility adapters, real input actions, and real-device acceptance remain open.
