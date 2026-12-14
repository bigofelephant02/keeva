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


def _ellipse(size, bounds, color, angle=0, stroke=0):
    left, top, right, bottom = bounds
    width, height = max(1, round(right - left)), max(1, round(bottom - top))
    ellipse = Image.new('RGBA', (width, height))
    draw = ImageDraw.Draw(ellipse)
    if stroke:
        draw.ellipse((0, 0, width - 1, height - 1), outline=color, width=stroke)
    else:
        draw.ellipse((0, 0, width - 1, height - 1), fill=color)
    rotated = ellipse.rotate(angle, resample=Image.Resampling.BICUBIC, expand=True)
    layer = Image.new('RGBA', size)
    layer.paste(rotated, (round((left + right - rotated.width) / 2),
                          round((top + bottom - rotated.height) / 2)))
    return layer


def _brand_panel(size, tokens, theme, mark, small=False):
    colors = tokens['colors'][theme]
    liquid = tokens['liquid']
    opacity = tokens['stateOpacity']
    sx, sy = size[0] / 228, size[1] / 400
    unit = min(sx, sy)
    panel = _gradient(size, _rgba(colors['container']), _rgba(colors['primary-container']))
    for bounds, role, alpha, angle in (
        ((-90, -80, 130, 200), 'orb-1', liquid[theme]['orbPrimary'], 25),
        ((68, 270, 328, 470), 'orb-2', liquid[theme]['orbTeal'], 0),
    ):
        orb = _ellipse(size, tuple(value * (sx if i % 2 == 0 else sy) for i, value in enumerate(bounds)),
                       _rgba(colors[role], alpha), angle)
        panel = Image.alpha_composite(panel, orb.filter(ImageFilter.GaussianBlur(liquid['cardBlur'] * unit)))

    center_x, center_y = size[0] / 2, size[1] / 2
    if small:
        unit = size[0] / 228
    else:
        orbit_bounds = (center_x - 104 * unit, center_y - 160 * unit,
                        center_x + 104 * unit, center_y + 160 * unit)
        for angle in (-25, 25):
            orbit = _ellipse(size, orbit_bounds, _rgba(colors['highlight'], opacity['settingsRim']),
                             angle, max(1, round(tokens['stroke']['border'] * unit)))
            panel = Image.alpha_composite(panel, orbit)

    edge = max(1, round((188 if small else 124) * unit))
    radius = round(tokens['radius']['authCard'] * unit)
    mask = Image.new('L', (edge, edge))
    ImageDraw.Draw(mask).rounded_rectangle((0, 0, edge - 1, edge - 1), radius=radius, fill=255)
    position = (round(center_x - edge / 2), round(center_y - edge / 2))
    shadow = Image.new('RGBA', size)
    shadow.paste(Image.new('RGBA', (edge, edge), _rgba(colors['shadow-tint'], opacity['dialogShadow'])),
                 (position[0], position[1] + round(8 * unit)), mask)
    panel = Image.alpha_composite(panel, shadow.filter(ImageFilter.GaussianBlur(16 * unit)))

    card = _gradient((edge, edge), _rgba(colors['highlight'], opacity['iconHighlight']),
                     _rgba(colors['glass-surface'], opacity['subtleTop']))
    alpha = Image.new('L', size)
    alpha.paste(mask, position)
    frosted = panel.filter(ImageFilter.GaussianBlur(liquid['cardBlur'] * unit))
    panel = Image.composite(frosted, panel, alpha)
    card_layer = Image.new('RGBA', size)
    card_layer.paste(card, position, mask)
    panel = Image.alpha_composite(panel, card_layer)
    rim_layer = Image.new('RGBA', size)
    rim = ImageDraw.Draw(rim_layer)
    rim.rounded_rectangle((*position, position[0] + edge - 1, position[1] + edge - 1),
                          radius=radius, outline=_rgba(colors['highlight'], opacity['settingsRim']),
                          width=max(1, round(tokens['stroke']['border'] * unit)))
    panel = Image.alpha_composite(panel, rim_layer)
    mark_size = max(1, round((156 if small else tokens['brand']['markSplash']) * unit))
    product_mark = ImageOps.contain(mark, (mark_size, mark_size), Image.Resampling.LANCZOS)
    panel.alpha_composite(product_mark, (round(center_x - product_mark.width / 2),
                                         round(center_y - product_mark.height / 2)))
    return panel.convert('RGB')


def _macos_html(spec, tokens, conclusion=False):
    def variables(theme):
        return ';'.join(f'--{name}:{color}' for name, color in tokens['colors'][theme].items()) + ';'

    title = spec.copy['macos_done_title' if conclusion else 'install_title']
    subtitle = spec.copy['macos_done_subtitle' if conclusion else 'install_subtitle']
    facts = escape(spec.version_short)
    if not conclusion:
        facts += ' · ' + escape(spec.copy['macos_arch_label'])
    status = '<div class="ready" aria-hidden="true">✓</div>' if conclusion else ''
    html = f'''<!doctype html>
<html lang="zh-CN">
<head>
<meta charset="utf-8">
<meta name="color-scheme" content="light dark">
<title>{escape(title)}</title>
<style>
:root {{{variables('light')}}}
@media (prefers-color-scheme: dark) {{:root {{{variables('dark')}}}}}
* {{box-sizing:border-box}}
body {{margin:0;padding:32px 28px;background:var(--surface);color:var(--on-surface);
font-family:-apple-system,BlinkMacSystemFont,sans-serif;font-size:14px;line-height:1.5}}
main {{max-width:360px}}
h1 {{margin:0 0 8px;font-size:28px;line-height:1.25;font-weight:600}}
p {{margin:0;color:var(--on-surface-variant)}}
.version {{display:inline-block;margin-top:24px;padding:4px 8px;border-radius:12px;
background:var(--container);font-size:12px;font-variant-numeric:tabular-nums}}
.ready {{width:56px;height:56px;margin-bottom:24px;border-radius:18px;background:var(--teal-c);
color:var(--teal);font-size:28px;text-align:center;line-height:56px}}
</style>
</head>
<body><main>{status}<h1>{escape(title)}</h1><p>{escape(subtitle)}</p>
<p class="version">{facts}</p></main></body>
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
        background = Image.new('RGB', (1240, 836), tokens['colors'][theme]['surface'])
        background.paste(_brand_panel((392, 836), tokens, theme, mark), (0, 0))
        suffix = '-dark' if theme == 'dark' else ''
        for scale in (1, 2):
            name = f'background{suffix}{"@2x" if scale == 2 else ""}.png'
            path = out_dir / name
            image = background if scale == 2 else background.resize((620, 418), Image.Resampling.LANCZOS)
            image.save(path, format='PNG')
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
