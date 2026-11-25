# L0 check：提交钩子同款快速检查
# L1 test：阶段完成标准（原则门禁 + Rust 单测 + Dart 单测/FakePlatform 流程）
# L2 release：完整 Foundation 验证与 Release，仅在用户要求时执行
export RUST_TEST_THREADS ?= 1
CARGO_ARGS ?= $(KEEPLUNE_CARGO_ARGS)

.PHONY: check test test-rust test-dart release

check:
	python3 scripts/check_first_principle.py
	python3 -m unittest discover -s scripts -p 'test_check_first_principle.py'
	cargo fmt --all -- --check

test: check test-rust test-dart
	python3 scripts/verify_first_principle.py

test-rust:
	cargo test $(CARGO_ARGS) -p vault_native --features local-product --lib

test-dart:
	cd apps/desktop && fvm flutter test

release:
	python3 scripts/verify_foundation.py
