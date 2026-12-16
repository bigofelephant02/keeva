#!/usr/bin/env python3
"""设计规范静态检查（页面不写尺寸数字、页面只用共享组件、禁止继承交互控件）。
默认检查入口、主题、页面及共享组件。共享组件可以封装 Material 控件。
用法：python3 tools/check_ui.py [文件 ...]"""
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

    # Track each declaration's position and direct enclosing block (block_start, block_end).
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
        if is_drawing(m.start()) or is_coordinate(m.start()):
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
    return [f'{rel}:{line}: {message}' for line, message in sorted(set(out))]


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
    targets = [Path(a).resolve() for a in args] or default_targets()
    missing = [str(p) for p in targets if not p.is_file()]
    if missing: sys.exit('找不到待检查的文件：' + ', '.join(missing))
    problems = [p for t in targets for p in check(t)]
    for p in problems: print(p)
    if problems: sys.exit(f'{len(problems)} 处违反设计规范检查')
    print(f'ui check ok ({len(targets)} 个 Dart 文件)')


if __name__ == '__main__':
    main()
