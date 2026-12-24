#!/usr/bin/env python3
"""Composite real macOS & Android GPU captures into restrained studio showcase PNGs.

Usage:
    python3 -B tools/gen_showcase.py \
        --raw-dir design/showcase-raw \
        --out-dir docs/screenshots
"""
from __future__ import annotations

import argparse
import math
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


_SDF_SUB = (-0.4375, -0.3125, -0.1875, -0.0625, 0.0625, 0.1875, 0.3125, 0.4375)


def _sdf_rounded_box(px: float, py: float, w: float, h: float, radius: float) -> float:
    """Exact Euclidean signed distance to a rounded rectangle (negative inside)."""
    r = max(0.0, min(radius, w * 0.5, h * 0.5))
    hx = w * 0.5 - r
    hy = h * 0.5 - r
    qx = abs(px - w * 0.5) - hx
    qy = abs(py - h * 0.5) - hy
    ox = qx if qx > 0.0 else 0.0
    oy = qy if qy > 0.0 else 0.0
    inside = qx if qx > qy else qy
    if inside > 0.0:
        inside = 0.0
    return math.hypot(ox, oy) + inside - r


def _sdf_rounded_mask(
    size: Tuple[int, int],
    radius: float,
    *,
    inset: float = 0.0,
) -> Image.Image:
    """Exact analytical 8x8 subpixel Euclidean rounded-rectangle alpha mask."""
    w, h = size
    inner_w = max(0.0, w - inset * 2.0)
    inner_h = max(0.0, h - inset * 2.0)
    r = max(0.0, min(radius, inner_w * 0.5, inner_h * 0.5))
    mask = Image.new("L", (w, h), 255)
    px = mask.load()
    margin = int(math.ceil(inset + r)) + 2
    band_top = min(h, margin)
    band_bot = max(0, h - margin)
    band_left = min(w, margin)
    band_right = max(0, w - margin)
    half_w = inner_w * 0.5
    half_h = inner_h * 0.5
    hx = half_w - r
    hy = half_h - r
    cx_box = w * 0.5
    cy_box = h * 0.5
    hypot = math.hypot
    sub = _SDF_SUB

    def eval_rows(y_start: int, y_end: int) -> None:
        for y in range(y_start, y_end):
            yc = y + 0.5
            ady = abs(yc - cy_box)
            # Only pixels inside the left/right corner bands need SDF evaluation.
            for x_range in ((0, band_left), (band_right, w)):
                for x in range(x_range[0], x_range[1]):
                    xc = x + 0.5
                    adx = abs(xc - cx_box)
                    qx = adx - hx
                    qy = ady - hy
                    ox = qx if qx > 0.0 else 0.0
                    oy = qy if qy > 0.0 else 0.0
                    ins = qx if qx > qy else qy
                    d0 = hypot(ox, oy) + (ins if ins < 0.0 else 0.0) - r
                    if d0 <= -1.2:
                        px[x, y] = 255
                    elif d0 >= 1.2:
                        px[x, y] = 0
                    else:
                        hits = 0
                        for sy in sub:
                            sqy = abs(yc + sy - cy_box) - hy
                            soy = sqy if sqy > 0.0 else 0.0
                            for sx in sub:
                                sqx = abs(xc + sx - cx_box) - hx
                                sox = sqx if sqx > 0.0 else 0.0
                                sins = sqx if sqx > sqy else sqy
                                if hypot(sox, soy) + (sins if sins < 0.0 else 0.0) <= r:
                                    hits += 1
                        px[x, y] = (hits * 255 + 32) // 64
            # Handle top/bottom straight edges between corners when inset > 0.
            if inset > 0.0:
                edge_dist = half_h - ady
                if edge_dist <= -1.0:
                    for x in range(band_left, band_right):
                        px[x, y] = 0
                elif edge_dist < 1.0:
                    cov = max(0, min(255, round((edge_dist + 0.5) * 255)))
                    for x in range(band_left, band_right):
                        px[x, y] = cov

    eval_rows(0, band_top)
    if band_bot > band_top:
        if inset > 0.0:
            for y in range(band_top, band_bot):
                for x_range in ((0, band_left), (band_right, w)):
                    for x in range(x_range[0], x_range[1]):
                        edge_dist = half_w - abs(x + 0.5 - cx_box)
                        if edge_dist <= -1.0:
                            px[x, y] = 0
                        elif edge_dist < 1.0:
                            px[x, y] = max(0, min(255, round((edge_dist + 0.5) * 255)))
        eval_rows(band_bot, h)
    return mask


def _sdf_rounded_ring(
    size: Tuple[int, int],
    outer_radius: float,
    inset: float,
    stroke_width: float,
) -> Image.Image:
    """Exact analytical 8x8 subpixel Euclidean rounded-rectangle stroke alpha."""
    w, h = size
    inner_w = max(0.0, w - inset * 2.0)
    inner_h = max(0.0, h - inset * 2.0)
    r_out = max(0.0, min(outer_radius, inner_w * 0.5, inner_h * 0.5))
    r_in = max(0.0, r_out - stroke_width)
    band = int(math.ceil(inset + r_out + stroke_width)) + 2
    stroke_band = int(math.ceil(inset + stroke_width)) + 2
    mask = Image.new("L", (w, h), 0)
    px = mask.load()
    cx_box = w * 0.5
    cy_box = h * 0.5
    hx_out = inner_w * 0.5 - r_out
    hy_out = inner_h * 0.5 - r_out
    hx_in = max(0.0, inner_w * 0.5 - stroke_width - r_in)
    hy_in = max(0.0, inner_h * 0.5 - stroke_width - r_in)
    hypot = math.hypot
    sub = _SDF_SUB

    def eval_pixel(x: int, y: int) -> None:
        xc = x + 0.5
        yc = y + 0.5
        adx = abs(xc - cx_box)
        ady = abs(yc - cy_box)
        qx = adx - hx_out
        qy = ady - hy_out
        d_out = hypot(qx if qx > 0.0 else 0.0, qy if qy > 0.0 else 0.0) + (
            (qx if qx > qy else qy) if (qx < 0.0 and qy < 0.0) else 0.0
        ) - r_out
        if d_out >= 1.2:
            return
        ix = adx - hx_in
        iy = ady - hy_in
        d_in = hypot(ix if ix > 0.0 else 0.0, iy if iy > 0.0 else 0.0) + (
            (ix if ix > iy else iy) if (ix < 0.0 and iy < 0.0) else 0.0
        ) - r_in
        if d_in <= -1.2:
            return
        if d_out <= -1.2 and d_in >= 1.2:
            px[x, y] = 255
            return
        hits = 0
        for sy in sub:
            ay = abs(yc + sy - cy_box)
            sqyo = ay - hy_out
            sqyi = ay - hy_in
            soyo = sqyo if sqyo > 0.0 else 0.0
            soyi = sqyi if sqyi > 0.0 else 0.0
            for sx in sub:
                ax = abs(xc + sx - cx_box)
                sqxo = ax - hx_out
                sqxi = ax - hx_in
                in_out = (
                    hypot(sqxo if sqxo > 0.0 else 0.0, soyo)
                    + ((sqxo if sqxo > sqyo else sqyo) if (sqxo < 0.0 and sqyo < 0.0) else 0.0)
                    <= r_out
                )
                if not in_out:
                    continue
                in_in = (
                    hypot(sqxi if sqxi > 0.0 else 0.0, soyi)
                    + ((sqxi if sqxi > sqyi else sqyi) if (sqxi < 0.0 and sqyi < 0.0) else 0.0)
                    <= r_in
                )
                if not in_in:
                    hits += 1
        if hits:
            px[x, y] = (hits * 255 + 32) // 64

    top_end = min(h, band)
    bot_start = max(top_end, h - band)
    left_end = min(w, band)
    right_start = max(left_end, w - band)

    # Top and bottom corner strips + horizontal straight strokes.
    for y in range(0, top_end):
        if y < stroke_band:
            for x in range(w):
                eval_pixel(x, y)
        else:
            for x in range(0, left_end):
                eval_pixel(x, y)
            for x in range(right_start, w):
                eval_pixel(x, y)
    for y in range(bot_start, h):
        if y >= h - stroke_band:
            for x in range(w):
                eval_pixel(x, y)
        else:
            for x in range(0, left_end):
                eval_pixel(x, y)
            for x in range(right_start, w):
                eval_pixel(x, y)
    # Left and right vertical straight strokes.
    vl_end = min(w, stroke_band)
    vr_start = max(vl_end, w - stroke_band)
    for y in range(top_end, bot_start):
        for x in range(0, vl_end):
            eval_pixel(x, y)
        for x in range(vr_start, w):
            eval_pixel(x, y)
    return mask


def _blend_ring(
    rgb_img: Image.Image,
    color_rgba: Tuple[int, int, int, int],
    ring_mask: Image.Image,
) -> Image.Image:
    """Alpha-composite a solid color through ring_mask onto an opaque RGB/RGBA image."""
    r, g, b, a = color_rgba
    if a < 255:
        scaled = ring_mask.point(lambda v: (v * a + 127) // 255)
    else:
        scaled = ring_mask
    solid = Image.new(rgb_img.mode, rgb_img.size, (r, g, b, 255) if rgb_img.mode == "RGBA" else (r, g, b))
    return Image.composite(solid, rgb_img, scaled)


def _rounded_mask(size: Tuple[int, int], radius: float) -> Image.Image:
    return _sdf_rounded_mask(size, radius)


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
    radius: float = 14.0,
    draw_dots: bool = True,
) -> Image.Image:
    """Wrap a real macOS immersive-titlebar capture with SDF-smooth corners and dots."""
    scale = target_width / raw.width
    content_h = round(raw.height * scale)
    window = raw.convert("RGBA").resize((target_width, content_h), Image.Resampling.LANCZOS)

    top_color = _sample_edge_color(window)
    dark = _is_dark(top_color)
    outer_rim = (255, 255, 255, 42) if dark else (15, 23, 42, 24)
    inner_rim = (255, 255, 255, 22) if dark else (255, 255, 255, 160)

    if draw_dots:
        # Real macOS controlRects probed from WindowChromeMetrics (logical 1240x760 space).
        ss = 8
        dot_pad_w = round(90 * scale) + 8
        dot_pad_h = round(34 * scale) + 8
        overlay = Image.new("RGBA", (dot_pad_w * ss, dot_pad_h * ss), (0, 0, 0, 0))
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
        window.alpha_composite(overlay.resize((dot_pad_w, dot_pad_h), Image.Resampling.BOX), (0, 0))

    # Paint concentric SDF hairline rims directly onto opaque window RGB before masking alpha.
    window = _blend_ring(window, outer_rim, _sdf_rounded_ring((target_width, content_h), radius, 0.0, 1.0))
    window = _blend_ring(
        window,
        inner_rim,
        _sdf_rounded_ring((target_width, content_h), max(1.0, radius - 1.0), 1.0, 0.8),
    )
    window.putalpha(_sdf_rounded_mask((target_width, content_h), radius))
    return window


def _frame_windows_window(
    raw: Image.Image,
    target_width: int,
    *,
    radius: float = 8.0,
) -> Image.Image:
    """Wrap a real Windows 11 immersive-titlebar capture with SDF-smooth corners."""
    scale = target_width / raw.width
    content_h = round(raw.height * scale)
    window = raw.convert("RGBA").resize((target_width, content_h), Image.Resampling.LANCZOS)

    top_color = _sample_edge_color(window)
    dark = _is_dark(top_color)
    outer_rim = (255, 255, 255, 44) if dark else (15, 23, 42, 28)
    inner_rim = (255, 255, 255, 20) if dark else (255, 255, 255, 160)

    window = _blend_ring(window, outer_rim, _sdf_rounded_ring((target_width, content_h), radius, 0.0, 1.0))
    window = _blend_ring(
        window,
        inner_rim,
        _sdf_rounded_ring((target_width, content_h), max(1.0, radius - 1.0), 1.0, 0.8),
    )
    window.putalpha(_sdf_rounded_mask((target_width, content_h), radius))
    return window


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
    """Wrap a real Android capture in an SDF-smooth titanium flagship flat-screen shell."""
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

    screen_radius = max(14.0, screen_width * 0.078)
    oled_radius = screen_radius + oled_bezel
    outer_radius = oled_radius + rail

    # 1. Start on an opaque brushed-titanium canvas (no premultiplication fringes).
    body = _diagonal_titanium_gradient((body_w, body_h))

    # Micro antenna breaks on left & right titanium rails (10% and 90% height).
    bdraw = ImageDraw.Draw(body)
    for frac in (0.10, 0.90):
        ay = round(body_h * frac)
        ah = max(1, round(1.5))
        bdraw.rectangle((0, ay, max(1, rail - 1), ay + ah), fill=(24, 27, 34, 255))
        bdraw.rectangle((body_w - rail, ay, body_w - 1, ay + ah), fill=(24, 27, 34, 255))

    # 2. Pure-black uniform OLED bezel gasket via exact concentric SDF mask.
    oled_mask = _sdf_rounded_mask((body_w, body_h), oled_radius, inset=float(rail))
    body = Image.composite(Image.new("RGBA", (body_w, body_h), (6, 7, 9, 255)), body, oled_mask)

    # 3. Top bezel micro earpiece slit (8x supersampled with BOX downsampling).
    ss = 8
    ear_w = max(10, round(screen_width * 0.13))
    ear_h = max(2, round(max(1.4, oled_bezel * 0.30)))
    ear_box = Image.new("RGBA", (ear_w * ss + 8, ear_h * ss + 8), (0, 0, 0, 0))
    edraw = ImageDraw.Draw(ear_box)
    edraw.rounded_rectangle(
        (4, 4, ear_w * ss + 3, ear_h * ss + 3),
        radius=(ear_h * ss) // 2,
        fill=(29, 32, 40, 255),
    )
    ear_img = ear_box.resize((ear_w + 1, ear_h + 1), Image.Resampling.BOX)
    ear_x = (body_w - ear_img.width) // 2
    ear_y = rail + max(0, (oled_bezel - ear_img.height) // 2)
    body.alpha_composite(ear_img, (ear_x, ear_y))

    # 4. Composite real Android screen cleanly into OLED gasket using exact SDF mask.
    screen_canvas = Image.new("RGBA", (body_w, body_h), (6, 7, 9, 255))
    screen_canvas.paste(screen, (frame, frame))
    screen_mask = _sdf_rounded_mask((body_w, body_h), screen_radius, inset=float(frame))
    body = Image.composite(screen_canvas, body, screen_mask)

    # 5. Subtle Gorilla Glass inner edge rim & metallic outer specular rims (all SDF).
    body = _blend_ring(
        body,
        (255, 255, 255, 26),
        _sdf_rounded_ring((body_w, body_h), screen_radius, float(frame), 0.9),
    )
    body = _blend_ring(
        body,
        (255, 255, 255, 58),
        _sdf_rounded_ring((body_w, body_h), outer_radius, 0.0, 1.1),
    )
    tl_ring = _sdf_rounded_ring((body_w, body_h), outer_radius - 0.6, 0.6, 1.0)
    tl_grad = Image.new("L", (body_w, body_h), 0)
    ImageDraw.Draw(tl_grad).polygon([(0, 0), (body_w, 0), (0, round(body_h * 0.56))], fill=255)
    tl_grad = tl_grad.filter(ImageFilter.GaussianBlur(radius=18))
    tl_mask = Image.new("L", (body_w, body_h), 0)
    tl_mask.paste(tl_ring, (0, 0), tl_grad)
    body = _blend_ring(body, (255, 255, 255, 110), tl_mask)

    # 6. Centered micro front punch-hole camera (8x supersampled, BOX downsampled).
    cam_r = max(3, round(screen_width * 0.0175))
    cam_d = cam_r * 2 + 4
    cam_hi = Image.new("RGBA", (cam_d * ss, cam_d * ss), (0, 0, 0, 0))
    cdraw = ImageDraw.Draw(cam_hi)
    cc = (cam_d * ss) // 2
    rr = cam_r * ss
    cdraw.ellipse((cc - rr, cc - rr, cc + rr, cc + rr), fill=(5, 6, 8, 255))
    ring_r = round(rr * 0.72)
    cdraw.ellipse(
        (cc - ring_r, cc - ring_r, cc + ring_r, cc + ring_r),
        fill=(14, 17, 24, 255),
        outline=(32, 38, 52, 255),
        width=max(1, ss // 3),
    )
    optic_r = round(rr * 0.44)
    cdraw.ellipse((cc - optic_r, cc - optic_r, cc + optic_r, cc + optic_r), fill=(22, 33, 62, 255))
    glint_r = max(1, round(rr * 0.19))
    gx = cc - round(rr * 0.18)
    gy = cc - round(rr * 0.18)
    cdraw.ellipse((gx - glint_r, gy - glint_r, gx + glint_r, gy + glint_r), fill=(138, 180, 255, 175))
    cam_img = cam_hi.resize((cam_d, cam_d), Image.Resampling.BOX)
    cam_x = frame + (screen_width - cam_d) // 2
    cam_y = frame + round(screen_h * 0.019) - cam_d // 2
    body.alpha_composite(cam_img, (cam_x, cam_y))

    # 7. Apply exact analytical outer silhouette mask onto opaque body (zero black fringe).
    body.putalpha(_sdf_rounded_mask((body_w, body_h), outer_radius))

    # 8. Assemble right-side physical buttons cleanly behind/beside the titanium rail.
    out = Image.new("RGBA", (canvas_w, canvas_h), (0, 0, 0, 0))
    btn_pad = btn_w + 4
    for y_start_frac, y_end_frac in ((0.21, 0.335), (0.385, 0.455)):
        bh = max(6, round(body_h * (y_end_frac - y_start_frac)))
        by = round(body_h * y_start_frac)
        btn_rgb = Image.new("RGBA", (btn_pad, bh), (54, 60, 72, 255))
        bt_draw = ImageDraw.Draw(btn_rgb)
        bt_draw.line((0, 0, btn_pad, 0), fill=(120, 128, 146, 255), width=1)
        bt_draw.line((btn_pad - 2, 0, btn_pad - 2, bh - 1), fill=(86, 94, 110, 255), width=1)
        bt_draw.line((0, bh - 1, btn_pad, bh - 1), fill=(18, 20, 26, 255), width=1)
        btn_rgb.putalpha(_sdf_rounded_mask((btn_pad, bh), min(btn_w * 0.72, bh * 0.45)))
        out.alpha_composite(btn_rgb, (body_w - 4, by))

    out.alpha_composite(body, (0, 0))
    return out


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


def _frame_focus_card(
    cropped: Image.Image,
    target_size: Tuple[int, int],
    *,
    radius: float = 20.0,
) -> Image.Image:
    """Wrap a cropped workflow focus card with SDF-smooth corners and hairline rims."""
    card = cropped.convert("RGBA").resize(target_size, Image.Resampling.LANCZOS)
    dark = _is_dark(_sample_edge_color(card))
    outer_rim = (255, 255, 255, 46) if dark else (15, 23, 42, 26)
    inner_rim = (255, 255, 255, 24) if dark else (255, 255, 255, 165)

    card = _blend_ring(card, outer_rim, _sdf_rounded_ring(target_size, radius, 0.0, 1.0))
    card = _blend_ring(
        card,
        inner_rim,
        _sdf_rounded_ring(target_size, max(1.0, radius - 1.0), 1.0, 0.8),
    )
    card.putalpha(_sdf_rounded_mask(target_size, radius))
    return card


def build_features_workflow(raw_dir: Path, out_path: Path) -> None:
    size = (1600, 944)
    canvas = _dark_backdrop(size, accent="slate")
    font = _font(FONT_MEDIUM, 16)

    items = [
        ("showcase-unlock-dark.png", "Quick Unlock & Keyfiles", "#60a5fa"),
        ("showcase-remote-light.png", "Remote Vault Browser", "#34d399"),
        ("showcase-generator-dark.png", "Password Generator", "#a78bfa"),
    ]

    crop_box = (370, 30, 870, 760)
    card_w, card_h = 476, 695
    gap_x = 34
    label_gap, label_h = 26, 34

    total_w = 3 * card_w + 2 * gap_x
    total_h = card_h + label_gap + label_h
    start_x = (size[0] - total_w) // 2
    start_y = (size[1] - total_h) // 2

    for idx, (fname, label, dot_hex) in enumerate(items):
        cropped = Image.open(raw_dir / fname).crop(crop_box)
        card = _frame_focus_card(cropped, (card_w, card_h), radius=20.0)
        x = start_x + idx * (card_w + gap_x)
        y = start_y
        _paste_with_shadow(canvas, card, (x, y), shadow_alpha=165, blur=30, offset_y=18, contact_alpha=80)
        _draw_pill_label(
            canvas,
            label,
            x + card_w // 2,
            y + card_h + label_gap,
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
    parser.add_argument("--raw-dir", type=Path, default=ROOT / "design/showcase-raw")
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
