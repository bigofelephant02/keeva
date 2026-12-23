# 门禁入口。
# 提交前手动运行 make quick；功能完成运行 make check && make test。
CARGO_ARGS ?= $(KEEVA_CARGO_ARGS)

ifeq ($(origin KEEVA_DROPBOX_CLIENT_ID),undefined)
_DROPBOX_DOTENV = $(shell python3 -c 'from pathlib import Path; p = Path(".env"); vals = [l.split("=", 1)[1].strip().strip("\x27\"") for l in (p.read_text(encoding="utf-8").splitlines() if p.is_file() else []) if l.strip() and not l.lstrip().startswith(chr(35)) and l.lstrip().startswith("KEEVA_DROPBOX_CLIENT_ID=")]; v = vals[-1] if vals else ""; print("" if v in ("", "YOUR_DROPBOX_APP_KEY_HERE") else v)')
define _ensure_dropbox_client_id
$(eval KEEVA_DROPBOX_CLIENT_ID := $$(_DROPBOX_DOTENV))
$(if $(KEEVA_DROPBOX_CLIENT_ID),$(eval export KEEVA_DROPBOX_CLIENT_ID),$(eval unexport KEEVA_DROPBOX_CLIENT_ID))
$(eval _ensure_dropbox_client_id :=)
endef
else
define _ensure_dropbox_client_id
$(if $(filter-out YOUR_DROPBOX_APP_KEY_HERE,$(strip $(KEEVA_DROPBOX_CLIENT_ID))),$(eval override KEEVA_DROPBOX_CLIENT_ID := $$(strip $$(KEEVA_DROPBOX_CLIENT_ID)))$(eval export KEEVA_DROPBOX_CLIENT_ID),$(eval unexport KEEVA_DROPBOX_CLIENT_ID))
$(eval _ensure_dropbox_client_id :=)
endef
endif

_EXTENSION_CARGO_ARGS = $(if $(strip $(CARGO_ARGS)),$(shell CARGO_ARGS_IN='$(subst ','\'',$(CARGO_ARGS))' python3 -c 'import os, shlex; cur = os.getcwd(); toks = shlex.split(os.environ.get("CARGO_ARGS_IN", "")); res = lambda t: os.path.abspath(os.path.join(cur, t)) if not os.path.isabs(t) and os.path.exists(os.path.join(cur, t)) else t; print(" ".join("--config=" + res(t[9:]) if t.startswith("--config=") else res(t) if i > 0 and toks[i - 1] == "--config" else t for i, t in enumerate(toks)))'))
ifeq ($(OS),Windows_NT)
FLUTTER ?= flutter
DART ?= dart
PYTHON ?= python
else
_HAS_FENV := $(shell command -v fenv 2>/dev/null)
ifeq ($(_HAS_FENV),)
FLUTTER ?= flutter
DART ?= dart
PYTHON ?= python3
else ifneq ($(shell fenv exec --help >/dev/null 2>&1 && echo ok),)
FLUTTER ?= fenv exec flutter
DART ?= fenv exec dart
PYTHON ?= fenv exec python3
else ifneq ($(shell fenv which flutter >/dev/null 2>&1 && echo ok),)
FLUTTER ?= $(shell fenv which flutter)
DART ?= $(shell fenv which dart)
PYTHON ?= python3
else
FLUTTER ?= flutter
DART ?= dart
PYTHON ?= python3
endif
endif
DESKTOP := app
MACOS_TARGET ?= 15.0

.PHONY: quick check check-arch check-rust check-rust-android check-desktop check-tokens check-ui test test-rust test-interop test-desktop test-swift test-windows test-linux sync-macos-signing build-rust build-rust-windows build-rust-linux build-macos build-macos-release build-windows build-windows-release build-linux build-linux-release build-rust-android build-android build-android-release test-android test-ui test-ui-windows test-ui-linux shots showcase tokens icons frb

# 迭代：与 check 相同，范围很小，全量检查即可。
quick: check

check: check-tokens check-ui check-arch check-rust check-desktop

check-tokens:
	$(PYTHON) -B tools/gen_tokens.py --check

check-ui:
	$(PYTHON) -B tools/check_ui.py

check-arch:
	$(PYTHON) -B tools/check_arch.py
	$(PYTHON) -B -m unittest discover -s tools/tests -p 'test_check_*.py'

check-rust:
	$(_ensure_dropbox_client_id)
	cargo fmt --all -- --check
	cargo fmt --manifest-path tests/interop/Cargo.toml --check
	cargo clippy $(CARGO_ARGS) --workspace --all-targets --locked -- -D warnings
	cargo clippy $(CARGO_ARGS) --manifest-path tests/interop/Cargo.toml --target-dir target --all-targets --locked -- -D warnings
	@if test -x "$(ANDROID_CLANG)" && test -d "$$(rustc --print target-libdir --target aarch64-linux-android 2>/dev/null)"; then \
		CC_aarch64_linux_android="$(ANDROID_CLANG)" \
			AR_aarch64_linux_android="$(ANDROID_NDK_BIN)/llvm-ar" \
			cargo clippy $(CARGO_ARGS) --locked -p keeva_facade --target aarch64-linux-android -- -D warnings; \
	else \
		echo "skip check-rust-android: Android NDK 或 aarch64-linux-android 目标未安装"; \
	fi

check-rust-android:
	$(_ensure_dropbox_client_id)
	@test -x "$(ANDROID_CLANG)" || { echo "未找到 Android NDK 工具链：$(ANDROID_NDK)"; exit 1; }
	@test -d "$$(rustc --print target-libdir --target aarch64-linux-android 2>/dev/null)" || { echo "未安装 Rust 目标：aarch64-linux-android"; exit 1; }
	CC_aarch64_linux_android="$(ANDROID_CLANG)" \
		AR_aarch64_linux_android="$(ANDROID_NDK_BIN)/llvm-ar" \
		cargo clippy $(CARGO_ARGS) --locked -p keeva_facade --target aarch64-linux-android -- -D warnings

check-desktop:
	cd $(DESKTOP) && $(DART) format --output=none --set-exit-if-changed lib test test_shots integration_test
	cd $(DESKTOP) && $(FLUTTER) analyze --fatal-infos

test: test-rust test-desktop

test-rust:
	$(_ensure_dropbox_client_id)
	cargo test $(CARGO_ARGS) --workspace --locked

test-interop:
	$(_ensure_dropbox_client_id)
	@CARGO_ARGS="$(_EXTENSION_CARGO_ARGS)" $(PYTHON) -B tools/test_interop.py

test-desktop:
	cd $(DESKTOP) && $(FLUTTER) test $(FLUTTER_TEST_ARGS)

SWIFT_TEST_DIR ?= $(CURDIR)/target/native-tests
SWIFT_TEST_RESULT ?= $(SWIFT_TEST_DIR)/$(shell uuidgen).xcresult

sync-macos-signing:
	@python3 tools/macos/sync_signing.py

test-swift: sync-macos-signing
test-swift: result_path := $(SWIFT_TEST_RESULT)
test-swift:
	@mkdir -p "$(SWIFT_TEST_DIR)"
	xcodebuild test -project app/macos/Runner.xcodeproj -scheme PlatformContracts \
		-destination 'platform=macOS,arch=arm64' -parallel-testing-enabled NO \
		-derivedDataPath "$(SWIFT_TEST_DIR)/build" -resultBundlePath "$(result_path)"
	@xcrun xcresulttool get test-results summary --path "$(result_path)" | \
		python3 -c 'import json, sys; result = json.load(sys.stdin); print("Swift tests:", result["passedTests"], "passed,", result["skippedTests"], "skipped"); sys.exit(result["passedTests"] == 0)'

.PHONY: build-extension test-extension

# Chrome 加载 extensions/chrome 中的清单和本机构建的 WASM。
build-extension:
	$(_ensure_dropbox_client_id)
	CARGO_ARGS="$(_EXTENSION_CARGO_ARGS)" $(PYTHON) -B extensions/chrome/crypto/build.py

test-extension: build-extension
	$(_ensure_dropbox_client_id)
	cd extensions/chrome && CARGO_ARGS="$(_EXTENSION_CARGO_ARGS)" node --test test/*.test.mjs
	cargo test $(CARGO_ARGS) --locked --manifest-path extensions/chrome/test/interop/Cargo.toml --target-dir target --test chrome_core

# 由设计稿重新生成 Flutter 颜色 token。
tokens:
	$(PYTHON) -B tools/gen_tokens.py

# 由 design/keeva_icon.svg 重新生成各平台应用图标与品牌标志。
icons:
	$(PYTHON) -B tools/generate_app_icons.py

# 改了 facade 的 api 后重新生成 FRB 绑定，并按 rustfmt / dart format 规范化。
frb:
	fenv exec flutter_rust_bridge_codegen generate
	cargo fmt --all
	cd $(DESKTOP) && $(DART) format lib/src/rust >/dev/null

# 应用链接的 Rust 静态库。strip 关闭见 Cargo.toml（rust-lang/rust#157750）。
build-rust:
	$(_ensure_dropbox_client_id)
	env -u CARGO_BUILD_TARGET MACOSX_DEPLOYMENT_TARGET=$(MACOS_TARGET) cargo build $(CARGO_ARGS) --locked -p keeva_facade --release --target-dir target

# 改了 Swift/Xcode 工程或要交付构建时运行。
build-macos: sync-macos-signing
	cd $(DESKTOP) && $(FLUTTER) build macos --debug

# 构建 macOS Release 应用（本地自签名需先在 .signing.env 配置 KEEVA_MACOS_SIGN_IDENTITY，见 .signing.env.example）。
build-macos-release: sync-macos-signing
	cd $(DESKTOP) && $(FLUTTER) build macos --release

ANDROID_API ?= 31
ANDROID_NDK_VERSION ?= 28.2.13676358
ANDROID_HOME_RESOLVED := $(if $(ANDROID_HOME),$(ANDROID_HOME),$(ANDROID_SDK_ROOT))
ANDROID_NDK ?= $(ANDROID_HOME_RESOLVED)/ndk/$(ANDROID_NDK_VERSION)
ANDROID_NDK_PREBUILT = $(firstword $(wildcard $(ANDROID_NDK)/toolchains/llvm/prebuilt/*))
ANDROID_NDK_BIN ?= $(if $(ANDROID_NDK_PREBUILT),$(ANDROID_NDK_PREBUILT)/bin,)
ANDROID_CLANG = $(ANDROID_NDK_BIN)/aarch64-linux-android$(ANDROID_API)-clang
ANDROID_JNILIBS := $(DESKTOP)/build/app/generated/keeva/jniLibs

# 交叉编译 Android Rust 动态库（仅 arm64-v8a），并校验 16 KB 页对齐。
build-rust-android:
	$(_ensure_dropbox_client_id)
	@test -x "$(ANDROID_CLANG)" || { echo "未找到 Android NDK 工具链：$(ANDROID_NDK)"; exit 1; }
	CARGO_TARGET_AARCH64_LINUX_ANDROID_LINKER="$(ANDROID_CLANG)" \
		CC_aarch64_linux_android="$(ANDROID_CLANG)" \
		AR_aarch64_linux_android="$(ANDROID_NDK_BIN)/llvm-ar" \
		CARGO_TARGET_AARCH64_LINUX_ANDROID_RUSTFLAGS="-C link-arg=-Wl,-z,max-page-size=16384" \
		cargo build $(CARGO_ARGS) --locked -p keeva_facade --target aarch64-linux-android --release --target-dir target
	mkdir -p "$(ANDROID_JNILIBS)/arm64-v8a"
	cp target/aarch64-linux-android/release/libkeeva_facade.so "$(ANDROID_JNILIBS)/arm64-v8a/libkeeva_facade.so"
	@for abi in arm64-v8a; do \
		"$(ANDROID_NDK_BIN)/llvm-readelf" -l "$(ANDROID_JNILIBS)/$$abi/libkeeva_facade.so" | \
		python3 -c 'import sys; lines = [l for l in sys.stdin if "LOAD" in l]; aligns = [l.split()[-1] for l in lines]; print(sys.argv[1], "LOAD aligns:", aligns); assert aligns and all(int(a, 16) >= 0x4000 for a in aligns), f"16 KB alignment failed: {aligns}"' "$$abi"; \
	done

# 改了 Android Kotlin/Gradle 工程或 Rust 门面后构建 Debug APK。
build-android:
	cd $(DESKTOP) && $(FLUTTER) build apk --debug --target-platform android-arm64
	@python3 -c 'from zipfile import ZipFile; archive = ZipFile("$(DESKTOP)/build/app/outputs/flutter-apk/app-debug.apk"); abis = sorted({name.split("/")[1] for name in archive.namelist() if name.startswith("lib/") and len(name.split("/")) > 2}); print("APK ABIs:", abis); assert abis == ["arm64-v8a"], f"Unexpected APK ABIs: {abis}"'

# 构建正式签名 Release APK（需先在 .signing.env 配置 KEEVA_ANDROID_*，见 .signing.env.example）。
build-android-release:
	cd $(DESKTOP) && $(FLUTTER) build apk --release --target-platform android-arm64
	@python3 -c 'from zipfile import ZipFile; archive = ZipFile("$(DESKTOP)/build/app/outputs/flutter-apk/app-release.apk"); abis = sorted({name.split("/")[1] for name in archive.namelist() if name.startswith("lib/") and len(name.split("/")) > 2}); print("Release APK ABIs:", abis); assert abis == ["arm64-v8a"], f"Unexpected APK ABIs: {abis}"'

# 运行 Android Kotlin JVM 合约单测；零用例时失败。
test-android:
	cd $(DESKTOP)/android && ./gradlew :app:testDebugUnitTest
	@python3 -c 'import glob, sys, xml.etree.ElementTree as ET; files = sorted(glob.glob("$(DESKTOP)/build/app/test-results/testDebugUnitTest/TEST-*.xml")); suites = [ET.parse(f).getroot() for f in files]; total = sum(int(s.attrib.get("tests", 0)) for s in suites); fails = sum(int(s.attrib.get("failures", 0)) + int(s.attrib.get("errors", 0)) for s in suites); skips = sum(int(s.attrib.get("skipped", 0)) for s in suites); print(f"Android tests: {total - fails - skips} passed, {fails} failed, {skips} skipped (total {total})"); sys.exit(1 if total == 0 or fails > 0 else 0)'

# 评审截图：无窗口渲染 PNG 到 target/shots，不进 make test，仅 macOS（系统字体）。
SHOTS_DIR ?= $(CURDIR)/target/shots
SHOT_FONT_LATIN ?= /System/Library/Fonts/SFNS.ttf
SHOT_FONT_HAN ?= $(firstword $(wildcard /System/Library/AssetsV2/com_apple_MobileAsset_Font*/*.asset/AssetData/PingFang.ttc))

shots:
	@test -n "$(SHOT_FONT_HAN)" || { echo "未找到 PingFang.ttc，请设置 SHOT_FONT_HAN"; exit 1; }
	mkdir -p "$(SHOTS_DIR)"
	cd $(DESKTOP) && $(FLUTTER) test test_shots --dart-define="SHOTS_DIR=$(SHOTS_DIR)" --dart-define="FONT_LATIN=$(SHOT_FONT_LATIN)" --dart-define="FONT_HAN=$(SHOT_FONT_HAN)"
	@echo "截图：$(SHOTS_DIR)"

# 开源宣传图与 Social Preview：渲染原始 2x 截图并合成为 docs/screenshots/ 下的成品 PNG。
SHOWCASE_RAW_DIR ?= $(CURDIR)/target/showcase_raw

showcase:
	@test -n "$(SHOT_FONT_HAN)" || { echo "未找到 PingFang.ttc，请设置 SHOT_FONT_HAN"; exit 1; }
	mkdir -p "$(SHOWCASE_RAW_DIR)"
	cd $(DESKTOP) && $(FLUTTER) test test_shots/showcase_shots_test.dart --dart-define="SHOTS_DIR=$(SHOWCASE_RAW_DIR)" --dart-define="FONT_LATIN=$(SHOT_FONT_LATIN)" --dart-define="FONT_HAN=$(SHOT_FONT_HAN)"
	$(PYTHON) -B tools/gen_showcase.py --raw-dir "$(SHOWCASE_RAW_DIR)" --out-dir "$(CURDIR)/docs/screenshots"

# 真实窗口验收（会弹出窗口并抢焦点）。
SYNTHETIC_VAULT ?= $(CURDIR)/target/test-ui/synthetic.kdbx

COMPOUND_FIXTURE ?= $(dir $(SYNTHETIC_VAULT))with-key.kdbx

test-ui: sync-macos-signing
	$(_ensure_dropbox_client_id)
	mkdir -p $(dir $(SYNTHETIC_VAULT))
	cargo run $(CARGO_ARGS) --locked -q -p keeva_platform --example synthetic_vault -- "$(SYNTHETIC_VAULT)" "$(COMPOUND_FIXTURE)"
	cd $(DESKTOP) && $(FLUTTER) test integration_test -d macos --dart-define=SYNTHETIC_VAULT_B64=$$(base64 -i "$(SYNTHETIC_VAULT)" | tr -d "\n") --dart-define=COMPOUND_FIXTURE_B64=$$(base64 -i "$(COMPOUND_FIXTURE)" | tr -d "\n")

# 打包现有签名应用。INSTALLER_IDENTITY 指定 Developer ID Installer 证书。
# NOTARY_PROFILE 指定 notarytool 钥匙串配置。两者均留空时仅供本地验包。
APP_BUNDLE ?= $(CURDIR)/app/build/macos/Build/Products/Release/Keeva.app
DMG_OUTPUT ?= $(CURDIR)/target/package/Keeva.dmg
DEV_APP_BUNDLE ?= $(CURDIR)/app/build/macos/Build/Products/Debug/Keeva.app
export INSTALLER_IDENTITY NOTARY_PROFILE

.PHONY: package-macos test-package-macos package-windows test-package-windows package-linux test-package-linux package-chrome register-chrome-dev unregister-chrome-dev register-chrome-dev-windows unregister-chrome-dev-windows register-chrome-dev-linux unregister-chrome-dev-linux uninstall-macos
WINDOWS_ARCH ?= x64
WINDOWS_RUST_TARGET ?= $(if $(filter arm64,$(WINDOWS_ARCH)),aarch64-pc-windows-msvc,x86_64-pc-windows-msvc)
WINDOWS_FLUTTER_TARGET := $(if $(filter arm64,$(WINDOWS_ARCH)),--target-platform windows-arm64,)
WINDOWS_BUNDLE_DIR ?= $(CURDIR)/app/build/windows/$(WINDOWS_ARCH)/runner/Release
WINDOWS_PACKAGE_DIR ?= $(CURDIR)/target/package/windows/$(WINDOWS_ARCH)
WINDOWS_TEST_BUILD_DIR ?= $(CURDIR)/app/windows/tests/build

build-rust-windows:
	$(_ensure_dropbox_client_id)
	cargo build $(CARGO_ARGS) --locked -p keeva_facade --target $(WINDOWS_RUST_TARGET) --release --target-dir target

build-windows:
	$(_ensure_dropbox_client_id)
	cd $(DESKTOP) && $(FLUTTER) build windows --debug $(WINDOWS_FLUTTER_TARGET)

build-windows-release:
	$(_ensure_dropbox_client_id)
	cd $(DESKTOP) && $(FLUTTER) build windows --release $(WINDOWS_FLUTTER_TARGET)

test-windows:
	cmake -S app/windows/tests -B "$(WINDOWS_TEST_BUILD_DIR)"
	cmake --build "$(WINDOWS_TEST_BUILD_DIR)" --config Release
	ctest --test-dir "$(WINDOWS_TEST_BUILD_DIR)" -C Release --output-on-failure

test-ui-windows:
	$(_ensure_dropbox_client_id)
	$(PYTHON) -B -c "from pathlib import Path; Path('$(SYNTHETIC_VAULT)').parent.mkdir(parents=True, exist_ok=True)"
	cargo run $(CARGO_ARGS) --locked -q -p keeva_platform --example synthetic_vault -- "$(SYNTHETIC_VAULT)" "$(COMPOUND_FIXTURE)"
	$(PYTHON) -B -c "import base64, subprocess, sys; from pathlib import Path; s = base64.b64encode(Path('$(SYNTHETIC_VAULT)').read_bytes()).decode(); c = base64.b64encode(Path('$(COMPOUND_FIXTURE)').read_bytes()).decode(); sys.exit(subprocess.call(['$(FLUTTER)', 'test', 'integration_test', '-d', 'windows', f'--dart-define=SYNTHETIC_VAULT_B64={s}', f'--dart-define=COMPOUND_FIXTURE_B64={c}'], cwd='$(DESKTOP)'))"

package-macos:
	$(PYTHON) -B tools/macos/package.py "$(APP_BUNDLE)" "$(DMG_OUTPUT)"

test-package-macos: package-macos
	$(PYTHON) -B tools/macos/test_package.py "$(DMG_OUTPUT)"

package-windows:
	$(PYTHON) -B tools/windows/package.py --arch "$(WINDOWS_ARCH)" --bundle-dir "$(WINDOWS_BUNDLE_DIR)" --output-dir "$(WINDOWS_PACKAGE_DIR)" $(WINDOWS_PACKAGE_ARGS)

test-package-windows:
	$(PYTHON) -B tools/windows/test_package.py --staging-dir "$(WINDOWS_PACKAGE_DIR)/staging" --output-dir "$(WINDOWS_PACKAGE_DIR)" --arch "$(WINDOWS_ARCH)"

CHROME_PACKAGE_DIR ?= $(CURDIR)/target/package/chrome

package-chrome:
	$(_ensure_dropbox_client_id)
	CARGO_ARGS="$(_EXTENSION_CARGO_ARGS)" $(PYTHON) -B tools/chrome/package.py --output-dir "$(CHROME_PACKAGE_DIR)"

register-chrome-dev:
	$(PYTHON) -B tools/macos/chrome_host.py register "$(DEV_APP_BUNDLE)"

unregister-chrome-dev:
	$(PYTHON) -B tools/macos/chrome_host.py unregister

WINDOWS_DEV_BUNDLE_DIR ?= $(CURDIR)/app/build/windows/$(WINDOWS_ARCH)/runner/Debug

register-chrome-dev-windows:
	$(PYTHON) -B tools/windows/chrome_host.py register "$(WINDOWS_DEV_BUNDLE_DIR)"

unregister-chrome-dev-windows:
	$(PYTHON) -B tools/windows/chrome_host.py unregister --bundle-dir "$(WINDOWS_DEV_BUNDLE_DIR)"

LINUX_ARCH ?= x64
LINUX_RUST_TARGET ?= $(if $(filter arm64,$(LINUX_ARCH)),aarch64-unknown-linux-gnu,x86_64-unknown-linux-gnu)
LINUX_FLUTTER_TARGET := $(if $(filter arm64,$(LINUX_ARCH)),--target-platform linux-arm64,)
LINUX_BUNDLE_DIR ?= $(CURDIR)/app/build/linux/$(LINUX_ARCH)/release/bundle
LINUX_PACKAGE_DIR ?= $(CURDIR)/target/package/linux/$(LINUX_ARCH)
LINUX_TEST_BUILD_DIR ?= $(CURDIR)/app/linux/tests/build
LINUX_DEV_BUNDLE_DIR ?= $(CURDIR)/app/build/linux/$(LINUX_ARCH)/debug/bundle

build-rust-linux:
	$(_ensure_dropbox_client_id)
	cargo build $(CARGO_ARGS) --locked -p keeva_facade --target $(LINUX_RUST_TARGET) --release --target-dir target

build-linux:
	$(_ensure_dropbox_client_id)
	cd $(DESKTOP) && $(FLUTTER) build linux --debug $(LINUX_FLUTTER_TARGET)

build-linux-release:
	$(_ensure_dropbox_client_id)
	cd $(DESKTOP) && $(FLUTTER) build linux --release $(LINUX_FLUTTER_TARGET)

test-linux:
	cmake -S app/linux/tests -B "$(LINUX_TEST_BUILD_DIR)" -G Ninja
	cmake --build "$(LINUX_TEST_BUILD_DIR)"
	ctest --test-dir "$(LINUX_TEST_BUILD_DIR)" --output-on-failure

test-ui-linux:
	$(_ensure_dropbox_client_id)
	mkdir -p $(dir $(SYNTHETIC_VAULT))
	cargo run $(CARGO_ARGS) --locked -q -p keeva_platform --example synthetic_vault -- "$(SYNTHETIC_VAULT)" "$(COMPOUND_FIXTURE)"
	cd $(DESKTOP) && $(FLUTTER) test integration_test -d linux --dart-define=SYNTHETIC_VAULT_B64=$$(base64 -w 0 "$(SYNTHETIC_VAULT)") --dart-define=COMPOUND_FIXTURE_B64=$$(base64 -w 0 "$(COMPOUND_FIXTURE)")

package-linux:
	$(PYTHON) -B tools/linux/package.py --arch "$(LINUX_ARCH)" --bundle-dir "$(LINUX_BUNDLE_DIR)" --output-dir "$(LINUX_PACKAGE_DIR)"

test-package-linux:
	$(PYTHON) -B tools/linux/test_package.py --output-dir "$(LINUX_PACKAGE_DIR)" --arch "$(LINUX_ARCH)"

register-chrome-dev-linux:
	$(PYTHON) -B tools/linux/chrome_host.py register "$(LINUX_DEV_BUNDLE_DIR)"

unregister-chrome-dev-linux:
	$(PYTHON) -B tools/linux/chrome_host.py unregister

uninstall-macos:
	./tools/macos/uninstall.sh
