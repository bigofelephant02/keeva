#!/bin/sh
set -eu
cd "$(dirname "$0")/wasm"
target_dir=${CARGO_TARGET_DIR:-../../../../target/chrome-noise}
# Intentionally word-split CARGO_ARGS so flags like "--config ..." reach Cargo.
# shellcheck disable=SC2086
cargo build ${CARGO_ARGS:-} --locked --lib --release --target wasm32-unknown-unknown --target-dir "$target_dir"
cp "$target_dir/wasm32-unknown-unknown/release/keelune_chrome_noise.wasm" ../noise.wasm
