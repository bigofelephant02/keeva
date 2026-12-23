#!/usr/bin/env python3
"""Generate macOS, Android, Windows, Chrome, and brand mark icons from design/keeva_icon.svg.

Usage:
    python3 -B tools/generate_app_icons.py
"""
from __future__ import annotations

import io
import re
import struct
import subprocess
import tempfile
from pathlib import Path

from PIL import Image, ImageDraw, ImageFilter

ROOT = Path(__file__).resolve().parents[1]
MASTER_SVG = ROOT / "design" / "keeva_icon.svg"
SIZE = 1024

DESIGN_MARK_PATH = ROOT / "design" / "keeva-mark.png"
APP_MARK_PATH = ROOT / "app" / "assets" / "branding" / "keeva-mark.png"
CHROME_BRAND_PATH = ROOT / "extensions" / "chrome" / "brand.png"

MACOS_OUT_DIR = ROOT / "app" / "macos" / "Runner" / "Assets.xcassets" / "AppIcon.appiconset"
MACOS_SIZES = (16, 32, 64, 128, 256, 512, 1024)

ANDROID_RES_DIR = ROOT / "app" / "android" / "app" / "src" / "main" / "res"
ANDROID_SPLASH_PATH = ANDROID_RES_DIR / "drawable-nodpi" / "ic_splash_mark.png"
ANDROID_ADAPTIVE_SIZES = {
    "mdpi": 108,
    "hdpi": 162,
    "xhdpi": 216,
    "xxhdpi": 324,
    "xxxhdpi": 432,
}

WINDOWS_APP_ICO_PATH = ROOT / "app" / "windows" / "runner" / "resources" / "app_icon.ico"
WINDOWS_APP_ICO_SIZES = (16, 24, 32, 48, 64, 256)
WINDOWS_TRAY_ICO_PATH = ROOT / "app" / "windows" / "runner" / "resources" / "tray_icon.ico"
WINDOWS_TRAY_ICO_SIZES = (16, 20, 24, 32, 48)

RIM_RGB = (228, 232, 240)
RIM_TOP = 112
RIM_BOT = 34


def render_svg_text(svg_text: str, tmp_dir: Path, name: str, size: int = SIZE) -> Image.Image:
    svg_path = tmp_dir / f"{name}.svg"
    png_2048 = tmp_dir / f"{name}_2048.png"
    svg_path.write_text(svg_text, encoding="utf-8")
    subprocess.run(
        ["rsvg-convert", "-w", "2048", "-h", "2048", "-o", str(png_2048), str(svg_path)],
        check=True,
    )
    with Image.open(png_2048) as im:
        return im.convert("RGBA").resize((size, size), Image.Resampling.LANCZOS)


def squircle_mask(size: int, power: float = 5.0, ss: int = 4) -> Image.Image:
    big = size * ss
    a = big / 2.0
    coords = [abs((i + 0.5 - a) / a) ** power for i in range(big)]
    mask_bytes = bytearray(big * big)
    for y, yp in enumerate(coords):
        row = y * big
        rem = 1.0 - yp
        for x, xp in enumerate(coords):
            if xp <= rem:
                mask_bytes[row + x] = 255
    return Image.frombytes("L", (big, big), bytes(mask_bytes)).resize(
        (size, size), Image.Resampling.LANCZOS
    )


def apply_squircle(
    master: Image.Image,
    base_mask: Image.Image,
    *,
    shadow_dy: int = 0,
    shadow_alpha: float = 0.0,
    shadow_blur: int = 0,
    rim_rgb: tuple[int, int, int] = RIM_RGB,
    rim_top: int = RIM_TOP,
    rim_bot: int = RIM_BOT,
) -> Image.Image:
    canvas = Image.new("RGBA", (SIZE, SIZE), (0, 0, 0, 0))
    sq = base_mask.size[0]
    offset = (SIZE - sq) // 2

    if shadow_alpha > 0.0:
        sh_a = Image.new("L", (SIZE, SIZE), 0)
        sh_a.paste(base_mask.point(lambda v: int(v * shadow_alpha)), (offset, offset + shadow_dy))
        if shadow_blur > 0:
            sh_a = sh_a.filter(ImageFilter.GaussianBlur(radius=shadow_blur))
        sh = Image.new("RGBA", (SIZE, SIZE), (0, 0, 0, 0))
        sh.putalpha(sh_a)
        canvas = Image.alpha_composite(canvas, sh)

    art_sq = master.resize((sq, sq), Image.Resampling.LANCZOS)
    clipped = Image.new("RGBA", (sq, sq), (0, 0, 0, 0))
    clipped.paste(art_sq, (0, 0), base_mask)

    inner = base_mask.filter(ImageFilter.MinFilter(5))
    ring_bytes = bytes(max(0, a - b) for a, b in zip(base_mask.tobytes(), inner.tobytes()))
    ring = Image.frombytes("L", (sq, sq), ring_bytes)

    rim_grad = Image.new("RGBA", (sq, sq), (0, 0, 0, 0))
    draw = ImageDraw.Draw(rim_grad)
    for y in range(sq):
        t = y / (sq - 1)
        a = int(round(rim_top * ((1 - t) ** 2.0) + rim_bot * (t ** 1.4) + 12))
        draw.line([(0, y), (sq, y)], fill=(*rim_rgb, min(255, a)))
    rim_final = Image.new("RGBA", (sq, sq), (0, 0, 0, 0))
    rim_final.paste(rim_grad, (0, 0), ring)
    clipped = Image.alpha_composite(clipped, rim_final)

    canvas.alpha_composite(clipped, (offset, offset))
    return canvas


def derive_android_background_svg(svg_text: str) -> str:
    marker = '<g filter="url(#drop)">'
    start = svg_text.find(marker)
    if start == -1:
        raise RuntimeError(f"missing foreground {marker} block")
    # Remove leading whitespace/newline before the block when present.
    block_start = start
    while block_start > 0 and svg_text[block_start - 1] in " \t":
        block_start -= 1
    if block_start > 0 and svg_text[block_start - 1] == "\n":
        block_start -= 1

    depth = 0
    for tag in re.finditer(r"<g\b|</g>", svg_text[start:]):
        if tag.group(0) == "<g":
            depth += 1
        else:
            depth -= 1
            if depth == 0:
                end = start + tag.end()
                return svg_text[:block_start] + svg_text[end:]
    raise RuntimeError(f"unclosed foreground {marker} block")


def derive_android_foreground_svg(svg_text: str) -> str:
    derived, rect_count = re.subn(
        r'\s*<rect width="1024" height="1024" fill="url\(#(?:bg|diagLight|diagRim)\)"/>',
        "",
        svg_text,
    )
    if rect_count != 3:
        raise RuntimeError(f"expected 3 background <rect> elements, removed {rect_count}")

    derived, group_count = re.subn(
        r'<g filter="url\(#drop\)">',
        '<g filter="url(#drop)" transform="translate(512 512) scale(0.84) translate(-512 -512)">',
        derived,
        count=1,
    )
    if group_count != 1:
        raise RuntimeError(f'expected 1 foreground <g filter="url(#drop)"> tag, updated {group_count}')
    return derived


def save_resized(img: Image.Image, out_path: Path, size: int) -> None:
    out_path.parent.mkdir(parents=True, exist_ok=True)
    resized = img if img.size == (size, size) else img.resize((size, size), Image.Resampling.LANCZOS)
    resized.save(out_path, format="PNG", optimize=True)


def write_windows_ico(source_rgba: Image.Image, sizes: tuple[int, ...], out_path: Path) -> None:
    """Write a Windows ICO matching TestIconResourceFrames: PNG for 256, BI_RGB BGRA+AND mask for <256."""
    frames: list[tuple[int, bytes]] = []
    for size in sizes:
        frame_img = source_rgba.resize((size, size), Image.Resampling.LANCZOS).convert("RGBA")
        if size == 256:
            buf = io.BytesIO()
            frame_img.save(buf, format="PNG", optimize=True)
            frames.append((size, buf.getvalue()))
            continue

        pixels = frame_img.load()
        bgra = bytearray(size * size * 4)
        stride = ((size + 31) // 32) * 4
        and_mask = bytearray(stride * size)
        header = struct.pack(
            "<IiiHHIIiiII",
            40,
            size,
            size * 2,
            1,
            32,
            0,  # BI_RGB
            size * size * 4,
            0,
            0,
            0,
            0,
        )
        for row in range(size):
            src_y = size - 1 - row  # BMP DIB rows are stored bottom-up
            for x in range(size):
                r, g, b, a = pixels[x, src_y]
                if a < 4:
                    r = g = b = a = 0
                idx = (row * size + x) * 4
                bgra[idx] = b
                bgra[idx + 1] = g
                bgra[idx + 2] = r
                bgra[idx + 3] = a
                if a == 0:
                    and_mask[row * stride + x // 8] |= 0x80 >> (x % 8)
        frames.append((size, header + bytes(bgra) + bytes(and_mask)))

    out_path.parent.mkdir(parents=True, exist_ok=True)
    header = struct.pack("<HHH", 0, 1, len(frames))
    directory = bytearray()
    offset = 6 + len(frames) * 16
    payload = bytearray()
    for size, data in frames:
        dim = 0 if size == 256 else size
        directory.extend(struct.pack("<BBBBHHII", dim, dim, 0, 0, 1, 32, len(data), offset))
        payload.extend(data)
        offset += len(data)
    out_path.write_bytes(header + bytes(directory) + bytes(payload))


def main() -> None:
    if not MASTER_SVG.is_file():
        raise FileNotFoundError(f"missing master SVG: {MASTER_SVG}")
    svg_text = MASTER_SVG.read_text(encoding="utf-8")
    bg_svg = derive_android_background_svg(svg_text)
    fg_svg = derive_android_foreground_svg(svg_text)

    with tempfile.TemporaryDirectory(prefix="keeva_icons_") as tmp:
        tmp_dir = Path(tmp)
        master_img = render_svg_text(svg_text, tmp_dir, "master")
        android_bg_img = render_svg_text(bg_svg, tmp_dir, "android_bg")
        android_fg_img = render_svg_text(fg_svg, tmp_dir, "android_fg")

        # macOS continuous squircle (824/1024, Dock shadow & specular rim)
        macos_mask = squircle_mask(size=824, power=5.0, ss=4)
        macos_icon = apply_squircle(
            master_img,
            macos_mask,
            shadow_dy=22,
            shadow_alpha=0.42,
            shadow_blur=28,
        )
        for sz in MACOS_SIZES:
            save_resized(macos_icon, MACOS_OUT_DIR / f"app_icon_{sz}.png", sz)

        # Shadow-free brand marks matching existing alpha bbox (24, 24, 232, 232) at 256px
        mark_icon = apply_squircle(master_img, squircle_mask(size=832, power=5.0, ss=4), shadow_alpha=0.0)
        mark_256 = mark_icon.resize((256, 256), Image.Resampling.LANCZOS)
        save_resized(mark_256, DESIGN_MARK_PATH, 256)
        save_resized(mark_256, APP_MARK_PATH, 256)
        save_resized(mark_icon, CHROME_BRAND_PATH, 128)

        # Android splash mark: 256px brand mark centered in 768x768 transparent canvas
        splash_canvas = Image.new("RGBA", (768, 768), (0, 0, 0, 0))
        splash_canvas.alpha_composite(mark_256, (256, 256))
        ANDROID_SPLASH_PATH.parent.mkdir(parents=True, exist_ok=True)
        splash_canvas.save(ANDROID_SPLASH_PATH, format="PNG", optimize=True)

        # Android 8+ adaptive icon layers
        for density, sz in ANDROID_ADAPTIVE_SIZES.items():
            save_resized(android_bg_img, ANDROID_RES_DIR / f"mipmap-{density}" / "ic_launcher_background.png", sz)
            save_resized(android_fg_img, ANDROID_RES_DIR / f"mipmap-{density}" / "ic_launcher_foreground.png", sz)

        # Windows multi-size .ico files
        win_app_src = apply_squircle(master_img, squircle_mask(size=920, power=5.0, ss=4), shadow_alpha=0.0)
        write_windows_ico(win_app_src, WINDOWS_APP_ICO_SIZES, WINDOWS_APP_ICO_PATH)
        win_tray_src = apply_squircle(master_img, squircle_mask(size=944, power=5.0, ss=4), shadow_alpha=0.0)
        write_windows_ico(win_tray_src, WINDOWS_TRAY_ICO_SIZES, WINDOWS_TRAY_ICO_PATH)

    print(
        f"generate_app_icons.py ok "
        f"(macOS={len(MACOS_SIZES)}, marks=3, splash=1, "
        f"android_adaptive={len(ANDROID_ADAPTIVE_SIZES) * 2}, "
        f"windows_app_ico={len(WINDOWS_APP_ICO_SIZES)}, "
        f"windows_tray_ico={len(WINDOWS_TRAY_ICO_SIZES)})"
    )


if __name__ == "__main__":
    main()
