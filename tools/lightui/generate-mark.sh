#!/usr/bin/env bash
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/../.." && pwd)"
TEMP="$(mktemp -d)"
trap 'rm -rf "$TEMP"' EXIT
swift "$ROOT/scripts/render_icon_shape.swift" \
  "$ROOT/apps/desktop/branding/keeplune-icon-master.png" "$TEMP/mark-1024.png" 0
sips -s format png -z 512 512 "$TEMP/mark-1024.png" \
  --out "$ROOT/tools/lightui/assets/keeplune-mark.png" >/dev/null
