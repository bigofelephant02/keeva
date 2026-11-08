#!/usr/bin/env bash
set -euo pipefail

case "${1:-}" in
    "") build_only=false ;;
    --build-only) build_only=true ;;
    *) echo '用法：scripts/run_linux.sh [--build-only]' >&2; exit 2 ;;
esac
cd "$(dirname "$0")/../apps/desktop"
case "$(uname -s):$(uname -m)" in
    Linux:x86_64) architecture=x64 ;;
    Linux:aarch64) architecture=arm64 ;;
    *) echo '此启动脚本支持 x86_64 和 arm64 Linux。' >&2; exit 1 ;;
esac

if pgrep -x keelune >/dev/null; then
    echo '请先在窗口中正常退出 Keelune，再启动本地版本。' >&2
    exit 1
fi

output="$PWD/build/linux"
mkdir -p "$output"
{
    fvm flutter --no-version-check pub get
    fvm flutter --no-version-check build linux --release --no-pub
} 2>&1 | tee "$output/keelune.build.log"

if "$build_only"; then
    exit 0
fi

executable="$output/$architecture/release/bundle/keelune"
nohup setsid "$executable" </dev/null >"$output/keelune.stdout.log" 2>"$output/keelune.stderr.log" &
pid=$!
sleep 2
if ! kill -0 "$pid" 2>/dev/null; then
    echo "Keelune 启动失败。见 $output/keelune.stderr.log" >&2
    exit 1
fi
echo "Keelune 已启动（PID $pid）。日志位于 $output。"
