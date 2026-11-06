#!/usr/bin/env bash
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
mkdir -p "$ROOT/build"
clang++ -std=c++20 -O2 "$ROOT/core/ui.cpp" "$ROOT/tests/core_test.cpp" -o "$ROOT/build/core_test"
"$ROOT/build/core_test"
clang++ -std=c++20 -O2 "$ROOT/core/ui.cpp" "$ROOT/tests/core_bench.cpp" -o "$ROOT/build/core_bench"
"$ROOT/build/core_bench"
