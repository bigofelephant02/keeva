#!/bin/sh
set -eu
cd "$(dirname "$0")/.."
sdk="${ANDROID_HOME:-${ANDROID_SDK_ROOT:-$HOME/dev/sdk/Android}}"
ndk="$sdk/ndk/28.2.13676358/toolchains/llvm/prebuilt/darwin-x86_64/bin"
export CARGO_TARGET_AARCH64_LINUX_ANDROID_LINKER="$ndk/aarch64-linux-android26-clang"
export CC_aarch64_linux_android="$ndk/aarch64-linux-android26-clang"
export AR_aarch64_linux_android="$ndk/llvm-ar"
cargo build -p vault_native --features local-product --target aarch64-linux-android --profile dev
mkdir -p apps/desktop/android/app/src/main/jniLibs/arm64-v8a
cp target/aarch64-linux-android/debug/libvault_native.so apps/desktop/android/app/src/main/jniLibs/arm64-v8a/

"$ndk/llvm-strip" --strip-debug apps/desktop/android/app/src/main/jniLibs/arm64-v8a/libvault_native.so
