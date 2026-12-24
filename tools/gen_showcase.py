#!/usr/bin/env python3
"""Composite real macOS & Android GPU captures into restrained studio showcase PNGs.

Usage:
    python3 -B tools/gen_showcase.py \
        --raw-dir target/showcase_raw \
        --out-dir docs/screenshots
"""
from __future__ import annotations

import argparse
from pathlib import Path
from typing import Iterable, Tuple

from PIL import Image, ImageDraw, ImageFilter, ImageFont

ROOT = Path(__file__).resolve().parents[1]
FONT_SEMIBOLD = ROOT / "app/assets/fonts/misans_latin/MiSansLatin_Semibold.ttf"
FONT_MEDIUM = ROOT / "app/assets/fonts/misans_latin/MiSansLatin_Medium.ttf"
FONT_REGULAR = ROOT / "app/assets/fonts/misans_latin/MiSansLatin_Regular.ttf"
BRAND_MARK = ROOT / "design/keeva-mark.png"


def _hex(value: str, alpha: int = 255) -> Tuple[int, int, int, int]:
    s = value.lstrip("#")
    return (int(s[0:2], 16), int(s[2:4], 16), int(s[4:6], 16), alpha)


def _font(path: Path, size: int) -> ImageFont.FreeTypeFont:
    return ImageFont.truetype(str(path), size=size)


def _rounded_mask(size: Tuple[int, int], radius: int, ss: int = 4) -> Image.Image:
    w, h = size
    mask = Image.new("L", (w * ss, h * ss), 0)
    draw = ImageDraw.Draw(mask)
    draw.rounded_rectangle((0, 0, w * ss - 1, h * ss - 1), radius=radius * ss, fill=255)
    return mask.resize((w, h), Image.Resampling.LANCZOS)


def _studio_backdrop(
    size: Tuple[int, int],
    base_hex: str,
    soft_lights: Iterable[Tuple[float, float, float, float, str, int]],
    blur_radius: int = 210,
) -> Image.Image:
    """Create a restrained Noir architectural studio backdrop (zero neon blobs)."""
    w, h = size
    sw, sh = max(1, w // 2), max(1, h // 2)
    base = Image.new("RGBA", (sw, sh), _hex(base_hex))
    overlay = Image.new("RGBA", (sw, sh), (0, 0, 0, 0))
    draw = ImageDraw.Draw(overlay)
    for cx, cy, rx, ry, color_hex, alpha in soft_lights:
        x0 = int((cx - rx) * sw)
        y0 = int((cy - ry) * sh)
        x1 = int((cx + rx) * sw)
        y1 = int((cy + ry) * sh)
        draw.ellipse((x0, y0, x1, y1), fill=_hex(color_hex, alpha))
    overlay = overlay.filter(ImageFilter.GaussianBlur(radius=blur_radius // 2))
    composed = Image.alpha_composite(base, overlay)
    return composed.resize((w, h), Image.Resampling.BICUBIC)


def _light_backdrop(size: Tuple[int, int]) -> Image.Image:
    return _studio_backdrop(
        size,
        "#eef0f4",
        [
            (0.20, 0.12, 0.55, 0.50, "#ffffff", 150),
            (0.84, 0.18, 0.44, 0.46, "#dce3ee", 110),
            (0.55, 0.92, 0.62, 0.44, "#e2e7ef", 120),
        ],
        blur_radius=230,
    )


def _dark_backdrop(size: Tuple[int, int], accent: str = "obsidian") -> Image.Image:
    if accent == "slate":
        return _studio_backdrop(
            size,
            "#0b0d12",
            [
                (0.22, 0.10, 0.50, 0.46, "#252b38", 92),
                (0.82, 0.86, 0.48, 0.42, "#1c2433", 86),
            ],
            blur_radius=230,
        )
    if accent == "mobile":
        return _studio_backdrop(
            size,
            "#0b0d12",
            [
                (0.50, 0.18, 0.46, 0.44, "#242b38", 88),
                (0.18, 0.88, 0.42, 0.40, "#1c222e", 72),
                (0.84, 0.84, 0.42, 0.40, "#162624", 68),
            ],
            blur_radius=230,
        )
    return _studio_backdrop(
        size,
        "#0a0c10",
        [
            (0.18, 0.12, 0.48, 0.46, "#242b38", 98),
            (0.84, 0.22, 0.42, 0.44, "#1b2434", 82),
            (0.68, 0.92, 0.48, 0.36, "#161b24", 72),
        ],
        blur_radius=230,
    )


def _sample_edge_color(img: Image.Image) -> Tuple[int, int, int, int]:
    rgb = img.convert("RGB")
    w = rgb.width
    samples = [rgb.getpixel((int(w * f), 2)) for f in (0.12, 0.3, 0.5, 0.7, 0.88)]
    r = sum(p[0] for p in samples) // len(samples)
    g = sum(p[1] for p in samples) // len(samples)
    b = sum(p[2] for p in samples) // len(samples)
    return (r, g, b, 255)


def _is_dark(color: Tuple[int, int, int, int]) -> bool:
    r, g, b, _ = color
    return (0.299 * r + 0.587 * g + 0.114 * b) < 128


def _frame_macos_window(
    raw: Image.Image,
    target_width: int,
    *,
    radius: int = 14,
    bar_height: int = 0,
    draw_dots: bool = True,
) -> Image.Image:
    """Wrap a real macOS window capture in a crisp hairline rounded frame."""
    scale = target_width / raw.width
    content_h = round(raw.height * scale)
    content = raw.convert("RGBA").resize((target_width, content_h), Image.Resampling.LANCZOS)

    top_color = _sample_edge_color(content)
    dark = _is_dark(top_color)
    outer_rim = (255, 255, 255, 38) if dark else (15, 23, 42, 20)
    inner_rim = (255, 255, 255, 22) if dark else (255, 255, 255, 165)

    total_h = content_h + bar_height
    window = Image.new("RGBA", (target_width, total_h), (0, 0, 0, 0))
    if bar_height > 0:
        # Solid sidebar-tinted chrome strip only when explicitly requested.
        chrome_bg = _sample_edge_color(content.crop((0, 0, max(20, target_width // 5), 6)))
        window.paste(Image.new("RGBA", (target_width, bar_height), chrome_bg), (0, 0))
    window.paste(content, (0, bar_height))

    if draw_dots and bar_height > 0:
        ss = 4
        overlay = Image.new("RGBA", (target_width * ss, bar_height * ss), (0, 0, 0, 0))
        odraw = ImageDraw.Draw(overlay)
        dot_d = max(8, round(bar_height * 0.42))
        dot_gap = max(6, round(dot_d * 0.68))
        left_pad = max(12, round(bar_height * 0.54))
        cy = bar_height * ss // 2
        r = dot_d * ss // 2
        dot_border = (0, 0, 0, 48) if dark else (0, 0, 0, 26)
        for i, dot_hex in enumerate(("#FF5F56", "#FFBD2E", "#27C93F")):
            cx = (left_pad + i * (dot_d + dot_gap)) * ss + r
            odraw.ellipse((cx - r, cy - r, cx + r, cy + r), fill=_hex(dot_hex), outline=dot_border, width=ss)
        window.alpha_composite(overlay.resize((target_width, bar_height), Image.Resampling.LANCZOS), (0, 0))

    mask = _rounded_mask((target_width, total_h), radius)
    clipped = Image.new("RGBA", (target_width, total_h), (0, 0, 0, 0))
    clipped.paste(window, (0, 0), mask)

    rim = Image.new("RGBA", (target_width * 2, total_h * 2), (0, 0, 0, 0))
    rdraw = ImageDraw.Draw(rim)
    rdraw.rounded_rectangle(
        (1, 1, target_width * 2 - 2, total_h * 2 - 2),
        radius=radius * 2,
        outline=outer_rim,
        width=2,
    )
    rdraw.rounded_rectangle(
        (3, 3, target_width * 2 - 4, total_h * 2 - 4),
        radius=max(2, radius * 2 - 2),
        outline=inner_rim,
        width=1,
    )
    clipped.alpha_composite(rim.resize((target_width, total_h), Image.Resampling.LANCZOS))
    return clipped


def _frame_android_phone(
    raw: Image.Image,
    screen_width: int,
    *,
    bezel: int = 6,
) -> Image.Image:
    """Wrap a real Android GPU capture in a sleek ultra-thin titanium bezel."""
    scale = screen_width / raw.width
    screen_h = round(raw.height * scale)
    screen = raw.convert("RGBA").resize((screen_width, screen_h), Image.Resampling.LANCZOS)

    screen_radius = max(14, round(screen_width * 0.075))
    outer_radius = screen_radius + bezel
    outer_w = screen_width + bezel * 2
    outer_h = screen_h + bezel * 2

    body = Image.new("RGBA", (outer_w, outer_h), (0, 0, 0, 0))
    bmask = _rounded_mask((outer_w, outer_h), outer_radius)
    body.paste(Image.new("RGBA", (outer_w, outer_h), (24, 27, 34, 255)), (0, 0), bmask)

    smask = _rounded_mask((screen_width, screen_h), screen_radius)
    body.paste(screen, (bezel, bezel), smask)

    # Subtle outer metallic rim and inner screen hairline.
    rim = Image.new("RGBA", (outer_w * 2, outer_h * 2), (0, 0, 0, 0))
    rdraw = ImageDraw.Draw(rim)
    rdraw.rounded_rectangle(
        (1, 1, outer_w * 2 - 2, outer_h * 2 - 2),
        radius=outer_radius * 2,
        outline=(255, 255, 255, 62),
        width=2,
    )
    rdraw.rounded_rectangle(
        (bezel * 2, bezel * 2, (outer_w - bezel) * 2 - 1, (outer_h - bezel) * 2 - 1),
        radius=screen_radius * 2,
        outline=(255, 255, 255, 24),
        width=1,
    )
    body.alpha_composite(rim.resize((outer_w, outer_h), Image.Resampling.LANCZOS))
    return body


def _paste_with_shadow(
    canvas: Image.Image,
    item: Image.Image,
    pos: Tuple[int, int],
    *,
    shadow_alpha: int = 120,
    blur: int = 32,
    offset_y: int = 18,
    contact_alpha: int = 58,
) -> None:
    pad = blur * 2 + 24
    alpha = item.getchannel("A")

    sh_layer = Image.new("RGBA", (item.width + pad * 2, item.height + pad * 2), (0, 0, 0, 0))
    sh_layer.paste(Image.new("RGBA", item.size, (4, 6, 12, shadow_alpha)), (pad, pad), alpha)
    sh_layer = sh_layer.filter(ImageFilter.GaussianBlur(radius=blur))
    canvas.alpha_composite(sh_layer, (pos[0] - pad, pos[1] - pad + offset_y))

    ct_layer = Image.new("RGBA", (item.width + pad * 2, item.height + pad * 2), (0, 0, 0, 0))
    ct_layer.paste(Image.new("RGBA", item.size, (4, 6, 12, contact_alpha)), (pad, pad), alpha)
    ct_layer = ct_layer.filter(ImageFilter.GaussianBlur(radius=max(5, blur // 4)))
    canvas.alpha_composite(ct_layer, (pos[0] - pad, pos[1] - pad + max(4, offset_y // 3)))

    canvas.alpha_composite(item, pos)


def _draw_pill_label(
    canvas: Image.Image,
    text: str,
    center_x: int,
    top_y: int,
    *,
    font: ImageFont.FreeTypeFont,
    fill: Tuple[int, int, int, int] = (255, 255, 255, 16),
    outline: Tuple[int, int, int, int] = (255, 255, 255, 34),
    text_color: Tuple[int, int, int, int] = (232, 236, 244, 240),
    dot_color: Tuple[int, int, int, int] | None = None,
    pad_x: int = 14,
    pad_y: int = 6,
) -> int:
    dummy = ImageDraw.Draw(canvas)
    bbox = dummy.textbbox((0, 0), text, font=font)
    tw = bbox[2] - bbox[0]
    th = bbox[3] - bbox[1]
    dot_space = 14 if dot_color is not None else 0
    pw = tw + pad_x * 2 + dot_space
    ph = th + pad_y * 2 + 2
    x0 = center_x - pw // 2
    y0 = top_y

    ss = 2
    pill = Image.new("RGBA", (pw * ss, ph * ss), (0, 0, 0, 0))
    pdraw = ImageDraw.Draw(pill)
    pdraw.rounded_rectangle(
        (1, 1, pw * ss - 2, ph * ss - 2),
        radius=(ph * ss) // 2,
        fill=fill,
        outline=outline,
        width=2,
    )
    if dot_color is not None:
        dr = 4 * ss
        dcx = (pad_x + 4) * ss
        dcy = (ph * ss) // 2
        pdraw.ellipse((dcx - dr, dcy - dr, dcx + dr, dcy + dr), fill=dot_color)
    canvas.alpha_composite(pill.resize((pw, ph), Image.Resampling.LANCZOS), (x0, y0))

    tx = x0 + pad_x + dot_space
    ty = y0 + (ph - th) // 2 - bbox[1]
    dummy.text((tx, ty), text, font=font, fill=text_color)
    return y0 + ph


def _draw_left_pill(
    canvas: Image.Image,
    text: str,
    x: int,
    y: int,
    *,
    font: ImageFont.FreeTypeFont,
    fill: Tuple[int, int, int, int],
    outline: Tuple[int, int, int, int],
    text_color: Tuple[int, int, int, int],
    pad_x: int = 13,
    pad_y: int = 6,
) -> int:
    dummy = ImageDraw.Draw(canvas)
    bbox = dummy.textbbox((0, 0), text, font=font)
    tw = bbox[2] - bbox[0]
    th = bbox[3] - bbox[1]
    pw = tw + pad_x * 2
    ph = th + pad_y * 2 + 2

    ss = 2
    pill = Image.new("RGBA", (pw * ss, ph * ss), (0, 0, 0, 0))
    pdraw = ImageDraw.Draw(pill)
    pdraw.rounded_rectangle(
        (1, 1, pw * ss - 2, ph * ss - 2),
        radius=(ph * ss) // 2,
        fill=fill,
        outline=outline,
        width=2,
    )
    canvas.alpha_composite(pill.resize((pw, ph), Image.Resampling.LANCZOS), (x, y))
    dummy.text((x + pad_x, y + (ph - th) // 2 - bbox[1]), text, font=font, fill=text_color)
    return x + pw


def _save_png(img: Image.Image, path: Path) -> None:
    path.parent.mkdir(parents=True, exist_ok=True)
    out = img.convert("RGB") if img.mode == "RGBA" else img
    out.save(path, format="PNG", optimize=True, compress_level=9)


def _fit_desktop_and_phone(
    desktop_raw: Image.Image,
    phone_raw: Image.Image,
    canvas_size: Tuple[int, int],
    *,
    pad_x: int = 68,
    pad_y: int = 56,
    gap: int = 24,
    bottom_reserve: int = 0,
    bar_height: int = 24,
    bezel: int = 6,
) -> Tuple[Image.Image, Image.Image]:
    """Scale desktop window and phone frame proportionally to fit cleanly."""
    cw, ch = canvas_size
    avail_w = cw - pad_x * 2 - gap
    avail_h = ch - pad_y * 2 - bottom_reserve

    # Target desktop width around 80% of available width; phone ~20%.
    d_w = round(avail_w * 0.80)
    d_h = round(desktop_raw.height * (d_w / desktop_raw.width)) + bar_height
    if d_h > avail_h:
        scale_h = (avail_h - bar_height) / desktop_raw.height
        d_w = round(desktop_raw.width * scale_h)
        d_h = avail_h

    p_screen_h = round(d_h * 0.86) - bezel * 2
    p_screen_w = round(phone_raw.width * (p_screen_h / phone_raw.height))
    max_p_w = max(140, avail_w - d_w - bezel * 2)
    if p_screen_w > max_p_w:
        p_screen_w = max_p_w

    desktop = _frame_macos_window(desktop_raw, d_w, radius=14, bar_height=bar_height)
    phone = _frame_android_phone(phone_raw, p_screen_w, bezel=bezel)
    return desktop, phone


def build_hero(raw_dir: Path, out_path: Path, *, dark: bool) -> None:
    size = (1600, 960)
    canvas = _dark_backdrop(size) if dark else _light_backdrop(size)
    desktop_name = "showcase-desktop-ocean-dark.png" if dark else "showcase-desktop-ocean-light.png"
    phone_name = "showcase-phone-reader-dark.png" if dark else "showcase-phone-reader-light.png"

    desktop, phone = _fit_desktop_and_phone(
        Image.open(raw_dir / desktop_name),
        Image.open(raw_dir / phone_name),
        size,
        pad_x=64,
        pad_y=64,
        gap=26,
        bar_height=24,
        bezel=6,
    )
    group_w = desktop.width + 26 + phone.width
    dx = (size[0] - group_w) // 2
    dy = (size[1] - desktop.height) // 2
    px = dx + desktop.width + 26
    py = dy + desktop.height - phone.height

    _paste_with_shadow(
        canvas,
        desktop,
        (dx, dy),
        shadow_alpha=155 if dark else 52,
        blur=34,
        offset_y=20,
        contact_alpha=75 if dark else 26,
    )
    _paste_with_shadow(
        canvas,
        phone,
        (px, py),
        shadow_alpha=175 if dark else 66,
        blur=30,
        offset_y=18,
        contact_alpha=85 if dark else 34,
    )
    _save_png(canvas, out_path)


def build_themes_showcase(raw_dir: Path, out_path: Path) -> None:
    size = (1600, 944)
    canvas = _dark_backdrop(size, accent="slate")
    font = _font(FONT_MEDIUM, 16)

    items = [
        ("showcase-theme-ocean-light.png", "Ocean · Light", "#60a5fa"),
        ("showcase-theme-violet-dark.png", "Violet · Dark", "#a78bfa"),
        ("showcase-theme-emerald-light.png", "Emerald · Light", "#34d399"),
        ("showcase-theme-terracotta-dark.png", "Terracotta · Dark", "#fb923c"),
        ("showcase-theme-amber-light.png", "Amber · Light", "#fbbf24"),
        ("showcase-theme-berry-dark.png", "Berry · Dark", "#fb7185"),
    ]

    cols, rows = 3, 2
    pad_x, pad_y = 54, 48
    gap_x, gap_y = 32, 30
    label_gap, label_h = 12, 32
    bar_h = 18

    raw0 = Image.open(raw_dir / items[0][0])
    max_card_w = (size[0] - pad_x * 2 - (cols - 1) * gap_x) // cols
    max_cell_h = (size[1] - pad_y * 2 - (rows - 1) * gap_y) // rows
    max_win_h = max_cell_h - label_gap - label_h
    card_w = min(max_card_w, round(raw0.width * ((max_win_h - bar_h) / raw0.height)))

    sample_win = _frame_macos_window(raw0, card_w, radius=11, bar_height=bar_h)
    cell_h = sample_win.height + label_gap + label_h
    total_w = cols * card_w + (cols - 1) * gap_x
    total_h = rows * cell_h + (rows - 1) * gap_y
    start_x = (size[0] - total_w) // 2
    start_y = (size[1] - total_h) // 2

    for idx, (fname, label, dot_hex) in enumerate(items):
        row, col = divmod(idx, cols)
        win = _frame_macos_window(Image.open(raw_dir / fname), card_w, radius=11, bar_height=bar_h)
        x = start_x + col * (card_w + gap_x)
        y = start_y + row * (cell_h + gap_y)
        _paste_with_shadow(canvas, win, (x, y), shadow_alpha=140, blur=22, offset_y=12, contact_alpha=68)
        _draw_pill_label(
            canvas,
            label,
            x + card_w // 2,
            y + win.height + label_gap,
            font=font,
            dot_color=_hex(dot_hex, 255),
        )
    _save_png(canvas, out_path)


def build_totp_showcase(raw_dir: Path, out_path: Path) -> None:
    size = (1600, 944)
    canvas = _dark_backdrop(size, accent="slate")
    font = _font(FONT_MEDIUM, 16)

    desktop, phone = _fit_desktop_and_phone(
        Image.open(raw_dir / "showcase-totp-desktop-dark.png"),
        Image.open(raw_dir / "showcase-totp-phone-light.png"),
        size,
        pad_x=64,
        pad_y=56,
        gap=26,
        bottom_reserve=52,
        bar_height=24,
        bezel=6,
    )
    label_gap = 18
    label_h = 34
    group_w = desktop.width + 26 + phone.width
    dx = (size[0] - group_w) // 2
    dy = (size[1] - (desktop.height + label_gap + label_h)) // 2
    px = dx + desktop.width + 26
    py = dy + desktop.height - phone.height
    label_y = dy + desktop.height + label_gap

    _paste_with_shadow(canvas, desktop, (dx, dy), shadow_alpha=155, blur=34, offset_y=20, contact_alpha=75)
    _paste_with_shadow(canvas, phone, (px, py), shadow_alpha=175, blur=30, offset_y=18, contact_alpha=85)
    _draw_pill_label(
        canvas,
        "Dedicated TOTP View · Live Batch Codes",
        dx + desktop.width // 2,
        label_y,
        font=font,
        dot_color=_hex("#60a5fa", 255),
    )
    _draw_pill_label(
        canvas,
        "Mobile Authenticator",
        px + phone.width // 2,
        label_y,
        font=font,
        dot_color=_hex("#34d399", 255),
    )
    _save_png(canvas, out_path)


def build_features_workflow(raw_dir: Path, out_path: Path) -> None:
    size = (1600, 688)
    canvas = _dark_backdrop(size, accent="slate")
    font = _font(FONT_MEDIUM, 16)

    items = [
        ("showcase-unlock-dark.png", "Quick Unlock & Keyfiles", "#60a5fa"),
        ("showcase-remote-light.png", "Remote Vault Browser", "#34d399"),
        ("showcase-generator-dark.png", "Password Generator", "#a78bfa"),
    ]

    pad_x, pad_y = 52, 58
    gap_x = 30
    label_gap, label_h = 20, 34
    bar_h = 20

    raw0 = Image.open(raw_dir / items[0][0])
    max_card_w = (size[0] - pad_x * 2 - 2 * gap_x) // 3
    max_win_h = size[1] - pad_y * 2 - label_gap - label_h
    card_w = min(max_card_w, round(raw0.width * ((max_win_h - bar_h) / raw0.height)))

    sample_win = _frame_macos_window(raw0, card_w, radius=12, bar_height=bar_h)
    total_w = 3 * card_w + 2 * gap_x
    total_h = sample_win.height + label_gap + label_h
    start_x = (size[0] - total_w) // 2
    start_y = (size[1] - total_h) // 2

    for idx, (fname, label, dot_hex) in enumerate(items):
        win = _frame_macos_window(Image.open(raw_dir / fname), card_w, radius=12, bar_height=bar_h)
        x = start_x + idx * (card_w + gap_x)
        y = start_y
        _paste_with_shadow(canvas, win, (x, y), shadow_alpha=150, blur=24, offset_y=14, contact_alpha=72)
        _draw_pill_label(
            canvas,
            label,
            x + card_w // 2,
            y + win.height + label_gap,
            font=font,
            dot_color=_hex(dot_hex, 255),
        )
    _save_png(canvas, out_path)


def build_mobile_showcase(raw_dir: Path, out_path: Path) -> None:
    size = (1600, 832)
    canvas = _dark_backdrop(size, accent="mobile")
    font = _font(FONT_MEDIUM, 16)

    raw_left = Image.open(raw_dir / "showcase-phone-unlock-light.png")
    raw_center = Image.open(raw_dir / "showcase-phone-reader-dark.png")
    raw_right = Image.open(raw_dir / "showcase-phone-list-light.png")

    center_h = 640
    side_h = 576
    left = _frame_android_phone(raw_left, round(raw_left.width * (side_h / raw_left.height)), bezel=6)
    center = _frame_android_phone(raw_center, round(raw_center.width * (center_h / raw_center.height)), bezel=6)
    right = _frame_android_phone(raw_right, round(raw_right.width * (side_h / raw_right.height)), bezel=6)

    gap = 92
    total_w = left.width + center.width + right.width + gap * 2
    start_x = (size[0] - total_w) // 2
    center_y = 66
    side_y = center_y + (center.height - left.height) // 2 + 12
    label_y = center_y + center.height + 26

    positions = [
        (left, start_x, side_y, "Biometric Unlock", "#60a5fa"),
        (right, start_x + left.width + gap + center.width + gap, side_y, "Emerald · Light", "#34d399"),
        (center, start_x + left.width + gap, center_y, "TOTP & Passkeys", "#7cb2ff"),
    ]
    for phone, x, y, label, dot_hex in positions:
        is_center = phone is center
        _paste_with_shadow(
            canvas,
            phone,
            (x, y),
            shadow_alpha=175 if is_center else 135,
            blur=32 if is_center else 26,
            offset_y=20 if is_center else 14,
            contact_alpha=88 if is_center else 64,
        )
        _draw_pill_label(
            canvas,
            label,
            x + phone.width // 2,
            label_y,
            font=font,
            dot_color=_hex(dot_hex, 255),
        )
    _save_png(canvas, out_path)


def build_social_preview(raw_dir: Path, out_path: Path) -> None:
    size = (1280, 640)
    canvas = _dark_backdrop(size, accent="obsidian")

    left_x = 68
    mark_size = 74
    mark = Image.open(BRAND_MARK).convert("RGBA").resize((mark_size, mark_size), Image.Resampling.LANCZOS)
    canvas.alpha_composite(mark, (left_x, 134))

    draw = ImageDraw.Draw(canvas)
    title_font = _font(FONT_SEMIBOLD, 72)
    subtitle_font = _font(FONT_REGULAR, 24)
    badge_font = _font(FONT_MEDIUM, 16)
    platform_font = _font(FONT_MEDIUM, 14)

    draw.text((left_x, 228), "Keeva", font=title_font, fill=(242, 244, 248, 255))
    draw.text((left_x, 318), "Local-first KeePass KDBX 4.0 / 4.1", font=subtitle_font, fill=(176, 185, 200, 240))
    draw.text((left_x, 352), "Password Manager", font=subtitle_font, fill=(176, 185, 200, 240))

    bx = left_x
    for label in ("Local-first", "Offline Cache", "Liquid Glass"):
        bx = _draw_left_pill(
            canvas,
            label,
            bx,
            412,
            font=badge_font,
            fill=(255, 255, 255, 20),
            outline=(255, 255, 255, 52),
            text_color=(232, 236, 244, 245),
        ) + 10

    bx = left_x
    for label in ("macOS", "Windows", "Linux", "Android", "Chrome"):
        bx = _draw_left_pill(
            canvas,
            label,
            bx,
            456,
            font=platform_font,
            fill=(255, 255, 255, 10),
            outline=(255, 255, 255, 34),
            text_color=(188, 196, 210, 235),
        ) + 7

    desktop = _frame_macos_window(
        Image.open(raw_dir / "showcase-desktop-ocean-dark.png"),
        580,
        radius=12,
        bar_height=18,
    )
    phone_raw = Image.open(raw_dir / "showcase-phone-reader-dark.png")
    phone = _frame_android_phone(phone_raw, round(phone_raw.width * (348 / phone_raw.height)), bezel=5)
    _paste_with_shadow(canvas, desktop, (504, 134), shadow_alpha=165, blur=28, offset_y=16, contact_alpha=82)
    _paste_with_shadow(canvas, phone, (1054, 160), shadow_alpha=180, blur=26, offset_y=14, contact_alpha=88)
    _save_png(canvas, out_path)


def main() -> None:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--raw-dir", type=Path, default=ROOT / "target/showcase_raw")
    parser.add_argument("--out-dir", type=Path, default=ROOT / "docs/screenshots")
    args = parser.parse_args()

    raw_dir = args.raw_dir.resolve()
    out_dir = args.out_dir.resolve()
    out_dir.mkdir(parents=True, exist_ok=True)

    build_hero(raw_dir, out_dir / "hero-light.png", dark=False)
    build_hero(raw_dir, out_dir / "hero-dark.png", dark=True)
    build_themes_showcase(raw_dir, out_dir / "themes-showcase.png")
    build_totp_showcase(raw_dir, out_dir / "totp-showcase.png")
    build_features_workflow(raw_dir, out_dir / "features-workflow.png")
    build_mobile_showcase(raw_dir, out_dir / "mobile-showcase.png")
    build_social_preview(raw_dir, out_dir / "social-preview.png")

    for name in (
        "hero-light.png",
        "hero-dark.png",
        "themes-showcase.png",
        "totp-showcase.png",
        "features-workflow.png",
        "mobile-showcase.png",
        "social-preview.png",
    ):
        p = out_dir / name
        im = Image.open(p)
        print(f"generated {p.relative_to(ROOT)} ({im.width}x{im.height}, {p.stat().st_size // 1024} KB)")


if __name__ == "__main__":
    main()
