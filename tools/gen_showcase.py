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
    draw_dots: bool = True,
) -> Image.Image:
    """Wrap a real macOS immersive-titlebar capture with overlaid traffic lights."""
    scale = target_width / raw.width
    content_h = round(raw.height * scale)
    window = raw.convert("RGBA").resize((target_width, content_h), Image.Resampling.LANCZOS)

    top_color = _sample_edge_color(window)
    dark = _is_dark(top_color)
    outer_rim = (255, 255, 255, 38) if dark else (15, 23, 42, 20)
    inner_rim = (255, 255, 255, 22) if dark else (255, 255, 255, 165)

    if draw_dots:
        # Real macOS controlRects probed from WindowChromeMetrics (logical 1240x760 space).
        ss = 4
        overlay = Image.new("RGBA", (target_width * ss, content_h * ss), (0, 0, 0, 0))
        odraw = ImageDraw.Draw(overlay)
        dot_border = (0, 0, 0, 48) if dark else (0, 0, 0, 26)
        dot_rects = ((9.0, 9.0, 14.0, 14.0), (32.0, 9.0, 14.0, 14.0), (55.0, 9.0, 14.0, 14.0))
        stroke_w = max(1, round(ss * 0.65 * max(0.7, scale)))
        for (lx, ly, lw, lh), dot_hex in zip(dot_rects, ("#FF5F56", "#FFBD2E", "#27C93F")):
            x0 = round(lx * scale * ss)
            y0 = round(ly * scale * ss)
            x1 = round((lx + lw) * scale * ss)
            y1 = round((ly + lh) * scale * ss)
            odraw.ellipse((x0, y0, x1, y1), fill=_hex(dot_hex), outline=dot_border, width=stroke_w)
        window.alpha_composite(overlay.resize((target_width, content_h), Image.Resampling.LANCZOS), (0, 0))

    mask = _rounded_mask((target_width, content_h), radius)
    clipped = Image.new("RGBA", (target_width, content_h), (0, 0, 0, 0))
    clipped.paste(window, (0, 0), mask)

    rim = Image.new("RGBA", (target_width * 2, content_h * 2), (0, 0, 0, 0))
    rdraw = ImageDraw.Draw(rim)
    rdraw.rounded_rectangle(
        (1, 1, target_width * 2 - 2, content_h * 2 - 2),
        radius=radius * 2,
        outline=outer_rim,
        width=2,
    )
    rdraw.rounded_rectangle(
        (3, 3, target_width * 2 - 4, content_h * 2 - 4),
        radius=max(2, radius * 2 - 2),
        outline=inner_rim,
        width=1,
    )
    clipped.alpha_composite(rim.resize((target_width, content_h), Image.Resampling.LANCZOS))
    return clipped


def _frame_windows_window(
    raw: Image.Image,
    target_width: int,
    *,
    radius: int = 8,
) -> Image.Image:
    """Wrap a real Windows 11 immersive-titlebar capture in a crisp hairline frame."""
    scale = target_width / raw.width
    content_h = round(raw.height * scale)
    window = raw.convert("RGBA").resize((target_width, content_h), Image.Resampling.LANCZOS)

    top_color = _sample_edge_color(window)
    dark = _is_dark(top_color)
    outer_rim = (255, 255, 255, 42) if dark else (15, 23, 42, 26)
    inner_rim = (255, 255, 255, 20) if dark else (255, 255, 255, 160)

    mask = _rounded_mask((target_width, content_h), radius)
    clipped = Image.new("RGBA", (target_width, content_h), (0, 0, 0, 0))
    clipped.paste(window, (0, 0), mask)

    rim = Image.new("RGBA", (target_width * 2, content_h * 2), (0, 0, 0, 0))
    rdraw = ImageDraw.Draw(rim)
    rdraw.rounded_rectangle(
        (1, 1, target_width * 2 - 2, content_h * 2 - 2),
        radius=radius * 2,
        outline=outer_rim,
        width=2,
    )
    rdraw.rounded_rectangle(
        (3, 3, target_width * 2 - 4, content_h * 2 - 4),
        radius=max(2, radius * 2 - 2),
        outline=inner_rim,
        width=1,
    )
    clipped.alpha_composite(rim.resize((target_width, content_h), Image.Resampling.LANCZOS))
    return clipped


def _diagonal_titanium_gradient(size: Tuple[int, int]) -> Image.Image:
    """Generate a subtle brushed-titanium metallic gradient (top-left sheen)."""
    w, h = size
    # Sample on a small grid and upscale smoothly for crisp performance.
    gw, gh = 64, 128
    grad = Image.new("RGBA", (gw, gh))
    px = grad.load()
    c_tl = (86, 94, 110)   # #565e6e top-left specular
    c_mid = (38, 43, 53)   # #262b35 deep titanium body
    c_br = (60, 66, 80)    # #3c4250 bottom-right soft bounce
    for y in range(gh):
        ty = y / (gh - 1)
        for x in range(gw):
            tx = x / (gw - 1)
            t = 0.62 * tx + 0.38 * ty
            if t < 0.52:
                u = t / 0.52
                r = round(c_tl[0] + (c_mid[0] - c_tl[0]) * u)
                g = round(c_tl[1] + (c_mid[1] - c_tl[1]) * u)
                b = round(c_tl[2] + (c_mid[2] - c_tl[2]) * u)
            else:
                u = (t - 0.52) / 0.48
                r = round(c_mid[0] + (c_br[0] - c_mid[0]) * u)
                g = round(c_mid[1] + (c_br[1] - c_mid[1]) * u)
                b = round(c_mid[2] + (c_br[2] - c_mid[2]) * u)
            # Subtle brushed micro-sheen along vertical rail
            if tx < 0.14 or tx > 0.86:
                r = min(255, r + 14)
                g = min(255, g + 14)
                b = min(255, b + 16)
            px[x, y] = (r, g, b, 255)
    return grad.resize((w, h), Image.Resampling.BICUBIC)


def _frame_android_phone(
    raw: Image.Image,
    screen_width: int,
    *,
    bezel: int | None = None,
) -> Image.Image:
    """Wrap a real Android capture in a titanium flagship flat-screen shell."""
    del bezel  # Kept optional for caller compatibility; proportions derive from screen_width.
    scale = screen_width / raw.width
    screen_h = round(raw.height * scale)
    screen = raw.convert("RGBA").resize((screen_width, screen_h), Image.Resampling.LANCZOS)

    oled_bezel = max(4, round(screen_width * 0.022))
    rail = max(3, round(screen_width * 0.015))
    frame = oled_bezel + rail
    btn_w = max(2, round(screen_width * 0.012))

    body_w = screen_width + frame * 2
    body_h = screen_h + frame * 2
    canvas_w = body_w + btn_w  # Reserve right margin for physical hardware keys.
    canvas_h = body_h

    screen_radius = max(14, round(screen_width * 0.078))
    oled_radius = screen_radius + oled_bezel
    outer_radius = oled_radius + rail

    ss = 4
    hi = Image.new("RGBA", (canvas_w * ss, canvas_h * ss), (0, 0, 0, 0))
    draw = ImageDraw.Draw(hi)

    # 1. Right-side physical hardware buttons (volume rocker & power key).
    def draw_side_button(y_start_frac: float, y_end_frac: float) -> None:
        by0 = round(body_h * y_start_frac * ss)
        by1 = round(body_h * y_end_frac * ss)
        bx0 = round((body_w - 1) * ss)
        bx1 = round((body_w + btn_w) * ss)
        br = max(2, round(btn_w * ss * 0.65))
        draw.rounded_rectangle((bx0, by0, bx1, by1), radius=br, fill=(52, 57, 68, 255))
        # Subtle metallic top specular glint & bottom shadow edge.
        mid_x = (bx0 + bx1) // 2
        draw.line((bx0 + ss, by0 + br // 2, bx1 - ss // 2, by0 + br // 2), fill=(255, 255, 255, 110), width=max(1, ss // 2))
        draw.line((bx1 - ss // 2, by0 + br, bx1 - ss // 2, by1 - br), fill=(255, 255, 255, 52), width=max(1, ss // 2))
        draw.line((mid_x, by1 - ss // 2, bx1 - ss // 2, by1 - ss // 2), fill=(10, 12, 16, 160), width=max(1, ss // 2))

    draw_side_button(0.21, 0.335)  # Volume rocker
    draw_side_button(0.385, 0.455)  # Power key

    # 2. Outer brushed titanium chassis with diagonal metallic shading.
    chassis_mask = Image.new("L", (body_w * ss, body_h * ss), 0)
    ImageDraw.Draw(chassis_mask).rounded_rectangle(
        (0, 0, body_w * ss - 1, body_h * ss - 1),
        radius=outer_radius * ss,
        fill=255,
    )
    titanium = _diagonal_titanium_gradient((body_w * ss, body_h * ss))
    hi.paste(titanium, (0, 0), chassis_mask)

    # 3. Micro antenna breaks on left & right titanium rails (10% and 90% height).
    for frac in (0.10, 0.90):
        ay = round(body_h * frac * ss)
        ah = max(2, round(1.5 * ss))
        draw.rectangle((0, ay, max(2, (rail - 1) * ss), ay + ah), fill=(18, 20, 26, 190))
        draw.rectangle(((body_w - rail + 1) * ss, ay, body_w * ss - 1, ay + ah), fill=(18, 20, 26, 190))

    # 4. Crisp outer specular rim & top-left highlight arc.
    draw.rounded_rectangle(
        (ss // 2, ss // 2, body_w * ss - ss // 2 - 1, body_h * ss - ss // 2 - 1),
        radius=outer_radius * ss - ss // 2,
        outline=(255, 255, 255, 58),
        width=max(2, round(ss * 0.85)),
    )
    tl_arc_h = Image.new("RGBA", (body_w * ss, body_h * ss), (0, 0, 0, 0))
    ImageDraw.Draw(tl_arc_h).rounded_rectangle(
        (ss, ss, body_w * ss - ss - 1, body_h * ss - ss - 1),
        radius=outer_radius * ss - ss,
        outline=(255, 255, 255, 118),
        width=max(2, round(ss * 0.75)),
    )
    tl_mask = Image.new("L", (body_w * ss, body_h * ss), 0)
    ImageDraw.Draw(tl_mask).polygon(
        [(0, 0), (body_w * ss, 0), (0, round(body_h * 0.58 * ss))],
        fill=255,
    )
    tl_mask = tl_mask.filter(ImageFilter.GaussianBlur(radius=18 * ss // 4))
    tl_arc_h.putalpha(Image.eval(tl_arc_h.getchannel("A"), lambda a: a))
    clipped_tl = Image.new("RGBA", (body_w * ss, body_h * ss), (0, 0, 0, 0))
    clipped_tl.paste(tl_arc_h, (0, 0), tl_mask)
    hi.alpha_composite(clipped_tl, (0, 0))

    # 5. Pure-black uniform OLED bezel gasket with dark metallic inner chamfer.
    draw.rounded_rectangle(
        (rail * ss, rail * ss, (body_w - rail) * ss - 1, (body_h - rail) * ss - 1),
        radius=oled_radius * ss,
        fill=(6, 7, 9, 255),
        outline=(12, 14, 18, 255),
        width=max(2, round(ss * 0.9)),
    )

    # 6. Top bezel micro earpiece slit (centered in top OLED bezel).
    ear_w = round(screen_width * 0.13 * ss)
    ear_h = max(3, round(max(1.4, oled_bezel * 0.28) * ss))
    ear_x0 = (body_w * ss - ear_w) // 2
    ear_y0 = (rail + max(1, oled_bezel // 2)) * ss - ear_h // 2
    draw.rounded_rectangle(
        (ear_x0, ear_y0, ear_x0 + ear_w, ear_y0 + ear_h),
        radius=ear_h // 2,
        fill=(29, 32, 40, 255),
    )

    body = hi.resize((canvas_w, canvas_h), Image.Resampling.LANCZOS)

    # 7. Paste real Android screen inside rounded OLED viewport.
    smask = _rounded_mask((screen_width, screen_h), screen_radius)
    body.paste(screen, (frame, frame), smask)

    # 8. Subtle Gorilla Glass inner edge hairline + centered micro punch-hole camera.
    detail = Image.new("RGBA", (canvas_w * ss, canvas_h * ss), (0, 0, 0, 0))
    ddraw = ImageDraw.Draw(detail)
    ddraw.rounded_rectangle(
        (frame * ss, frame * ss, (frame + screen_width) * ss - 1, (frame + screen_h) * ss - 1),
        radius=screen_radius * ss,
        outline=(255, 255, 255, 26),
        width=max(1, round(ss * 0.65)),
    )

    cam_r = max(3, round(screen_width * 0.0175)) * ss
    cam_cx = (frame + screen_width // 2) * ss
    cam_cy = (frame + round(screen_h * 0.019)) * ss
    # Pure black cutout
    ddraw.ellipse((cam_cx - cam_r, cam_cy - cam_r, cam_cx + cam_r, cam_cy + cam_r), fill=(5, 6, 8, 255))
    # Subtle dark lens ring
    ring_r = round(cam_r * 0.72)
    ddraw.ellipse(
        (cam_cx - ring_r, cam_cy - ring_r, cam_cx + ring_r, cam_cy + ring_r),
        fill=(14, 17, 24, 255),
        outline=(30, 35, 48, 255),
        width=max(1, ss // 3),
    )
    # Deep navy optic glass interior
    optic_r = round(cam_r * 0.44)
    ddraw.ellipse(
        (cam_cx - optic_r, cam_cy - optic_r, cam_cx + optic_r, cam_cy + optic_r),
        fill=(22, 33, 62, 255),
    )
    # Tiny cyan-blue top-left glass glint
    glint_r = max(1, round(cam_r * 0.19))
    gx = cam_cx - round(cam_r * 0.18)
    gy = cam_cy - round(cam_r * 0.18)
    ddraw.ellipse((gx - glint_r, gy - glint_r, gx + glint_r, gy + glint_r), fill=(138, 180, 255, 175))

    body.alpha_composite(detail.resize((canvas_w, canvas_h), Image.Resampling.LANCZOS), (0, 0))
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
    bezel: int = 6,
) -> Tuple[Image.Image, Image.Image]:
    """Scale desktop window and phone frame proportionally to fit cleanly."""
    cw, ch = canvas_size
    avail_w = cw - pad_x * 2 - gap
    avail_h = ch - pad_y * 2 - bottom_reserve

    # Target desktop width around 80% of available width; phone ~20%.
    d_w = round(avail_w * 0.80)
    d_h = round(desktop_raw.height * (d_w / desktop_raw.width))
    if d_h > avail_h:
        scale_h = avail_h / desktop_raw.height
        d_w = round(desktop_raw.width * scale_h)
        d_h = avail_h

    p_target_h = round(d_h * 0.87)
    p_screen_h = p_target_h - max(14, round(p_target_h * 0.036))
    p_screen_w = round(phone_raw.width * (p_screen_h / phone_raw.height))
    max_p_w = max(140, avail_w - d_w - 26)
    if p_screen_w > max_p_w:
        p_screen_w = max_p_w

    desktop = _frame_macos_window(desktop_raw, d_w, radius=14)
    phone = _frame_android_phone(phone_raw, p_screen_w)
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
        ("showcase-theme-ocean-light.png", "macOS · Ocean Light", "#60a5fa", "mac"),
        ("showcase-theme-violet-dark.png", "macOS · Violet Dark", "#a78bfa", "mac"),
        ("showcase-theme-emerald-light.png", "macOS · Emerald Light", "#34d399", "mac"),
        ("showcase-theme-terracotta-dark.png", "Windows · Terracotta Dark", "#fb923c", "win"),
        ("showcase-theme-amber-light.png", "Windows · Amber Light", "#fbbf24", "win"),
        ("showcase-theme-berry-dark.png", "Windows · Berry Dark", "#fb7185", "win"),
    ]

    cols, rows = 3, 2
    pad_x, pad_y = 54, 48
    gap_x, gap_y = 32, 30
    label_gap, label_h = 12, 32

    raw0 = Image.open(raw_dir / items[0][0])
    max_card_w = (size[0] - pad_x * 2 - (cols - 1) * gap_x) // cols
    max_cell_h = (size[1] - pad_y * 2 - (rows - 1) * gap_y) // rows
    max_win_h = max_cell_h - label_gap - label_h
    card_w = min(max_card_w, round(raw0.width * (max_win_h / raw0.height)))

    sample_win = _frame_macos_window(raw0, card_w, radius=11)
    cell_h = sample_win.height + label_gap + label_h
    total_w = cols * card_w + (cols - 1) * gap_x
    total_h = rows * cell_h + (rows - 1) * gap_y
    start_x = (size[0] - total_w) // 2
    start_y = (size[1] - total_h) // 2

    for idx, (fname, label, dot_hex, os_kind) in enumerate(items):
        row, col = divmod(idx, cols)
        src = Image.open(raw_dir / fname)
        win = _frame_windows_window(src, card_w, radius=8) if os_kind == "win" else _frame_macos_window(src, card_w, radius=11)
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
        ("showcase-unlock-dark.png", "Quick Unlock · macOS", "#60a5fa", "mac"),
        ("showcase-remote-light.png", "Remote Vaults · Windows 11", "#34d399", "win"),
        ("showcase-generator-dark.png", "Password Generator · macOS", "#a78bfa", "mac"),
    ]

    pad_x, pad_y = 52, 58
    gap_x = 30
    label_gap, label_h = 20, 34

    raw0 = Image.open(raw_dir / items[0][0])
    max_card_w = (size[0] - pad_x * 2 - 2 * gap_x) // 3
    max_win_h = size[1] - pad_y * 2 - label_gap - label_h
    card_w = min(max_card_w, round(raw0.width * (max_win_h / raw0.height)))

    sample_win = _frame_macos_window(raw0, card_w, radius=12)
    total_w = 3 * card_w + 2 * gap_x
    total_h = sample_win.height + label_gap + label_h
    start_x = (size[0] - total_w) // 2
    start_y = (size[1] - total_h) // 2

    for idx, (fname, label, dot_hex, os_kind) in enumerate(items):
        src = Image.open(raw_dir / fname)
        win = _frame_windows_window(src, card_w, radius=8) if os_kind == "win" else _frame_macos_window(src, card_w, radius=12)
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

    center_h = 620
    side_h = 560
    left = _frame_android_phone(raw_left, round(raw_left.width * (side_h / raw_left.height)))
    center = _frame_android_phone(raw_center, round(raw_center.width * (center_h / raw_center.height)))
    right = _frame_android_phone(raw_right, round(raw_right.width * (side_h / raw_right.height)))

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
    )
    phone_raw = Image.open(raw_dir / "showcase-phone-reader-dark.png")
    phone = _frame_android_phone(phone_raw, round(phone_raw.width * (348 / phone_raw.height)))
    _paste_with_shadow(canvas, desktop, (504, 134), shadow_alpha=165, blur=28, offset_y=16, contact_alpha=82)
    _paste_with_shadow(canvas, phone, (1048, 152), shadow_alpha=180, blur=26, offset_y=14, contact_alpha=88)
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
