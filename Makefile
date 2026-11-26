# 门禁入口。新增检查须先符合 docs/dev/testing.md，再加到这里。
CARGO_ARGS ?= $(KEEPLUNE_CARGO_ARGS)
FLUTTER ?= fenv exec flutter
DART ?= fenv exec dart
DESKTOP := apps/desktop
MACOS_TARGET ?= 12.0

# 相对 HEAD 的改动（含暂存与未跟踪），供 quick 只检查受影响部分。
CHANGED = $(shell { git diff --name-only HEAD; git ls-files --others --exclude-standard; } | sort -u)
CHANGED_CRATES = $(sort $(foreach f,$(CHANGED),$(if $(filter crates/%,$(f)),$(word 2,$(subst /, ,$(f))))))
CHANGED_DART = $(filter $(DESKTOP)/%.dart,$(CHANGED))

.PHONY: setup quick check check-rust check-desktop test build-macos test-ui

# 新克隆：启用仓库 hook。
setup:
	git config --local core.hooksPath .githooks

# 迭代：只检查改动的 crate 与 Dart。
quick:
	@[ "$$(git config --get core.hooksPath)" = .githooks ] || echo "warning: 提交 hook 未启用，先运行 make setup" >&2
	cargo fmt --all -- --check
	@for c in $(CHANGED_CRATES); do \
	  echo "== $$c"; \
	  cargo clippy $(CARGO_ARGS) -p $$c --all-targets --all-features --locked -q -- -D warnings || exit 1; \
	  cargo test $(CARGO_ARGS) -p $$c --all-features --locked -q || exit 1; \
	done
	@if [ -n "$(CHANGED_DART)" ]; then \
	  cd $(DESKTOP) && $(DART) format --output=none --set-exit-if-changed lib integration_test && $(FLUTTER) analyze --fatal-infos; \
	fi

# 功能完成：全量静态检查。
check: check-rust check-desktop

check-rust:
	cargo fmt --all -- --check
	cargo clippy $(CARGO_ARGS) --workspace --all-targets --all-features --locked -- -D warnings

check-desktop:
	cd $(DESKTOP) && $(DART) format --output=none --set-exit-if-changed lib integration_test
	cd $(DESKTOP) && $(FLUTTER) analyze --fatal-infos

test:
	cargo test $(CARGO_ARGS) --workspace --all-features --locked

# 按需：先重编应用链接的 Rust 静态库，再构建 macOS Debug（覆盖 Swift 与 Xcode 工程）。
build-macos:
	MACOSX_DEPLOYMENT_TARGET=$(MACOS_TARGET) CARGO_PROFILE_RELEASE_STRIP=none \
	  cargo build $(CARGO_ARGS) --locked -p vault_native --features local-product --release --target-dir target/local-product
	cd $(DESKTOP) && $(FLUTTER) build macos --debug

# 按需：真实窗口人工验收项（合成库）。
test-ui:
	cd $(DESKTOP) && $(FLUTTER) test integration_test -d macos
