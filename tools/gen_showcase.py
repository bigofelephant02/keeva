#!/usr/bin/env python3
"""Composite raw 2x Flutter showcase captures into promotional PNG assets.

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


def _make_ambient_backdrop(
    size: Tuple[int, int],
    base_hex: str,
    orbs: Iterable[Tuple[float, float, float, float, str, int]],
    blur_radius: int = 160,
) -> Image.Image:
    """Create a smooth multi-orb Liquid Glass ambient backdrop."""
    w, h = size
    # Render orbs at half resolution for fast, ultra-smooth Gaussian blur.
    sw, sh = max(1, w // 2), max(1, h // 2)
    base = Image.new("RGBA", (sw, sh), _hex(base_hex))
    overlay = Image.new("RGBA", (sw, sh), (0, 0, 0, 0))
    draw = ImageDraw.Draw(overlay)
    for cx, cy, rx, ry, color_hex, alpha in orbs:
        x0 = int((cx - rx) * sw)
        y0 = int((cy - ry) * sh)
        x1 = int((cx + rx) * sw)
        y1 = int((cy + ry) * sh)
        draw.ellipse((x0, y0, x1, y1), fill=_hex(color_hex, alpha))
    overlay = overlay.filter(ImageFilter.GaussianBlur(radius=blur_radius // 2))
    composed = Image.alpha_composite(base, overlay)
    return composed.resize((w, h), Image.Resampling.BICUBIC)


def _light_backdrop(size: Tuple[int, int]) -> Image.Image:
    return _make_ambient_backdrop(
        size,
        "#e6eef9",
        [
            (0.14, 0.16, 0.42, 0.48, "#7aa8f8", 92),
            (0.86, 0.18, 0.36, 0.44, "#f4a3bd", 72),
            (0.74, 0.86, 0.40, 0.42, "#7bd8cf", 78),
            (0.18, 0.88, 0.34, 0.36, "#f8c98a", 60),
        ],
        blur_radius=170,
    )


def _dark_backdrop(size: Tuple[int, int], accent: str = "ocean") -> Image.Image:
    if accent == "slate":
        return _make_ambient_backdrop(
            size,
            "#090e1a",
            [
                (0.12, 0.14, 0.36, 0.48, "#1f53d6", 110),
                (0.52, 0.85, 0.42, 0.42, "#0c7c8c", 85),
                (0.90, 0.22, 0.34, 0.46, "#46319c", 95),
            ],
            blur_radius=180,
        )
    if accent == "mobile":
        return _make_ambient_backdrop(
            size,
            "#080d18",
            [
                (0.15, 0.20, 0.32, 0.46, "#1b4fd6", 120),
                (0.50, 0.52, 0.36, 0.48, "#0d7490", 95),
                (0.86, 0.26, 0.30, 0.44, "#059669", 90),
                (0.70, 0.88, 0.32, 0.36, "#3b2d99", 80),
            ],
            blur_radius=180,
        )
    return _make_ambient_backdrop(
        size,
        "#080c15",
        [
            (0.16, 0.16, 0.38, 0.48, "#1a4fd6", 132),
            (0.84, 0.16, 0.34, 0.46, "#3b2d99", 108),
            (0.72, 0.88, 0.42, 0.40, "#0b7a8c", 98),
            (0.18, 0.86, 0.30, 0.34, "#163d82", 90),
        ],
        blur_radius=180,
    )


def _sample_edge_color(img: Image.Image) -> Tuple[int, int, int, int]:
    """Sample a smooth average color across the top edge of a screenshot."""
    rgb = img.convert("RGB")
    w = rgb.width
    samples = [rgb.getpixel((int(w * f), 1)) for f in (0.12, 0.3, 0.5, 0.7, 0.88)]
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
    radius: int = 18,
    bar_height: int = 34,
) -> Image.Image:
    """Wrap a screenshot in a seamless macOS Liquid Glass window frame."""
    scale = target_width / raw.width
    content_h = round(raw.height * scale)
    content = raw.convert("RGBA").resize((target_width, content_h), Image.Resampling.LANCZOS)

    top_color = _sample_edge_color(content)
    dark = _is_dark(top_color)
    # Mirror/extend the top 4px strip upward so sidebar panes and modal scrims
    # continue seamlessly into the title bar with no harsh horizontal seam.
    strip_h = min(4, content_h)
    top_strip = content.crop((0, 0, target_width, strip_h)).resize(
        (target_width, bar_height), Image.Resampling.BICUBIC
    )
    bar_bg = top_strip.filter(ImageFilter.GaussianBlur(radius=1.2))
    if dark:
        hairline = (255, 255, 255, 18)
        outer_rim = (255, 255, 255, 42)
        dot_border = (0, 0, 0, 48)
    else:
        hairline = (15, 23, 42, 14)
        outer_rim = (255, 255, 255, 195)
        dot_border = (0, 0, 0, 26)

    total_h = bar_height + content_h
    window = Image.new("RGBA", (target_width, total_h), (0, 0, 0, 0))
    window.paste(bar_bg, (0, 0))
    window.paste(content, (0, bar_height))

    # Draw subtle hairline + macOS traffic lights via 4x supersampled overlay.
    ss = 4
    chrome = Image.new("RGBA", (target_width * ss, bar_height * ss), (0, 0, 0, 0))
    cdraw = ImageDraw.Draw(chrome)
    cdraw.rectangle(
        (0, (bar_height - 1) * ss, target_width * ss, bar_height * ss),
        fill=hairline,
    )
    dot_d = max(9, round(bar_height * 0.36))
    dot_gap = max(7, round(dot_d * 0.68))
    left_pad = max(14, round(bar_height * 0.52))
    cy = bar_height * ss // 2
    r = dot_d * ss // 2
    for i, dot_hex in enumerate(("#FF5F56", "#FFBD2E", "#27C93F")):
        cx = (left_pad + i * (dot_d + dot_gap)) * ss + r
        cdraw.ellipse((cx - r, cy - r, cx + r, cy + r), fill=_hex(dot_hex), outline=dot_border, width=ss)
    chrome_sm = chrome.resize((target_width, bar_height), Image.Resampling.LANCZOS)
    window.alpha_composite(chrome_sm, (0, 0))

    # Apply rounded clipping mask.
    mask = _rounded_mask((target_width, total_h), radius)
    clipped = Image.new("RGBA", (target_width, total_h), (0, 0, 0, 0))
    clipped.paste(window, (0, 0), mask)

    # Crisp 1px inner specular rim highlight.
    rim_layer = Image.new("RGBA", (target_width * 2, total_h * 2), (0, 0, 0, 0))
    rdraw = ImageDraw.Draw(rim_layer)
    rdraw.rounded_rectangle(
        (1, 1, target_width * 2 - 2, total_h * 2 - 2),
        radius=radius * 2,
        outline=outer_rim,
        width=2,
    )
    clipped.alpha_composite(rim_layer.resize((target_width, total_h), Image.Resampling.LANCZOS))
    return clipped


def _frame_android_phone(
    raw: Image.Image,
    screen_width: int,
    *,
    bezel: int = 11,
    dark_body: bool = True,
) -> Image.Image:
    """Wrap a mobile screenshot in a floating Android bezel frame."""
    scale = screen_width / raw.width
    content_h = round(raw.height * scale)
    content = raw.convert("RGBA").resize((screen_width, content_h), Image.Resampling.LANCZOS)

    top_color = _sample_edge_color(content)
    dark_screen = _is_dark(top_color)
    bottom_sample = content.convert("RGB").getpixel((screen_width // 2, content_h - 3))
    bottom_color = (*bottom_sample, 255)

    status_h = max(20, round(screen_width * 0.088))
    gesture_h = max(14, round(screen_width * 0.056))
    screen_h = status_h + content_h + gesture_h

    screen = Image.new("RGBA", (screen_width, screen_h), top_color)
    screen.paste(content, (0, status_h))
    # Fill gesture strip smoothly with bottom edge color.
    screen.paste(Image.new("RGBA", (screen_width, gesture_h), bottom_color), (0, status_h + content_h))

    # Draw subtle camera punch-hole & bottom gesture pill (4x supersampled).
    ss = 4
    details = Image.new("RGBA", (screen_width * ss, screen_h * ss), (0, 0, 0, 0))
    ddraw = ImageDraw.Draw(details)
    cam_r = max(3, round(status_h * 0.19)) * ss
    cam_cx = screen_width * ss // 2
    cam_cy = status_h * ss // 2
    ddraw.ellipse(
        (cam_cx - cam_r, cam_cy - cam_r, cam_cx + cam_r, cam_cy + cam_r),
        fill=(14, 16, 22, 240),
        outline=(55, 65, 85, 180) if dark_screen else (30, 41, 59, 60),
        width=ss,
    )
    # Home gesture indicator bar.
    pill_w = round(screen_width * 0.34) * ss
    pill_h = max(2, round(gesture_h * 0.22)) * ss
    px0 = (screen_width * ss - pill_w) // 2
    py0 = (screen_h - gesture_h) * ss + (gesture_h * ss - pill_h) // 2
    pill_color = (255, 255, 255, 115) if dark_screen else (15, 23, 42, 85)
    ddraw.rounded_rectangle(
        (px0, py0, px0 + pill_w, py0 + pill_h),
        radius=pill_h // 2,
        fill=pill_color,
    )
    screen.alpha_composite(details.resize((screen_width, screen_h), Image.Resampling.LANCZOS))

    screen_radius = max(18, round(screen_width * 0.105))
    outer_radius = screen_radius + bezel
    outer_w = screen_width + bezel * 2
    outer_h = screen_h + bezel * 2

    body_fill = (18, 22, 30, 255) if dark_body else (28, 34, 46, 255)
    rim_outer = (255, 255, 255, 76)
    rim_inner = (255, 255, 255, 28)

    body = Image.new("RGBA", (outer_w, outer_h), (0, 0, 0, 0))
    bmask = _rounded_mask((outer_w, outer_h), outer_radius)
    body.paste(Image.new("RGBA", (outer_w, outer_h), body_fill), (0, 0), bmask)

    smask = _rounded_mask((screen_width, screen_h), screen_radius)
    body.paste(screen, (bezel, bezel), smask)

    rim = Image.new("RGBA", (outer_w * 2, outer_h * 2), (0, 0, 0, 0))
    rdraw = ImageDraw.Draw(rim)
    rdraw.rounded_rectangle(
        (1, 1, outer_w * 2 - 2, outer_h * 2 - 2),
        radius=outer_radius * 2,
        outline=rim_outer,
        width=3,
    )
    rdraw.rounded_rectangle(
        (bezel * 2 - 1, bezel * 2 - 1, (outer_w - bezel) * 2 + 1, (outer_h - bezel) * 2 + 1),
        radius=screen_radius * 2,
        outline=rim_inner,
        width=2,
    )
    body.alpha_composite(rim.resize((outer_w, outer_h), Image.Resampling.LANCZOS))
    return body


def _paste_with_shadow(
    canvas: Image.Image,
    item: Image.Image,
    pos: Tuple[int, int],
    *,
    shadow_alpha: int = 135,
    blur: int = 36,
    offset_y: int = 20,
    contact_alpha: int = 70,
) -> None:
    """Composite an RGBA frame onto canvas with layered ambient + contact shadow."""
    pad = blur * 2 + 24
    alpha = item.getchannel("A")

    # Ambient drop shadow.
    sh_layer = Image.new("RGBA", (item.width + pad * 2, item.height + pad * 2), (0, 0, 0, 0))
    solid = Image.new("RGBA", item.size, (4, 10, 24, shadow_alpha))
    sh_layer.paste(solid, (pad, pad), alpha)
    sh_layer = sh_layer.filter(ImageFilter.GaussianBlur(radius=blur))
    canvas.alpha_composite(sh_layer, (pos[0] - pad, pos[1] - pad + offset_y))

    # Tighter contact shadow.
    ct_layer = Image.new("RGBA", (item.width + pad * 2, item.height + pad * 2), (0, 0, 0, 0))
    ct_solid = Image.new("RGBA", item.size, (4, 10, 24, contact_alpha))
    ct_layer.paste(ct_solid, (pad, pad), alpha)
    ct_layer = ct_layer.filter(ImageFilter.GaussianBlur(radius=max(6, blur // 4)))
    canvas.alpha_composite(ct_layer, (pos[0] - pad, pos[1] - pad + max(4, offset_y // 3)))

    canvas.alpha_composite(item, pos)


def _draw_pill_label(
    canvas: Image.Image,
    text: str,
    center_x: int,
    top_y: int,
    *,
    font: ImageFont.FreeTypeFont,
    fill: Tuple[int, int, int, int] = (255, 255, 255, 24),
    outline: Tuple[int, int, int, int] = (255, 255, 255, 48),
    text_color: Tuple[int, int, int, int] = (238, 244, 255, 245),
    dot_color: Tuple[int, int, int, int] | None = None,
    pad_x: int = 18,
    pad_y: int = 8,
) -> int:
    """Draw a frosted glass pill centered at (center_x, top_y). Returns pill bottom y."""
    dummy = ImageDraw.Draw(canvas)
    bbox = dummy.textbbox((0, 0), text, font=font)
    tw = bbox[2] - bbox[0]
    th = bbox[3] - bbox[1]
    dot_space = 16 if dot_color is not None else 0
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
        dr = 5 * ss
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
    """Draw a left-aligned badge pill and return its right edge x."""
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
    # Save RGB when fully opaque to reduce PNG size without quality loss.
    out = img.convert("RGB") if img.mode == "RGBA" else img
    out.save(path, format="PNG", optimize=True, compress_level=9)


def build_hero(raw_dir: Path, out_path: Path, *, dark: bool) -> None:
    size = (1600, 960)
    canvas = _dark_backdrop(size) if dark else _light_backdrop(size)
    desktop_name = "showcase-desktop-ocean-dark.png" if dark else "showcase-desktop-ocean-light.png"
    phone_name = "showcase-phone-reader-dark.png" if dark else "showcase-phone-reader-light.png"

    desktop = _frame_macos_window(Image.open(raw_dir / desktop_name), 1200, radius=16, bar_height=28)
    phone = _frame_android_phone(Image.open(raw_dir / phone_name), 254, bezel=9)

    gap = 22
    group_w = desktop.width + gap + phone.width
    dx = (size[0] - group_w) // 2
    dy = (size[1] - desktop.height) // 2 - 4
    px = dx + desktop.width + gap
    py = dy + desktop.height - phone.height + 8

    _paste_with_shadow(
        canvas,
        desktop,
        (dx, dy),
        shadow_alpha=165 if dark else 66,
        blur=34,
        offset_y=20,
        contact_alpha=85 if dark else 34,
    )
    _paste_with_shadow(
        canvas,
        phone,
        (px, py),
        shadow_alpha=190 if dark else 88,
        blur=30,
        offset_y=18,
        contact_alpha=95 if dark else 42,
    )
    _save_png(canvas, out_path)


def build_themes_showcase(raw_dir: Path, out_path: Path) -> None:
    size = (1600, 944)
    canvas = _dark_backdrop(size, accent="slate")
    font = _font(FONT_MEDIUM, 16)

    items = [
        ("showcase-theme-ocean-light.png", "Ocean · Light", "#3b82f6"),
        ("showcase-theme-violet-dark.png", "Violet · Dark", "#a78bfa"),
        ("showcase-theme-emerald-light.png", "Emerald · Light", "#10b981"),
        ("showcase-theme-terracotta-dark.png", "Terracotta · Dark", "#f97316"),
        ("showcase-theme-amber-light.png", "Amber · Light", "#f59e0b"),
        ("showcase-theme-berry-dark.png", "Berry · Dark", "#f43f5e"),
    ]

    cols, rows = 3, 2
    card_w = 470
    gap_x = 36
    gap_y = 38
    label_gap = 14
    label_h = 34

    sample_win = _frame_macos_window(Image.open(raw_dir / items[0][0]), card_w, radius=12, bar_height=22)
    cell_h = sample_win.height + label_gap + label_h
    total_w = cols * card_w + (cols - 1) * gap_x
    total_h = rows * cell_h + (rows - 1) * gap_y
    start_x = (size[0] - total_w) // 2
    start_y = (size[1] - total_h) // 2 - 4

    for idx, (fname, label, dot_hex) in enumerate(items):
        row = idx // cols
        col = idx % cols
        win = _frame_macos_window(Image.open(raw_dir / fname), card_w, radius=12, bar_height=22)
        x = start_x + col * (card_w + gap_x)
        y = start_y + row * (cell_h + gap_y)
        _paste_with_shadow(canvas, win, (x, y), shadow_alpha=145, blur=22, offset_y=12, contact_alpha=72)
        _draw_pill_label(
            canvas,
            label,
            x + card_w // 2,
            y + win.height + label_gap,
            font=font,
            dot_color=_hex(dot_hex, 255),
            fill=(255, 255, 255, 20),
            outline=(255, 255, 255, 42),
            pad_x=14,
            pad_y=6,
        )
    _save_png(canvas, out_path)


def build_features_workflow(raw_dir: Path, out_path: Path) -> None:
    size = (1600, 688)
    canvas = _dark_backdrop(size, accent="slate")
    font = _font(FONT_MEDIUM, 17)

    items = [
        ("showcase-unlock-dark.png", "Quick Unlock & Keyfiles", "#60a5fa"),
        ("showcase-remote-light.png", "Remote Vault Browser", "#34d399"),
        ("showcase-generator-dark.png", "Password Generator", "#a78bfa"),
    ]

    card_w = 475
    gap_x = 34
    label_gap = 22
    label_h = 36

    sample_win = _frame_macos_window(Image.open(raw_dir / items[0][0]), card_w, radius=14, bar_height=24)
    total_w = 3 * card_w + 2 * gap_x
    total_h = sample_win.height + label_gap + label_h
    start_x = (size[0] - total_w) // 2
    start_y = (size[1] - total_h) // 2 - 4

    for idx, (fname, label, dot_hex) in enumerate(items):
        win = _frame_macos_window(Image.open(raw_dir / fname), card_w, radius=14, bar_height=24)
        x = start_x + idx * (card_w + gap_x)
        y = start_y
        _paste_with_shadow(canvas, win, (x, y), shadow_alpha=155, blur=24, offset_y=14, contact_alpha=78)
        _draw_pill_label(
            canvas,
            label,
            x + card_w // 2,
            y + win.height + label_gap,
            font=font,
            dot_color=_hex(dot_hex, 255),
            fill=(255, 255, 255, 20),
            outline=(255, 255, 255, 44),
            pad_x=15,
            pad_y=7,
        )
    _save_png(canvas, out_path)


def build_mobile_showcase(raw_dir: Path, out_path: Path) -> None:
    size = (1600, 832)
    canvas = _dark_backdrop(size, accent="mobile")
    font = _font(FONT_MEDIUM, 16)

    left = _frame_android_phone(Image.open(raw_dir / "showcase-phone-unlock-light.png"), 252, bezel=9)
    center = _frame_android_phone(Image.open(raw_dir / "showcase-phone-reader-dark.png"), 284, bezel=10)
    right = _frame_android_phone(Image.open(raw_dir / "showcase-phone-list-light.png"), 252, bezel=9)

    gap = 102
    total_w = left.width + center.width + right.width + gap * 2
    start_x = (size[0] - total_w) // 2
    center_y = 60
    side_y = 118

    label_y = center_y + center.height + 24
    positions = [
        (left, start_x, side_y, "Biometric Unlock", "#60a5fa"),
        (right, start_x + left.width + gap + center.width + gap, side_y, "Emerald · Light", "#34d399"),
        (center, start_x + left.width + gap, center_y, "TOTP & Passkeys", "#7cb2ff"),
    ]
    # Draw side phones first, center hero on top, with labels on one baseline.
    for phone, x, y, label, dot_hex in positions:
        is_center = phone is center
        _paste_with_shadow(
            canvas,
            phone,
            (x, y),
            shadow_alpha=185 if is_center else 140,
            blur=34 if is_center else 26,
            offset_y=20 if is_center else 14,
            contact_alpha=92 if is_center else 68,
        )
        _draw_pill_label(
            canvas,
            label,
            x + phone.width // 2,
            label_y,
            font=font,
            dot_color=_hex(dot_hex, 255),
            fill=(255, 255, 255, 20),
            outline=(255, 255, 255, 42),
            pad_x=15,
            pad_y=6,
        )
    _save_png(canvas, out_path)


def build_totp_showcase(raw_dir: Path, out_path: Path) -> None:
    size = (1600, 944)
    canvas = _dark_backdrop(size, accent="slate")
    font = _font(FONT_MEDIUM, 16)

    desktop = _frame_macos_window(
        Image.open(raw_dir / "showcase-totp-desktop-dark.png"),
        1168,
        radius=16,
        bar_height=28,
    )
    phone = _frame_android_phone(
        Image.open(raw_dir / "showcase-totp-phone-light.png"),
        246,
        bezel=9,
    )

    gap = 28
    label_gap = 20
    label_h = 34
    group_w = desktop.width + gap + phone.width
    dx = (size[0] - group_w) // 2
    dy = (size[1] - (desktop.height + label_gap + label_h)) // 2 - 4
    px = dx + desktop.width + gap
    py = dy + desktop.height - phone.height + 6
    label_y = dy + desktop.height + label_gap

    _paste_with_shadow(
        canvas,
        desktop,
        (dx, dy),
        shadow_alpha=165,
        blur=34,
        offset_y=20,
        contact_alpha=85,
    )
    _paste_with_shadow(
        canvas,
        phone,
        (px, py),
        shadow_alpha=190,
        blur=30,
        offset_y=18,
        contact_alpha=95,
    )
    _draw_pill_label(
        canvas,
        "Dedicated TOTP View · Live Batch Codes",
        dx + desktop.width // 2,
        label_y,
        font=font,
        dot_color=_hex("#60a5fa", 255),
        fill=(255, 255, 255, 20),
        outline=(255, 255, 255, 42),
        pad_x=15,
        pad_y=6,
    )
    _draw_pill_label(
        canvas,
        "Mobile Authenticator",
        px + phone.width // 2,
        label_y,
        font=font,
        dot_color=_hex("#34d399", 255),
        fill=(255, 255, 255, 20),
        outline=(255, 255, 255, 42),
        pad_x=15,
        pad_y=6,
    )
    _save_png(canvas, out_path)


def build_social_preview(raw_dir: Path, out_path: Path) -> None:
    size = (1280, 640)
    canvas = _dark_backdrop(size, accent="ocean")

    # Left brand column.
    left_x = 68
    mark_size = 76
    mark = Image.open(BRAND_MARK).convert("RGBA").resize((mark_size, mark_size), Image.Resampling.LANCZOS)
    glow = Image.new("RGBA", (mark_size + 64, mark_size + 64), (0, 0, 0, 0))
    gdraw = ImageDraw.Draw(glow)
    gdraw.ellipse((16, 16, mark_size + 48, mark_size + 48), fill=_hex("#dbe4f3", 64))
    glow = glow.filter(ImageFilter.GaussianBlur(radius=22))
    canvas.alpha_composite(glow, (left_x - 32, 128 - 32))
    canvas.alpha_composite(mark, (left_x, 128))

    draw = ImageDraw.Draw(canvas)
    title_font = _font(FONT_SEMIBOLD, 72)
    subtitle_font = _font(FONT_REGULAR, 24)
    badge_font = _font(FONT_MEDIUM, 16)
    platform_font = _font(FONT_MEDIUM, 14)

    draw.text((left_x, 224), "Keeva", font=title_font, fill=(241, 246, 255, 255))
    draw.text(
        (left_x, 314),
        "Local-first KeePass KDBX 4.0 / 4.1",
        font=subtitle_font,
        fill=(186, 206, 238, 240),
    )
    draw.text(
        (left_x, 348),
        "Password Manager",
        font=subtitle_font,
        fill=(186, 206, 238, 240),
    )

    # Row 1: product badges
    bx = left_x
    for label in ("Local-first", "Offline Cache", "Liquid Glass"):
        bx = _draw_left_pill(
            canvas,
            label,
            bx,
            408,
            font=badge_font,
            fill=(59, 130, 246, 48),
            outline=(124, 178, 255, 110),
            text_color=(220, 236, 255, 250),
        ) + 10

    # Row 2: platform badges
    bx = left_x
    for label in ("macOS", "Windows", "Linux", "Android", "Chrome"):
        bx = _draw_left_pill(
            canvas,
            label,
            bx,
            452,
            font=platform_font,
            fill=(255, 255, 255, 18),
            outline=(255, 255, 255, 52),
            text_color=(214, 226, 246, 240),
        ) + 7

    # Right side: framed dark desktop workspace + matching dark mobile phone,
    # both cleanly inside the 1280x640 canvas with no mid-text overlap.
    desktop = _frame_macos_window(
        Image.open(raw_dir / "showcase-desktop-ocean-dark.png"),
        590,
        radius=14,
        bar_height=20,
    )
    phone = _frame_android_phone(
        Image.open(raw_dir / "showcase-phone-reader-dark.png"),
        162,
        bezel=7,
    )
    _paste_with_shadow(canvas, desktop, (496, 120), shadow_alpha=180, blur=28, offset_y=16, contact_alpha=88)
    _paste_with_shadow(canvas, phone, (1054, 152), shadow_alpha=190, blur=26, offset_y=14, contact_alpha=90)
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
