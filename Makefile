# 最小底线门禁。新增检查须先符合测试规则文档，再加到这里。
export RUST_TEST_THREADS ?= 1
CARGO_ARGS ?= $(KEEPLUNE_CARGO_ARGS)

.PHONY: check test

check:
	cargo fmt --all -- --check
	cargo clippy $(CARGO_ARGS) --workspace --all-targets --all-features --locked -- -D warnings

test:
	cargo test $(CARGO_ARGS) --workspace --all-features --locked
