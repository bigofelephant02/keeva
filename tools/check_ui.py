#!/usr/bin/env python3
"""设计规范静态检查（docs/dev/ui.md「页面不写尺寸数字」「页面只用共享组件」）。
只检查 config/ui-migrated-pages.txt 中列出的页面。
用法：python3 tools/check_ui.py [文件 ...]   # 不给文件时读清单"""
import re, sys
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
LIST = ROOT / 'config/ui-migrated-pages.txt'
ALLOWED = {'0', '1', '2', '0.0', '1.0', '2.0'}
MATERIAL = ['FilledButton', 'TextButton', 'OutlinedButton', 'ElevatedButton', 'IconButton',
            'TextField', 'TextFormField', 'MenuAnchor', 'MenuItemButton', 'PopupMenuButton',
            'DropdownButton', 'DropdownMenu', 'ListTile', 'InkWell', 'AlertDialog', 'SimpleDialog',
            'Dialog', 'SnackBar', 'Switch', 'Checkbox', 'Radio', 'Chip', 'SegmentedButton', 'Slider']
WIDGET = re.compile(r'\b(' + '|'.join(MATERIAL) + r')\b(\.[a-zA-Z]+)?\s*\(')
SIZE_CALL = re.compile(r'\b(SizedBox(?:\.square|\.fromSize)?|EdgeInsets(?:Directional)?\.[a-zA-Z]+|BoxConstraints(?:\.[a-zA-Z]+)?|Size(?:\.square)?|BorderRadius\.circular|Radius\.circular|Offset)\s*\(')
SIZE_ARG = re.compile(r'\b(width|height|minWidth|maxWidth|minHeight|maxHeight|fontSize|size|dimension|spacing|runSpacing|padding|margin|radius|blurRadius|strokeWidth|iconSize|elevation)\s*:\s*(-?\d+(?:\.\d+)?)\b')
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

def check(path):
    raw = path.read_text(encoding='utf-8').splitlines()
    lines = [strip(l) for l in raw]
    text = '\n'.join(lines)
    out = []
    def line_of(pos): return text.count('\n', 0, pos) + 1
    rel = path.relative_to(ROOT)
    for m in WIDGET.finditer(text):
        out.append(f'{rel}:{line_of(m.start())}: 直接使用 Material 组件 {m.group(1)}{m.group(2) or ""}；改用 app/lib/ui 的共享组件')
    for m in SIZE_CALL.finditer(text):
        body = args(text, m.end() - 1)
        body = re.sub(r'\b\w+\.\w+(\.\w+)*', '', body)
        for n in NUM.findall(body):
            if n not in ALLOWED:
                out.append(f'{rel}:{line_of(m.start())}: {m.group(1)}(…) 里写了尺寸数字 {n}；改用 tokens.g.dart 的 token')
                break
    for m in SIZE_ARG.finditer(text):
        if m.group(2) not in ALLOWED:
            out.append(f'{rel}:{line_of(m.start())}: {m.group(1)}: {m.group(2)} 是尺寸数字；改用 tokens.g.dart 的 token')
    return sorted(set(out), key=lambda s: (s.split(':')[0], int(s.split(':')[1])))

def pages():
    return [ROOT / l.strip() for l in LIST.read_text(encoding='utf-8').splitlines()
            if l.strip() and not l.lstrip().startswith('#')]

targets = [Path(a).resolve() for a in sys.argv[1:]] or pages()
missing = [str(p) for p in targets if not p.exists()]
if missing: sys.exit('清单中的文件不存在：' + ', '.join(missing))
problems = [p for t in targets for p in check(t)]
for p in problems: print(p)
if problems: sys.exit(f'{len(problems)} 处违反设计规范检查（docs/dev/ui.md）')
print(f'ui check ok ({len(targets)} 个已迁移页面)')
