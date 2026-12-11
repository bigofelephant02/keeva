#!/usr/bin/env python3
"""Mechanical First Principle checks; semantic layer ownership needs code review.
Usage: python3 tools/check_arch.py [repo-relative files ...]
The Rust contract tests remain authoritative for cross-platform dispatch parity.
"""
import re
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
PAGE_PORTS = {
    'app_settings.dart', 'app_shell.dart', 'native_menu.dart',
    'workspace_attachment_preview.dart',
}
DART_TEXT = r"'''(?:\\.|(?!''').)*'''|\"\"\"(?:\\.|(?!\"\"\").)*\"\"\"|'(?:\\.|[^'\\])*'|\"(?:\\.|[^\"\\])*\""
RUST_TEXT = r'r(?P<hashes>\#*)".*?"(?P=hashes)|"(?:\\.|[^"\\])*"|\'(?:\\.|[^\'\\])\''
COMMENTS = r'//[^\n]*|/\*.*?\*/'
IMPORT = re.compile(r'''\bimport\s+['"]([^'"]+)['"]''')
CHANNEL_CALL = re.compile(
    r'''\binvoke(?:Map|List)?Method\s*(?:<[^;()]*>)?\s*\(\s*['"]([^'"]+)['"]''',
)
ARCH_PATHS = (
    'app/lib/pages/', 'app/lib/platform/', 'crates/keelune_core/',
    'crates/keelune_platform/src/', 'app/macos/Runner/',
    'app/android/app/src/main/kotlin/',
)


def mask(text, *, rust=False, strings=True):
    """Keep offsets/newlines; remove comments, optionally string/char literals."""
    literal = RUST_TEXT if rust else DART_TEXT
    pattern = re.compile(literal + '|' + COMMENTS, re.S)
    def replace(match):
        value = match[0]
        if not strings and not value.startswith(('//', '/*')):
            return value
        return re.sub(r'[^\n]', ' ', value)
    return pattern.sub(replace, text)


def check_source(relative, raw):
    """Check one source without accessing vaults or parsing decrypted data."""
    problems = []
    def report(pos, message):
        problems.append(f'{relative}:{raw.count(chr(10), 0, pos) + 1}: {message}')
    if relative.startswith('app/lib/pages/') and relative.endswith('.dart'):
        for match in IMPORT.finditer(mask(raw, strings=False)):
            name = match[1]
            if name == 'dart:io':
                report(match.start(), '页面不得直接使用 dart:io')
            if (name.endswith('platform_channel.dart')
                    and relative != 'app/lib/pages/' + Path(relative).name):
                report(match.start(), '平台端口导入仅允许已登记的顶层页面')
            elif name.endswith('platform_channel.dart') and Path(relative).name not in PAGE_PORTS:
                report(match.start(), '新增平台端口消费者须先审查归属层')
        for match in re.finditer(r'\b(?:MethodChannel|EventChannel)\b', mask(raw)):
            report(match.start(), '页面不得直接声明或使用原生通道')
    if relative.startswith('crates/keelune_core/src/') and relative.endswith('.rs'):
        code = mask(raw, rust=True)
        for match in re.finditer(r'\bunsafe\b', code):
            report(match.start(), 'Rust Core 不得包含 unsafe')
        for match in re.finditer(r'#\s*\[\s*cfg(?:_attr)?\s*\([^\]]*\btarget_(?:os|arch)\b', code):
            report(match.start(), 'Rust Core 不得按平台或架构拆分业务')
    if relative == 'crates/keelune_core/Cargo.toml':
        for match in re.finditer(r'^\s*(?:keelune_facade|flutter_rust_bridge)\s*=', raw, re.M):
            report(match.start(), 'Rust Core 不得反向依赖 UI 门面或 FRB')
    return problems


def check_inventory(root=ROOT):
    """Cheap literal registration check, not a second dispatch contract parser."""
    source = (root / 'crates/keelune_platform/src/lib.rs').read_text()
    contract = (root / 'crates/keelune_platform/tests/contract.rs').read_text()
    docs = (root / 'docs/architecture.md').read_text()
    dart = (root / 'app/lib/platform/platform_channel.dart').read_text()
    declaration = re.search(r'\bCAPABILITIES\s*:[^=]+?=\s*&\[(.*?)\];', source, re.S)
    if declaration is None:
        return ['crates/keelune_platform/src/lib.rs:1: 找不到 CAPABILITIES 清单']
    problems = []
    capabilities = re.findall(r'"([^"\n]+)"', declaration[1])
    for method in capabilities:
        if not re.search(r'\b' + re.escape(method) + r'\b', docs):
            problems.append(f'docs/architecture.md:1: 原子能力 {method} 未登记')
    registered = set(re.findall(r'"([^"\n]+)"', source + '\n' + contract))
    for match in CHANNEL_CALL.finditer(mask(dart, strings=False)):
        if match[1] not in registered:
            line = dart.count('\n', 0, match.start()) + 1
            problems.append(f'app/lib/platform/platform_channel.dart:{line}: 通道方法 {match[1]} 未登记')
    return problems


def targets(root=ROOT):
    return [*sorted((root / 'app/lib/pages').rglob('*.dart')),
            *sorted((root / 'crates/keelune_core/src').rglob('*.rs')),
            root / 'crates/keelune_core/Cargo.toml']


def main(argv=None):
    args = sys.argv[1:] if argv is None else argv
    paths = [Path(arg).resolve() for arg in args] if args else targets()
    problems = []
    for path in paths:
        if not path.is_relative_to(ROOT) or not path.is_file():
            problems.append(f'{path}: 找不到仓库内待检查文件')
            continue
        problems.extend(check_source(path.relative_to(ROOT).as_posix(), path.read_text()))
    problems.extend(check_inventory())
    if problems:
        print('\n'.join(problems))
    return int(bool(problems))


if __name__ == '__main__':
    sys.exit(main())
