#!/usr/bin/env python3
"""设计规范静态检查（docs/ui.md「页面不写尺寸数字」「页面只用共享组件」）。
默认检查页面及共享组件。共享组件可以封装 Material 控件。
用法：python3 tools/check_ui.py [文件 ...]"""
import re, sys
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
PAGES = ROOT / 'app/lib/pages'
UI = ROOT / 'app/lib/ui'
ALLOWED = {'0', '1', '2', '0.0', '1.0', '2.0'}
MATERIAL = ['FilledButton', 'TextButton', 'OutlinedButton', 'ElevatedButton', 'IconButton',
            'TextField', 'TextFormField', 'MenuAnchor', 'MenuItemButton', 'PopupMenuButton',
            'DropdownButton', 'DropdownMenu', 'ListTile', 'InkWell', 'AlertDialog', 'SimpleDialog',
            'Dialog', 'SnackBar', 'Switch', 'Checkbox', 'Radio', 'Chip', 'SegmentedButton', 'Slider']
WIDGET = re.compile(r'\b(' + '|'.join(MATERIAL) + r')\b(\.[a-zA-Z]+)?\s*\(')
SIZE_CALL = re.compile(r'\b(SizedBox(?:\.square|\.fromSize)?|EdgeInsets(?:Directional)?\.[a-zA-Z]+|BoxConstraints(?:\.[a-zA-Z]+)?|Size(?:\.square)?|BorderRadius\.circular|Radius\.circular|Offset|KTypeRole)\s*\(')
SIZE_ARG = re.compile(r'\b(width|height|minWidth|maxWidth|minHeight|maxHeight|fontSize|size|dimension|spacing|runSpacing|padding|margin|radius|blurRadius|strokeWidth|iconSize|elevation|spreadRadius|letterSpacing)\s*:\s*(-?(?:\d+(?:\.\d+)?|\.\d+)(?:[eE][+-]?\d+)?)\b')
NUM = re.compile(r'(?<![\w.])(-?\d+(?:\.\d+)?)(?![\w.])')

def strip(line):
    line = re.sub(r"'(?:[^'\\]|\\.)*'|\"(?:[^\"\\]|\\.)*\"", "''", line)
    return line.split('//', 1)[0]

def args(text, start):
    depth, i = 0, start
    while i < len(text):
        c = text[i]
        if c == '(': depth += 1
        elif c == ')':
            depth -= 1
            if depth == 0: return text[start + 1:i]
        i += 1
    return text[start + 1:]

def size_arguments(body):
    # Skip widget subtrees. Nested size constructors are checked at their own match.
    start = depth = 0
    for index, char in enumerate(body + ','):
        if char in '([{': depth += 1
        elif char in ')]}': depth -= 1
        elif char == ',' and depth == 0:
            argument = body[start:index].strip()
            if not re.match(r'(?:child|children|key)\s*:', argument):
                yield argument
            start = index + 1

def check(path):
    raw = path.read_text(encoding='utf-8').splitlines()
    lines = [strip(l) for l in raw]
    text = '\n'.join(lines)
    out = []
    def line_of(pos): return text.count('\n', 0, pos) + 1
    rel = path.relative_to(ROOT)
    for m in WIDGET.finditer(text) if path.is_relative_to(PAGES) else ():
        out.append(f'{rel}:{line_of(m.start())}: 直接使用 Material 组件 {m.group(1)}{m.group(2) or ""}；改用 app/lib/ui 的共享组件')
    for m in SIZE_CALL.finditer(text):
        body = ','.join(size_arguments(args(text, m.end() - 1)))
        for n in NUM.findall(body):
            if n not in ALLOWED:
                out.append(f'{rel}:{line_of(m.start())}: {m.group(1)}(…) 里写了尺寸数字 {n}；改用 tokens.g.dart 的 token')
                break
    for m in SIZE_ARG.finditer(text):
        if m.group(2) not in ALLOWED:
            out.append(f'{rel}:{line_of(m.start())}: {m.group(1)}: {m.group(2)} 是尺寸数字；改用 tokens.g.dart 的 token')
    return sorted(set(out), key=lambda s: (s.split(':')[0], int(s.split(':')[1])))

def default_targets():
    targets = []
    for directory in (PAGES, UI):
        files = sorted(p for p in directory.rglob('*.dart') if p.name != 'glyphs.g.dart')
        if not files:
            sys.exit(f'{directory.relative_to(ROOT)} 下没有 Dart 文件')
        targets.extend(files)
    return targets


targets = [Path(a).resolve() for a in sys.argv[1:]] or default_targets()
missing = [str(p) for p in targets if not p.is_file()]
if missing: sys.exit('找不到待检查的文件：' + ', '.join(missing))
problems = [p for t in targets for p in check(t)]
for p in problems: print(p)
if problems: sys.exit(f'{len(problems)} 处违反设计规范检查（docs/ui.md）')
print(f'ui check ok ({len(targets)} 个 Dart 文件)')
