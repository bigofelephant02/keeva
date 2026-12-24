#!/usr/bin/env python3
"""Generate optimized static website assets from repository brand and screenshot sources.

Usage:
    python3 -B tools/sync_website_assets.py
"""
from __future__ import annotations

from pathlib import Path

from PIL import Image

ROOT = Path(__file__).resolve().parents[1]
OUT_DIR = ROOT / "website" / "assets"

MAX_SHOWCASE_WIDTH = 1600
SHOWCASE_WEBP_QUALITY = 86
OG_JPEG_QUALITY = 80
MARK_SIZE = 128
MARK_WEBP_QUALITY = 88

WEBP_SOURCES = (
    ("docs/screenshots/hero-light.png", "hero-light.webp"),
    ("docs/screenshots/hero-dark.png", "hero-dark.webp"),
    ("docs/screenshots/themes-showcase.png", "themes-showcase.webp"),
    ("docs/screenshots/totp-showcase.png", "totp-showcase.webp"),
    ("docs/screenshots/features-workflow.png", "features-workflow.webp"),
    ("docs/screenshots/mobile-showcase.png", "mobile-showcase.webp"),
)

OBSOLETE_ASSETS = (
    "og-cover.png",
    "keeva-mark.png",
)


def sync_assets() -> None:
    OUT_DIR.mkdir(parents=True, exist_ok=True)

    for name in OBSOLETE_ASSETS:
        old = OUT_DIR / name
        if old.is_file():
            old.unlink()

    for src_rel, dst_name in WEBP_SOURCES:
        src = ROOT / src_rel
        dst = OUT_DIR / dst_name
        with Image.open(src) as img:
            out = img.convert("RGB") if img.mode not in ("RGB", "RGBA") else img
            if out.width > MAX_SHOWCASE_WIDTH:
                new_h = round(out.height * MAX_SHOWCASE_WIDTH / out.width)
                out = out.resize((MAX_SHOWCASE_WIDTH, new_h), Image.Resampling.LANCZOS)
            out.save(dst, format="WEBP", quality=SHOWCASE_WEBP_QUALITY, method=6)
        print(f"generated {dst.relative_to(ROOT)} ({out.width}x{out.height}, {dst.stat().st_size / 1024:.1f} KB)")

    og_src = ROOT / "docs/screenshots/social-preview.png"
    og_dst = OUT_DIR / "og-cover.jpg"
    with Image.open(og_src) as og:
        rgb = og.convert("RGB")
        rgb.save(og_dst, format="JPEG", quality=OG_JPEG_QUALITY, optimize=True, progressive=True)
        print(f"generated {og_dst.relative_to(ROOT)} ({rgb.width}x{rgb.height}, {og_dst.stat().st_size / 1024:.1f} KB)")

    mark_src = ROOT / "design/keeva-mark.png"
    with Image.open(mark_src) as mark:
        rgba = mark.convert("RGBA")

        mark_dst = OUT_DIR / "keeva-mark.webp"
        resized_mark = rgba.resize((MARK_SIZE, MARK_SIZE), Image.Resampling.LANCZOS)
        resized_mark.save(mark_dst, format="WEBP", quality=MARK_WEBP_QUALITY, method=6)
        print(f"generated {mark_dst.relative_to(ROOT)} ({MARK_SIZE}x{MARK_SIZE}, {mark_dst.stat().st_size / 1024:.1f} KB)")

        for size, name in ((32, "favicon-32.png"), (180, "apple-touch-icon.png")):
            resized = rgba.resize((size, size), Image.Resampling.LANCZOS)
            dst = OUT_DIR / name
            resized.save(dst, format="PNG", optimize=True, compress_level=9)
            print(f"generated {dst.relative_to(ROOT)} ({size}x{size}, {dst.stat().st_size / 1024:.1f} KB)")


if __name__ == "__main__":
    sync_assets()
