# 最小底线门禁。新增检查须先符合测试规则文档，再加到这里。
export RUST_TEST_THREADS ?= 1
CARGO_ARGS ?= $(KEEPLUNE_CARGO_ARGS)
FLUTTER ?= fvm flutter
DART ?= fvm dart
DESKTOP := apps/desktop

.PHONY: check check-rust check-desktop test

check: check-rust check-desktop

check-rust:
	cargo fmt --all -- --check
	cargo clippy $(CARGO_ARGS) --workspace --all-targets --all-features --locked -- -D warnings

# Dart 格式与静态分析，以及 macOS Debug 编译（覆盖 Swift 与 Xcode 工程残留）。
check-desktop:
	cd $(DESKTOP) && $(DART) format --output=none --set-exit-if-changed lib integration_test
	cd $(DESKTOP) && $(FLUTTER) analyze --fatal-infos
	cd $(DESKTOP) && $(FLUTTER) build macos --debug

test:
	cargo test $(CARGO_ARGS) --workspace --all-features --locked
