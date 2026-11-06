# Keelune UI prototype

The isolated `tools/lightui` prototype renders one Keeplune welcome tree on macOS, Linux, and Android. It does not open a password vault or connect to user data. The same C++20 core owns layout, clipping, hit testing, control state, focus, scrolling, and a semantic snapshot. The platform hosts own windows, system insets, events, fonts/assets, and native semantic controls.

## Rendering path

`App::paint` calls the small `Canvas` interface; `SkiaCanvas` sends those calls directly to `SkCanvas` on a Skia GPU surface. There are no OpenGL draw commands for UI elements. Skia uses Metal on macOS and EGL/OpenGL ES or OpenGL on Android/Linux to acquire and present GPU surfaces. The graphics backend stays in each host. Bitmap assets use Skia linear filtering with linear mipmaps when scaled.

The welcome mark is generated at 512 px from the brand master through the existing superellipse crop with `./tools/lightui/generate-mark.sh`. Android refreshes its local copy on launch so an updated APK displays the new mark. The original artwork is raster, so small 1x displays can still reveal pixel edges along the key diagonal.

## Build and run

- macOS: `./tools/lightui/run-macos.sh` opens `tools/lightui/build/Keelune.app`.
- Linux arm64: `./tools/lightui/run-linux-container.sh` builds `tools/lightui/build/linux/lightui-linux` using Docker. From `tools/lightui`, run `build/linux/lightui-linux` in a graphical Linux session.
- Android: `./tools/lightui/fetch-skia.sh`, then `apps/desktop/android/gradlew -p tools/lightui/platform/android :app:assembleRelease -PskiaRoot="$PWD/tools/lightui/.deps/headers/package/cpp/skia" -PskiaLibDir="$PWD/tools/lightui/.deps/android/package/libs"`. The APK is `tools/lightui/platform/android/app/build/outputs/apk/release/app-release.apk`.
- Core checks and layout microbenchmark: `./tools/lightui/tests/run.sh`.
- Linux system semantics check: build the Docker image, then run `tests/linux_a11y.py` beside the GTK sample in `dbus-run-session` and Xvfb. The test reads AT-SPI roles and labels.

macOS and Android use pinned React Native Skia m150 prebuilt libraries; Linux builds Skia m150 from source. All downloaded dependencies and build outputs are ignored by Git. The shared HarmonyOS Sans SC 3500 font carries its license and source metadata in `assets/fonts`.

## Welcome page capabilities

The welcome tree contains a brand image, title, supporting text, and primary/secondary actions. A centered container caps content at 400 dp; narrow windows use their available width, and short windows scroll. Text and buttons wrap and grow at larger text scales. Android reads the system font scale and applies system bar insets at the host. Core input handles tap, press cancellation after drag, scroll, Tab/Shift-Tab, Enter/Space, hover, disabled hit testing, and independent keyboard focus. Completed actions enter an ordered queue; cancellation and root replacement revoke pending actions.

The semantic snapshot contains visible text and button roles, labels, bounds, and enabled state. macOS exposes native transparent controls and System Events reads both Chinese button labels. Android exposes native transparent controls and `uiautomator` reads the title, description, and both buttons. Linux exposes GTK controls and AT-SPI reads both buttons as push buttons. Visual content remains Skia drawn.

Action IDs 20 and 21 represent Open vault and Create vault. They currently stop at the UI event boundary. The Rust session, native file selection/authorization, recent vaults, cancellation, errors, and retry still need production integration. This prototype is not a replacement for the existing Keeplune Flutter product page.

## Performance observations (2026-11-06)

The retained `sampleTree()` workload contains basic controls and 1,000 scrollable rows. The Flutter Release comparison in `flutter_compare` uses the same approximate workload. The current foreground runs were serial:

| Host | Implementation and timing span | Samples | p95 | p99 |
| --- | --- | ---: | ---: | ---: |
| macOS 60 Hz | Keelune, drawable acquired through GPU commit | 481 | 0.840 ms | 0.975 ms |
| macOS 60 Hz | Keelune, draw through GPU commit | 481 | 0.750 ms | 0.847 ms |
| macOS 60 Hz | Flutter `FrameTiming.totalSpan` | 483 | 2.618 ms | 4.464 ms |
| Android API 37 arm64 emulator, software GPU | Keelune native call | 480 | 3.695 ms | 5.650 ms |
| Android API 37 arm64 emulator, software GPU | Flutter `FrameTiming.totalSpan` | 485 | 7.463 ms | 10.132 ms |

These spans are different and do not prove a speed ratio or displayed frame interval. Linux was rendered under Xvfb/llvmpipe without a comparable GPU timing. Physical-device performance and frame pacing remain unverified.

## Remaining framework work

Accurate shaping and font fallback for arbitrary user text, platform IME composition, a typed production action port, high-contrast themes, and production lifecycle handling are not complete. The current line wrapping is a width estimate suitable for the fixed welcome copy; it is not a full text layout engine. Finish these before using the framework for password-vault content.

## Theme behavior

The shared `Theme` supplies paired foreground/background roles for light and dark modes. macOS follows effective appearance, Android follows `uiMode` and colors the system-bar background and icons, and Linux follows GTK dark-theme preference. Android light and dark screenshots were inspected; the muted text and both action pairs have measured contrast ratios above 4.5:1 in the current palette. System dark mode was restored after the emulator check.
