#!/usr/bin/env python3
"""设计规范静态检查（页面不写尺寸数字、页面只用共享组件、禁止继承交互控件）。
默认检查入口、主题、页面及共享组件。共享组件可以封装 Material 控件。
用法：python3 tools/check_ui.py [文件 ...]"""
import json
import re
import sys
from collections import defaultdict
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
PAGES = ROOT / 'app/lib/pages'
UI = ROOT / 'app/lib/ui'
ALLOWED = {0, 1, 2}
MATERIAL = [
    'FilledButton', 'TextButton', 'OutlinedButton', 'ElevatedButton', 'IconButton',
    'TextField', 'TextFormField', 'MenuAnchor', 'MenuItemButton', 'PopupMenuButton',
    'DropdownButton', 'DropdownMenu', 'ListTile', 'InkWell', 'AlertDialog', 'SimpleDialog',
    'Dialog', 'SnackBar', 'Switch', 'Checkbox', 'Radio', 'Chip', 'SegmentedButton', 'Slider',
    'showDialog', 'showGeneralDialog', 'showModalBottomSheet', 'BottomSheet', 'Tooltip',
    'Card', 'FloatingActionButton', 'NavigationBar', 'NavigationRail', 'NavigationDrawer',
    'AppBar', 'TabBar', 'LinearProgressIndicator', 'CircularProgressIndicator',
]
WIDGET = re.compile(r'\b(' + '|'.join(MATERIAL) + r'|Cupertino[A-Z]\w*)\b(\.[a-zA-Z]+)?(?:\s*<[^;(){}]*>)?\s*\(')
INTERACTIVE_INHERITANCE = re.compile(
    r'\bclass\s+\w+(?:\s*<[^;{}]+>)?\s+extends\s+(?:\w+\s*\.\s*)?('
    + '|'.join(MATERIAL) + r'|Cupertino[A-Z]\w*)\b',
)
HARDCODED_COLOR = re.compile(
    r'(?<![\w.])(?:Color(?:\s*\.\s*(?:fromARGB|fromRGBO|from))?\s*\(|Colors\s*\.\s*(?!transparent\b)[A-Za-z_]\w*)',
)
COMMENTS = re.compile(r'//[^\n]*|/\*.*?\*/', re.S)
IMPORT_DIRECTIVE = re.compile(r'''\b(?:import|export)\s+['"]([^'"]+)['"]''')
SIZE_CALL = re.compile(r'\b(SizedBox(?:\.square|\.fromSize)?|EdgeInsets(?:Directional)?\.[a-zA-Z]+|BoxConstraints(?:\.[a-zA-Z]+)?|Size(?:\.square)?|BorderRadius\.circular|Radius\.circular|Offset|KTypeRole)\s*\(')
SIZES = set('width height minWidth maxWidth minHeight maxHeight widthFactor heightFactor flex '
            'fontSize size dimension spacing runSpacing padding margin radius blurRadius strokeWidth '
            'iconSize elevation spreadRadius letterSpacing'.split())
NAMED = re.compile(r'(?<=[(,])\s*(\w+)\s*:')
# Positional style arguments and their permitted literal endpoints.
STYLE_ARGUMENT = {'Color.lerp': (2, {0, 1}), 'KSurfaceGradient': (0, set()),
                  'FontWeight': (0, set()),
                  'withOpacity': (0, {0, 1}), 'withAlpha': (0, {0, 255})}
STYLE_CALL = re.compile(r'\b(' + '|'.join(map(re.escape, STYLE_ARGUMENT)) + r')\s*\(')
FONT_WEIGHT = re.compile(r'\bFontWeight\s*\.\s*(?:w[1-9]00|normal|bold)\b')
DRAWING_METHOD = re.compile(r'\b(?:\w+\s*\(\s*Canvas\b|createShader\s*\(\s*Rect\b)')
NUMBER = r'(?:0[xX][0-9a-fA-F]+|(?:\d+(?:\.\d+)?|\.\d+)(?:[eE][+-]?\d+)?)'
VALUE = re.compile(r'(?<![\w.])(?:(?P<number>-?' + NUMBER + r')(?!\w)|(?P<name>[A-Za-z_]\w*)\b(?!\s*[.(]))')
DECLARATION = re.compile(r'\b(?:const|final|var|double|int|num)\s+(?:(?:double|int|num|Duration)\s+)?(\w+)\s*=(?!=)')
NON_CODE = re.compile(
    r"r'''[\s\S]*?'''|r\"\"\"[\s\S]*?\"\"\"|r'[^'\n]*'|r\"[^\"\n]*\"|"
    r"//[^\n]*|/\*.*?\*/|'''(?:\\.|(?!''').)*'''|\"\"\"(?:\\.|(?!\"\"\").)*\"\"\"|'(?:\\.|[^'\\])*'|\"(?:\\.|[^\"\\])*\"",
    re.S,
)


def argument_end(text, start, pairs):
    """Find the end of one expression, including its nested calls."""
    i = start
    while i < len(text) and text[i] not in ',;)]}':
        i = pairs.get(i, i) + 1
    return i


def value_expression(expr):
    """A ternary's condition selects a value. Its numbers do not set that value."""
    if '?' not in expr:
        return expr
    chars = list(expr)
    starts = [0]
    for m in re.finditer(r'[][(){},:]|(?<!\?)\?(?![?.\[])', expr):
        if m[0] in '([{':
            starts.append(m.end())
        elif m[0] in ')]}':
            starts.pop()
        else:
            if m[0] == '?':
                begin = starts[-1]
                chars[begin:m.end()] = ' ' * (m.end() - begin)
            starts[-1] = m.end()
    return ''.join(chars)


def _parse_numeric_literal(literal):
    return int(literal, 0) if literal.lstrip('-').startswith(('0x', '0X')) else float(literal)


def numeric_literals(expr, pos, aliases, visited=frozenset()):
    for value in VALUE.finditer(value_expression(expr)):
        if value['number'] is not None:
            yield value['number']
            continue
        candidates = aliases.get(value['name'], ())
        matched = None
        for decl_pos, _block_start, block_end, initializer in reversed(candidates):
            if decl_pos < pos < block_end:
                matched = (decl_pos, initializer)
                break
        if matched is None:
            enclosing = [
                (block_start, decl_pos, initializer)
                for decl_pos, block_start, block_end, initializer in candidates
                if block_start < pos < block_end
            ]
            if enclosing:
                _, decl_pos, initializer = max(enclosing, key=lambda item: item[0])
                matched = (decl_pos, initializer)
        if matched is not None:
            decl_pos, initializer = matched
            if decl_pos not in visited:
                yield from numeric_literals(initializer, decl_pos, aliases, visited | {decl_pos})


def check(path, *, pages_dir=PAGES, ui_dir=UI, root=ROOT):
    raw = path.read_text(encoding='utf-8')
    uncommented = COMMENTS.sub(lambda m: re.sub(r'[^\n]', ' ', m[0]), raw)
    text = NON_CODE.sub(lambda m: re.sub(r'[^\n]', ' ', m[0]), raw)
    pairs = {}
    stack = []
    for m in re.finditer(r'[()\[\]{}]', text):
        if m[0] in '([{':
            stack.append(m.start())
        elif stack:
            pairs[stack.pop()] = m.start()

    aliases = defaultdict(list)
    scopes = [(-1, len(text))]
    declarations = {m.start(): m for m in DECLARATION.finditer(text)}
    for pos in sorted((*declarations, *(i for i in pairs if text[i] == '{'))):
        while scopes[-1][1] < pos:
            scopes.pop()
        if text[pos] == '{':
            scopes.append((pos, pairs[pos]))
            continue
        decl = declarations[pos]
        end = argument_end(text, decl.end(), pairs)
        block_start, block_end = scopes[-1]
        aliases[decl[1]].append((pos, block_start, block_end, text[decl.end():end]))

    out = []
    rel = (path.relative_to(root) if path.is_relative_to(root) else path).as_posix()

    def report(pos, message):
        line = text.count('\n', 0, pos) + 1
        out.append((line, message))

    def inspect(pos, name, start, allowed):
        end = argument_end(text, start, pairs)
        for literal in numeric_literals(text[start:end], start, aliases):
            if _parse_numeric_literal(literal) not in allowed:
                report(pos, f'{name} 使用数值 {literal}；改用 tokens.g.dart 的 token')
                break
        return end

    if path.is_relative_to(ui_dir):
        for match in INTERACTIVE_INHERITANCE.finditer(text):
            report(match.start(), f'共享交互组件不得继承 {match[1]}；通过组合封装并绑定 Keeva 令牌')

    if path.is_relative_to(pages_dir):
        for m in IMPORT_DIRECTIVE.finditer(uncommented):
            uri = m[1]
            touches_ui_src = bool(re.search(r'(?:^|/)ui/src/', uri))
            if not touches_ui_src and not uri.startswith(('dart:', 'package:')):
                resolved_import = (path.parent / uri).resolve()
                touches_ui_src = resolved_import.is_relative_to((ui_dir / 'src').resolve())
            if touches_ui_src:
                report(
                    m.start(),
                    '页面不得直接导入 ui/src/ 内部文件；改从 ui/ui.dart（或 ui/glyphs.dart、ui/settings_section.dart）导入',
                )
        for m in WIDGET.finditer(text):
            family = 'Cupertino' if m[1].startswith('Cupertino') else 'Material'
            report(m.start(), f'直接使用 {family} 组件 {m[1]}{m[2] or ""}；改用 app/lib/ui 的共享组件')
    drawing_ranges = []
    for m in DRAWING_METHOD.finditer(text):
        opening = text.index('(', m.start(), m.end())
        if opening not in pairs:
            continue
        body = re.compile(r'\s*\{').match(text, pairs[opening] + 1)
        if body and (body.end() - 1) in pairs:
            drawing_ranges.append((body.end(), pairs[body.end() - 1]))

    # A painter's rectangle dimensions, offsets and radii are artwork coordinates.
    geometry = re.compile(r'\b(?:Rect|Size|Radius|Offset)(?:\.\w+)?\s*\(')
    coordinates = [(m.start(), pairs[m.end() - 1]) for a, b in drawing_ranges
                   for m in geometry.finditer(text, a, b) if (m.end() - 1) in pairs]

    def is_drawing(pos):
        return any(a <= pos < b for a, b in drawing_ranges)

    def is_coordinate(pos):
        return any(a <= pos < b for a, b in coordinates)

    for m in HARDCODED_COLOR.finditer(text):
        if is_drawing(m.start()):
            continue
        label = m[0].rstrip('(').strip()
        report(m.start(), f'硬编码颜色 {label}；改用 tokens.g.dart 的主题颜色 token（透明用 Colors.transparent）')

    for m in FONT_WEIGHT.finditer(text):
        report(m.start(), f'{m[0]} 是固定字重；改用 tokens.g.dart 的 token')
    for m in NAMED.finditer(text):
        if m[1] in SIZES and not is_coordinate(m.start(1)):
            inspect(m.start(1), m[1], m.end(), ALLOWED)
        elif m[1] in ('alpha', 'opacity'):
            inspect(m.start(1), m[1], m.end(), {0, 1})
        elif m[1] in ('duration', 'reverseDuration'):
            inspect(m.start(1), m[1], m.end(), {0})
    for m in STYLE_CALL.finditer(text):
        start = m.end()
        index, allowed = STYLE_ARGUMENT[m[1]]
        for _ in range(index):
            start = argument_end(text, start, pairs) + 1
        inspect(m.start(), m[1], start, allowed)
    for m in SIZE_CALL.finditer(text):
        if is_coordinate(m.start()):
            continue
        start = m.end()
        while start < pairs.get(m.end() - 1, start):
            named = NAMED.match(text, start)
            if named and (named[1] in SIZES or named[1] in ('child', 'children', 'key')):
                end = argument_end(text, start, pairs)
            else:
                end = inspect(m.start(), m[1], named.end() if named else start, ALLOWED)
            start = end + 1

    # --- Structural UI & Anti-Regression Gates (Wave 0) ---
    if path.is_relative_to(pages_dir):
        if path.name == 'app_settings_appearance.dart':
            for m in re.finditer(r"""['"]窗口材质['"]""", raw):
                report(m.start(), "手机可达外观页不得硬编码桌面术语 '窗口材质'；改为平台自适应文案")
        if path.name.startswith('workspace_draft_'):
            for m in re.finditer(r'点击右上角', raw):
                report(m.start(), "编辑页不得使用桌面术语 '点击右上角'；改为双端通用文案")

        for m in re.finditer(r'\bKDialogShell\s*\(', text):
            open_idx = m.end() - 1
            if open_idx not in pairs:
                continue
            close_idx = pairs[open_idx]
            body = text[open_idx + 1:close_idx]
            if re.search(r'\b(?:KScrollUnderBar|KPageHeader)\s*\(', body):
                report(m.start(), 'KDialogShell 内不得嵌套 KScrollUnderBar 或 KPageHeader；避免双重顶栏')
            args = _top_level_named_args(text, open_idx + 1, close_idx, pairs)
            compact_val = args.get('compact', '').strip()
            if compact_val == 'true' and 'onClose' not in args:
                report(m.start(), 'KDialogShell(compact: true) 必须传入 onClose；否则会渲染无效抓手条')

        for m in re.finditer(r'\bScaffold\s*\(', text):
            open_idx = m.end() - 1
            if open_idx not in pairs:
                continue
            close_idx = pairs[open_idx]
            body = text[open_idx + 1:close_idx]
            if 'KAmbientCanvas' in body:
                args = _top_level_named_args(text, open_idx + 1, close_idx, pairs)
                if args.get('resizeToAvoidBottomInset', '').strip() != 'false':
                    report(m.start(), 'Scaffold 包裹 KAmbientCanvas 时必须设 resizeToAvoidBottomInset: false，避免双重键盘压缩')

        for m in re.finditer(r'\bKConfirmation\s*\(', text):
            open_idx = m.end() - 1
            if open_idx not in pairs:
                continue
            close_idx = pairs[open_idx]
            args = _top_level_named_args(raw, open_idx + 1, close_idx, pairs)
            cancel_expr = args.get('cancel', '').strip()
            on_cancel_expr = args.get('onCancel', '').strip()
            is_non_null_string = bool(re.match(r"""^['"][^'"]+['"]$""", cancel_expr))
            on_cancel_can_be_null = (
                on_cancel_expr == 'null'
                or bool(re.search(r'\?\s*null\b|:\s*null\b', on_cancel_expr))
            )
            if is_non_null_string and on_cancel_can_be_null:
                report(m.start(), 'KConfirmation 的 cancel 为非空文案时 onCancel 不得为 null；须同步置空')

        for m in re.finditer(r'\bKOfflineCacheBanner\b', text):
            report(m.start(), 'KOfflineCacheBanner 已废弃；离线状态统一使用列表页标题旁 offline-pill（KStatusChip）')

        for m in re.finditer(r'\b(?:Container|DecoratedBox)\s*\(', text):
            open_idx = m.end() - 1
            if open_idx not in pairs:
                continue
            close_idx = pairs[open_idx]
            body = text[open_idx + 1:close_idx]
            deco_args = _top_level_named_args(text, open_idx + 1, close_idx, pairs)
            surface = deco_args.get('color', '') + ' ' + deco_args.get('decoration', '')
            if re.search(r'\bcolor\s*:\s*[^,\n;)]*\b(?:orangeC|errorContainer|roseC)\b', surface) and re.search(r'\bText\s*\(', body):
                report(
                    m.start(),
                    '页面不得手写状态底色提示框（orangeC/errorContainer/roseC + Text）；改用 KNotice 或 KStatusChip',
                )

    if path.is_relative_to(pages_dir) or path.is_relative_to(ui_dir):
        for m in re.finditer(r'\bStack\s*\(', text):
            open_idx = m.end() - 1
            if open_idx not in pairs:
                continue
            close_idx = pairs[open_idx]
            args = _top_level_named_args(text, open_idx + 1, close_idx, pairs)
            children_expr = args.get('children', '').strip()
            bracket_rel = children_expr.find('[')
            if bracket_rel == -1:
                continue
            # Find matching closing bracket locally inside children_expr
            items = _split_list_items(children_expr[bracket_rel + 1:])
            if len(items) >= 2 and re.match(r'^KWindowChrome\s*\.\s*titlebarDragBand\s*\(', items[-1].strip()):
                report(m.start(), 'KWindowChrome.titlebarDragBand 不得放在 Stack 末尾（顶层会遮挡顶栏点击）')

    return [f'{rel}:{line}: {message}' for line, message in sorted(set(out))]


def _top_level_named_args(src, start, end, pairs):
    args = {}
    i = start
    while i < end:
        while i < end and src[i] in ' \t\r\n,':
            i += 1
        if i >= end:
            break
        item_end = i
        while item_end < end and src[item_end] != ',':
            item_end = pairs.get(item_end, item_end) + 1
        segment = src[i:item_end]
        nm = re.match(r'^(\w+)\s*:(?!=)', segment)
        if nm:
            args[nm[1]] = segment[nm.end():].strip()
        i = item_end + 1
    return args


def _split_list_items(src):
    items = []
    depth = 0
    start = 0
    for i, ch in enumerate(src):
        if ch in '([{':
            depth += 1
        elif ch in ')]}':
            if depth == 0:
                tail = src[start:i].strip()
                if tail:
                    items.append(tail)
                return items
            depth -= 1
        elif ch == ',' and depth == 0:
            part = src[start:i].strip()
            if part:
                items.append(part)
            start = i + 1
    tail = src[start:].strip()
    if tail:
        items.append(tail)
    return items


def _luminance(hex_color):
    value = hex_color.removeprefix('#')
    if len(value) == 3:
        value = ''.join(c * 2 for c in value)
    if len(value) == 8 and value[-2:].lower() == 'ff':
        value = value[:6]
    rgb = [int(value[i:i + 2], 16) / 255 for i in (0, 2, 4)]
    lin = [c / 12.92 if c <= 0.04045 else ((c + 0.055) / 1.055) ** 2.4 for c in rgb]
    return sum(c * w for c, w in zip(lin, (0.2126, 0.7152, 0.0722)))


def _wcag_contrast(fg, bg):
    lo, hi = sorted((_luminance(fg), _luminance(bg)))
    return (hi + 0.05) / (lo + 0.05)


def check_tokens_file(path, *, root=ROOT):
    rel = (path.relative_to(root) if path.is_relative_to(root) else path).as_posix()
    data = json.loads(path.read_text(encoding='utf-8'))
    out = []
    shared = data.get('control', {})
    seg_face = shared.get('segmentFace')
    seg_touch = shared.get('segmentTouchFace')
    seg_inset = shared.get('segmentInset')
    seg_thumb = shared.get('segmentThumb')
    if None not in (seg_face, seg_inset, seg_thumb) and seg_thumb > seg_face - 2 * seg_inset:
        out.append(f'{rel}: segmentThumb ({seg_thumb}) > segmentFace - 2*segmentInset ({seg_face - 2 * seg_inset})')
    if None not in (seg_touch, seg_inset, seg_thumb) and seg_thumb > seg_touch - 2 * seg_inset:
        out.append(f'{rel}: segmentThumb ({seg_thumb}) > segmentTouchFace - 2*segmentInset ({seg_touch - 2 * seg_inset})')

    sw_track = shared.get('switchTrackHeight')
    sw_pad = shared.get('switchPad')
    sw_thumb = shared.get('switchThumb')
    if None not in (sw_track, sw_pad, sw_thumb) and (sw_track - 2 * sw_pad) != sw_thumb:
        out.append(f'{rel}: 标准开关不同心 switchTrackHeight ({sw_track}) - 2*switchPad ({2 * sw_pad}) != switchThumb ({sw_thumb})')

    press = data.get('curves', {}).get('press')
    if isinstance(press, list) and len(press) == 4 and (press[1] > 1.0 or press[3] > 1.0):
        out.append(f'{rel}: curves.press y 控制点不得过冲 > 1.0 ({press})')

    col = data.get('colors', {})
    base_light = col.get('light', {})
    variants = {'light': base_light}
    for style, modes in data.get('styles', {}).items():
        if style.startswith('_'):
            continue
        if 'light' in modes:
            variants[f'{style}Light'] = {**base_light, **modes['light']}
    for name, palette in variants.items():
        if 'outline-strong' in palette and 'container-high' in palette:
            ratio = _wcag_contrast(palette['outline-strong'], palette['container-high'])
            if ratio < 3.0:
                out.append(f'{rel}: {name}.outline-strong/{name}.container-high WCAG 对比度 {ratio:.2f} < 3.0')

    hc_light = {**base_light, **col.get('highContrastLight', {})}
    if 'error' in hc_light:
        for bg_key in ('surface', 'container'):
            if bg_key in hc_light:
                ratio = _wcag_contrast(hc_light['error'], hc_light[bg_key])
                if ratio < 7.0:
                    out.append(f'{rel}: highContrastLight.error/{bg_key} WCAG 对比度 {ratio:.2f} < 7.0')
    return out


def check_glyphs_file(path, *, root=ROOT):
    rel = (path.relative_to(root) if path.is_relative_to(root) else path).as_posix()
    data = json.loads(path.read_text(encoding='utf-8'))
    out = []
    for pack, glyphs in data.get('packs', {}).items():
        seen = {}
        for name, entry in glyphs.items():
            # entry is [minX, minY, w, h, svgBody]
            key = json.dumps(entry, separators=(',', ':')) if not isinstance(entry, dict) else json.dumps(entry, sort_keys=True, separators=(',', ':'))
            if key in seen:
                out.append(f'{rel}: 图标包 {pack} 内 {name} 与 {seen[key]} 的 SVG 完全重复')
            else:
                seen[key] = name
    return out


def default_targets():
    targets = [ROOT / 'app/lib/main.dart']
    for directory in (PAGES, UI, ROOT / 'app/lib/theme'):
        files = sorted(p for p in directory.rglob('*.dart') if not p.name.endswith('.g.dart'))
        if not files:
            sys.exit(f'{directory.relative_to(ROOT).as_posix()} 下没有 Dart 文件')
        targets.extend(files)
    return targets


def main(argv=None):
    args = sys.argv[1:] if argv is None else argv
    full_scan = not args
    targets = [Path(a).resolve() for a in args] or default_targets()
    missing = [str(p) for p in targets if not p.is_file()]
    if missing: sys.exit('找不到待检查的文件：' + ', '.join(missing))
    problems = [p for t in targets for p in check(t)]
    if full_scan:
        tokens_path = ROOT / 'design/tokens.json'
        glyphs_path = ROOT / 'design/glyphs.json'
        if tokens_path.is_file():
            problems.extend(check_tokens_file(tokens_path))
        if glyphs_path.is_file():
            problems.extend(check_glyphs_file(glyphs_path))
    for p in problems: print(p)
    if problems: sys.exit(f'{len(problems)} 处违反设计规范检查')
    print(f'ui check ok ({len(targets)} 个 Dart 文件)')


if __name__ == '__main__':
    main()
