"""Render installer branding from design tokens and the source product mark."""
from html import escape
import json
from pathlib import Path

from PIL import Image, ImageColor, ImageDraw, ImageFilter, ImageOps

from .spec import InstallerSpec, assert_no_forbidden_ui_terms


def _rgba(color: str, alpha: float = 1) -> tuple[int, int, int, int]:
    return (*ImageColor.getrgb(color)[:3], round(255 * alpha))


def _gradient(size, start, end):
    image = Image.new('RGBA', size)
    draw = ImageDraw.Draw(image)
    for y in range(size[1]):
        fraction = y / max(1, size[1] - 1)
        color = tuple(round(a + (b - a) * fraction) for a, b in zip(start, end))
        draw.line((0, y, size[0], y), fill=color)
    return image


def _ellipse(size, bounds, color, angle=0):
    left, top, right, bottom = bounds
    width, height = max(1, round(right - left)), max(1, round(bottom - top))
    ellipse = Image.new('RGBA', (width, height))
    draw = ImageDraw.Draw(ellipse)
    draw.ellipse((0, 0, width - 1, height - 1), fill=color)
    rotated = ellipse.rotate(angle, resample=Image.Resampling.BICUBIC, expand=True)
    layer = Image.new('RGBA', size)
    layer.paste(rotated, (round((left + right - rotated.width) / 2),
                          round((top + bottom - rotated.height) / 2)))
    return layer


def _brand_backdrop(size, tokens, theme, orbs, blur_unit):
    colors = tokens['colors'][theme]
    panel = _gradient(size, _rgba(colors['surface']), _rgba(colors['container']))
    blur = tokens['liquid']['cardBlur'] * blur_unit
    for bounds, role, alpha, angle in orbs:
        orb = _ellipse(size, bounds, _rgba(colors[role], alpha), angle)
        panel = Image.alpha_composite(panel, orb.filter(ImageFilter.GaussianBlur(blur)))
    return panel


def _composite_mark(canvas, center, mark_size, unit, tokens, theme, mark):
    colors = tokens['colors'][theme]
    product_mark = ImageOps.contain(mark, (mark_size, mark_size), Image.Resampling.LANCZOS)
    position = (round(center[0] - product_mark.width / 2), round(center[1] - product_mark.height / 2))
    shadow_mark = Image.new('RGBA', product_mark.size, _rgba(colors['shadow-tint']))
    shadow_mark.putalpha(product_mark.getchannel('A').point(lambda alpha: round(alpha * 0.24)))
    shadow = Image.new('RGBA', canvas.size)
    shadow.alpha_composite(shadow_mark, (position[0], position[1] + round(8 * unit)))
    canvas = Image.alpha_composite(canvas, shadow.filter(ImageFilter.GaussianBlur(8 * unit)))
    canvas.alpha_composite(product_mark, position)
    return canvas


def _brand_panel(size, tokens, theme, mark, small=False):
    sx, sy = size[0] / 228, size[1] / 400
    unit = min(sx, sy)
    orbs = tuple(
        (tuple(value * (sx if i % 2 == 0 else sy) for i, value in enumerate(bounds)), role, alpha, angle)
        for bounds, role, alpha, angle in (
            ((-90, -80, 130, 200), 'orb-1', 0.12, 25),
            ((68, 270, 328, 470), 'orb-2', 0.10, 0),
        )
    )
    panel = _brand_backdrop(size, tokens, theme, orbs, unit)
    center = (size[0] / 2, size[1] / 2)
    if small:
        unit = size[0] / 228
    mark_size = max(1, round(size[0] * 0.72)) if small else max(1, round(96 * unit))
    return _composite_mark(panel, center, mark_size, unit, tokens, theme, mark).convert('RGB')


def _macos_brand_rail(size, tokens, theme, mark):
    colors = tokens['colors'][theme]
    opacity = tokens['stateOpacity']
    scale = size[0] / 172
    orbs = tuple(
        (tuple(value * scale for value in bounds), role, alpha, 0)
        for bounds, role, alpha in (
            ((-70, -60, 140, 160), 'orb-1', 0.12),
            ((30, 270, 240, 460), 'orb-2', 0.10),
        )
    )
    rail = _brand_backdrop(size, tokens, theme, orbs, scale)
    # The native five-step list ends above 174pt; keep the mark below it.
    rail = _composite_mark(rail, (size[0] / 2, 300 * scale), round(72 * scale),
                           scale, tokens, theme, mark)
    rim_layer = Image.new('RGBA', size)
    stroke = max(1, round(tokens['stroke']['border'] * scale))
    ImageDraw.Draw(rim_layer).rectangle(
        (size[0] - stroke, 0, size[0] - 1, size[1] - 1),
        fill=_rgba(colors['outline'], opacity['settingsRim']),
    )
    return Image.alpha_composite(rail, rim_layer)


def _macos_html(spec, tokens, conclusion=False):
    def variables(theme):
        return ';'.join(f'--{name}:{color}' for name, color in tokens['colors'][theme].items()) + ';'

    title = spec.copy['macos_done_title' if conclusion else 'install_title']
    status = (
        '<table class="status-wrap"><tr><td class="status-row">'
        '<table class="status"><tr><td class="status-cell">✓</td></tr></table>'
        '</td></tr></table>'
        if conclusion else ''
    )
    target = f'''<table class="card"><tr><td class="card-cell">
<p class="card-title">{escape(spec.copy['macos_target_label'])}</p>
<p class="card-path">{escape(spec.macos.install_app_path)}</p>
</td></tr></table>'''
    html = f'''<!doctype html>
<html lang="zh-CN">
<head>
<meta charset="utf-8">
<meta name="color-scheme" content="light dark">
<title>{escape(title)}</title>
<style>
:root {{{variables('light')}}}
@media (prefers-color-scheme: dark) {{:root {{{variables('dark')}}}}}
body {{margin:0;font-family:-apple-system,BlinkMacSystemFont,sans-serif}}
table.wrap {{width:100%;border-collapse:collapse}}
table.card,table.status {{border-collapse:separate;border-spacing:0}}
table.card,table.status-wrap {{width:100%}}
td.inner {{padding:28px 24px}}
h1 {{margin:0 0 20px 0;font-size:24px;font-weight:600;line-height:1.3;letter-spacing:-0.02em}}
td.card-cell {{padding:14px 16px;background-color:var(--container);border:1px solid var(--outline);border-radius:10px}}
p.card-title {{margin:0 0 4px 0;font-size:13px;font-weight:500;color:var(--on-surface)}}
p.card-path {{margin:0;font-family:Menlo,ui-monospace,monospace;font-size:12px;color:var(--on-surface-variant)}}
td.status-row {{padding:0 0 16px 0}}
td.status-cell {{padding:8px 14px;background-color:var(--teal-c);
color:var(--on-teal-c);border-radius:10px;font-size:16px;font-weight:600;text-align:center}}
</style>
</head>
<body><table class="wrap"><tr><td class="inner">{status}
<h1>{escape(title)}</h1>
{target}</td></tr></table></body>
</html>
'''
    assert_no_forbidden_ui_terms(html, spec)
    return html


def generate_macos_assets(out_dir: Path, spec: InstallerSpec) -> dict[str, Path]:
    """Generate four PNG backgrounds and two self-contained Installer pages."""
    tokens = json.loads((spec.repo_root / 'design/tokens.json').read_text(encoding='utf-8'))
    out_dir.mkdir(parents=True, exist_ok=True)
    outputs = {}
    with Image.open(spec.repo_root / 'design/keeva-mark.png') as source:
        mark = source.convert('RGBA')
    for theme in ('light', 'dark'):
        rail_2x = _macos_brand_rail((344, 836), tokens, theme, mark)
        suffix = '-dark' if theme == 'dark' else ''
        for scale in (1, 2):
            name = f'background{suffix}{"@2x" if scale == 2 else ""}.png'
            path = out_dir / name
            canvas = Image.new('RGBA', (620 * scale, 418 * scale))
            rail = rail_2x if scale == 2 else rail_2x.resize((172, 418), Image.Resampling.LANCZOS)
            canvas.alpha_composite(rail, (0, 0))
            canvas.save(path, format='PNG')
            outputs[name] = path
    for name, conclusion in (('welcome.html', False), ('conclusion.html', True)):
        path = out_dir / name
        path.write_text(_macos_html(spec, tokens, conclusion), encoding='utf-8')
        outputs[name] = path
    return outputs


def generate_windows_assets(out_dir: Path, spec: InstallerSpec) -> dict[str, Path]:
    """Generate RGB, 24-bit Inno Setup sidebar and header BMPs at both scales."""
    tokens = json.loads((spec.repo_root / 'design/tokens.json').read_text(encoding='utf-8'))
    out_dir.mkdir(parents=True, exist_ok=True)
    outputs = {}
    with Image.open(spec.repo_root / 'design/keeva-mark.png') as source:
        mark = source.convert('RGBA')
    for theme in ('light', 'dark'):
        for prefix, size, small in (('wizard', (164, 314), False), ('wizard-small', (55, 55), True)):
            double_size = tuple(value * 2 for value in size)
            background = _brand_panel(double_size, tokens, theme, mark, small)
            for scale in (100, 200):
                name = f'{prefix}-{theme}-{scale}.bmp'
                path = out_dir / name
                image = background if scale == 200 else background.resize(size, Image.Resampling.LANCZOS)
                image.save(path, format='BMP')
                outputs[name] = path
    return outputs


def generate_linux_icons(out_dir: Path, spec: InstallerSpec) -> dict[str, Path]:
    """Generate hicolor PNG icons for Linux desktop integration."""
    out_dir.mkdir(parents=True, exist_ok=True)
    outputs = {}
    with Image.open(spec.repo_root / 'design/keeva-mark.png') as source:
        mark = source.convert('RGBA')
    for size in (16, 32, 48, 64, 128, 256, 512):
        path = out_dir / f'{size}x{size}.png'
        icon = ImageOps.contain(mark, (size, size), Image.Resampling.LANCZOS)
        canvas = Image.new('RGBA', (size, size), (0, 0, 0, 0))
        canvas.alpha_composite(icon, ((size - icon.width) // 2, (size - icon.height) // 2))
        canvas.save(path, format='PNG')
        outputs[str(size)] = path
    return outputs
