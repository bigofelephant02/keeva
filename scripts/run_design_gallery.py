#!/usr/bin/env python3
"""Retired Flutter gallery entrypoint; point callers to the unified H5."""
from pathlib import Path


def main():
    preview = Path(__file__).resolve().parents[1] / 'docs/design/reference/keelune-review.html'
    raise SystemExit(
        '独立 Flutter 设计工作台已废弃，不再构建或启动。'
        f'请在浏览器查看统一 H5 设计稿：{preview}'
    )


if __name__ == '__main__':
    main()
