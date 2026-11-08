#!/bin/sh
set -eu
cd "$(dirname "$0")/.."
case "$(uname -s)" in
    Darwin) host=darwin-x86_64; default_sdk="$HOME/Library/Android/sdk" ;;
    Linux) host=linux-x86_64; default_sdk="$HOME/Android/Sdk" ;;
    *) echo "Android Rust builds require a supported NDK host." >&2; exit 1 ;;
esac

sdk="${ANDROID_HOME:-${ANDROID_SDK_ROOT:-}}"
if [ -z "$sdk" ] && [ -f apps/desktop/android/local.properties ]; then
    sdk=$(sed -n 's/^sdk\.dir=//p' apps/desktop/android/local.properties)
fi
if [ -z "$sdk" ]; then
    if [ -d "$default_sdk" ]; then
        sdk="$default_sdk"
    else
        sdk="$HOME/dev/sdk/Android"
    fi
fi
ndk="$sdk/ndk/28.2.13676358/toolchains/llvm/prebuilt/$host/bin"
for tool in aarch64-linux-android26-clang llvm-ar llvm-strip; do
    if [ ! -x "$ndk/$tool" ]; then
        printf 'Missing Android NDK tool: %s\n' "$ndk/$tool" >&2
        exit 1
    fi
done
export CARGO_TARGET_AARCH64_LINUX_ANDROID_LINKER="$ndk/aarch64-linux-android26-clang"
export CC_aarch64_linux_android="$ndk/aarch64-linux-android26-clang"
export AR_aarch64_linux_android="$ndk/llvm-ar"
cargo build -p vault_native --features local-product --target aarch64-linux-android --profile dev
mkdir -p apps/desktop/android/app/src/main/jniLibs/arm64-v8a
cp target/aarch64-linux-android/debug/libvault_native.so apps/desktop/android/app/src/main/jniLibs/arm64-v8a/

"$ndk/llvm-strip" --strip-debug apps/desktop/android/app/src/main/jniLibs/arm64-v8a/libvault_native.so
