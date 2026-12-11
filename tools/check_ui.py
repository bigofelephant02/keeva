#!/usr/bin/env python3
"""设计规范静态检查（docs/ui.md「页面不写尺寸数字」「页面只用共享组件」）。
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
MATERIAL = ['FilledButton', 'TextButton', 'OutlinedButton', 'ElevatedButton', 'IconButton',
            'TextField', 'TextFormField', 'MenuAnchor', 'MenuItemButton', 'PopupMenuButton',
            'DropdownButton', 'DropdownMenu', 'ListTile', 'InkWell', 'AlertDialog', 'SimpleDialog',
            'Dialog', 'SnackBar', 'Switch', 'Checkbox', 'Radio', 'Chip', 'SegmentedButton', 'Slider']
WIDGET = re.compile(r'\b(' + '|'.join(MATERIAL) + r')\b(\.[a-zA-Z]+)?\s*\(')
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
DRAWING_METHOD = re.compile(r'\b(?:paint\s*\(\s*Canvas\b|createShader\s*\(\s*Rect\b)')
NUMBER = r'(?:\d+(?:\.\d+)?|\.\d+)(?:[eE][+-]?\d+)?'
VALUE = re.compile(r'(?<![\w.])(?:(?P<number>-?' + NUMBER + r')(?!\w)|(?P<name>[A-Za-z_]\w*)\b(?!\s*[.(]))')
DECLARATION = re.compile(r'\b(?:const|final|var|double|int|num)\s+(?:(?:double|int|num|Duration)\s+)?(\w+)\s*=(?!=)')
NON_CODE = re.compile(r"//[^\n]*|/\*.*?\*/|'''(?:\\.|(?!''').)*'''|\"\"\"(?:\\.|(?!\"\"\").)*\"\"\"|'(?:\\.|[^'\\])*'|\"(?:\\.|[^\"\\])*\"", re.S)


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


def numeric_literals(expr, pos, aliases):
    for value in VALUE.finditer(value_expression(expr)):
        if value['number'] is not None:
            yield value['number']
            continue
        for start, scope_end, initializer in reversed(aliases.get(value['name'], ())):
            if start < pos < scope_end:
                yield from numeric_literals(initializer, start, aliases)
                break


def check(path):
    raw = path.read_text(encoding='utf-8')
    text = NON_CODE.sub(lambda m: re.sub(r'[^\n]', ' ', m[0]), raw)
    pairs = {}
    stack = []
    for m in re.finditer(r'[()\[\]{}]', text):
        if m[0] in '([{':
            stack.append(m.start())
        elif stack:
            pairs[stack.pop()] = m.start()

    # A local alias is visible up to its enclosing block's closing brace.
    aliases = defaultdict(list)
    scopes = [len(text)]
    declarations = {m.start(): m for m in DECLARATION.finditer(text)}
    for pos in sorted((*declarations, *(i for i in pairs if text[i] == '{'))):
        while scopes[-1] < pos:
            scopes.pop()
        if text[pos] == '{':
            scopes.append(pairs[pos])
            continue
        decl = declarations[pos]
        end = argument_end(text, decl.end(), pairs)
        aliases[decl[1]].append((pos, scopes[-1], text[decl.end():end]))

    out = []
    rel = path.relative_to(ROOT) if path.is_relative_to(ROOT) else path

    def report(pos, message):
        line = text.count('\n', 0, pos) + 1
        out.append((line, message))

    def inspect(pos, name, start, allowed):
        end = argument_end(text, start, pairs)
        for literal in numeric_literals(text[start:end], start, aliases):
            if float(literal) not in allowed:
                report(pos, f'{name} 使用数值 {literal}；改用 tokens.g.dart 的 token')
                break
        return end

    if path.is_relative_to(PAGES):
        for m in WIDGET.finditer(text):
            report(m.start(), f'直接使用 Material 组件 {m[1]}{m[2] or ""}；改用 app/lib/ui 的共享组件')
    drawing_ranges = []
    for m in DRAWING_METHOD.finditer(text):
        opening = text.index('(', m.start(), m.end())
        body = re.compile(r'\s*\{').match(text, pairs[opening] + 1)
        if body:
            drawing_ranges.append((body.end(), pairs[body.end() - 1]))

    # A painter's rectangle dimensions, offsets and radii are artwork coordinates.
    geometry = re.compile(r'\b(?:Rect|Size|Radius|Offset)(?:\.\w+)?\s*\(')
    coordinates = [(m.start(), pairs[m.end() - 1]) for a, b in drawing_ranges
                   for m in geometry.finditer(text, a, b)]

    def is_coordinate(pos):
        return any(a <= pos < b for a, b in coordinates)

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
            sys.exit(f'{directory.relative_to(ROOT)} 下没有 Dart 文件')
        targets.extend(files)
    return targets


def main(argv=None):
    args = sys.argv[1:] if argv is None else argv
    targets = [Path(a).resolve() for a in args] or default_targets()
    missing = [str(p) for p in targets if not p.is_file()]
    if missing: sys.exit('找不到待检查的文件：' + ', '.join(missing))
    problems = [p for t in targets for p in check(t)]
    for p in problems: print(p)
    if problems: sys.exit(f'{len(problems)} 处违反设计规范检查（docs/ui.md）')
    print(f'ui check ok ({len(targets)} 个 Dart 文件)')


if __name__ == '__main__':
    main()
