#!/usr/bin/env python3
"""Small workspace guard, not a shell sandbox or a general command parser.

Covers explicit paths and direct commands, including simple cd and cwd values.
Does not interpret variables, aliases, scripts, command substitution or globs.
Replacement/create text is code, never a source of candidate file paths.
"""
import json
import re
import shlex
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
PATH_KEYS = {'path', 'paths', 'filepath', 'directory', 'workingdirectory', 'cwd',
             'outlines', 'symbols', 'lineranges'}
COMMAND_KEYS = {'commandline', 'command', 'verify'}
IGNORE = re.compile(r'#\s*\[\s*ignore\b')
PRODUCT_DIRS = {'app', 'crates', 'extensions'}


def resolve_path(value, cwd=ROOT):
    path = Path(value).expanduser()
    return (path if path.is_absolute() else cwd / path).resolve()


def key_name(key):
    return key.replace('_', '').lower()


def strings(value):
    if isinstance(value, str):
        yield value
    elif isinstance(value, list):
        for item in value:
            yield from strings(item)


def shell_segments(command):
    """Split direct commands without executing any shell syntax."""
    try:
        lexer = shlex.shlex(command, posix=True, punctuation_chars=';&|<>\n')
        lexer.whitespace = ' \t\r'
        lexer.whitespace_split = True
        lexer.commenters = '#'
        segment = []
        for token in lexer:
            if token and all(c in ';&|\n' for c in token):
                if segment:
                    yield segment
                segment = []
            else:
                segment.append(token)
        if segment:
            yield segment
    except ValueError:
        return


def walk_args(value, cwd):
    """Yield (kind, value, cwd) only from typed argument fields."""
    if isinstance(value, dict):
        local = next((v for k, v in value.items()
                      if key_name(k) in {'cwd', 'workingdirectory'} and isinstance(v, str)), None)
        if local:
            cwd = resolve_path(local, cwd)
        for key, item in value.items():
            name = key_name(key)
            if name in PATH_KEYS:
                for path in strings(item):
                    if name in {'symbols', 'lineranges'}:
                        path = path.split(':', 1)[0]
                    yield 'path', path, cwd
            elif name in COMMAND_KEYS:
                for command in strings(item):
                    yield 'command', command, cwd
            elif isinstance(item, (dict, list)):
                yield from walk_args(item, cwd)
    elif isinstance(value, list):
        for item in value:
            yield from walk_args(item, cwd)


def sensitive_outside(value, cwd):
    # Accept --input=/path/file.kdbx without inspecting arbitrary code strings.
    value = value.split('=', 1)[-1] if value.startswith('-') else value
    try:
        path = resolve_path(value, cwd)
        return path.suffix.lower() in {'.kdbx', '.keyx'} and not path.is_relative_to(ROOT)
    except (OSError, ValueError, RuntimeError):
        return False


def adds_ignore(value, cwd):
    if isinstance(value, dict):
        fields = {key_name(k): v for k, v in value.items()}
        if isinstance(fields.get('cwd'), str):
            cwd = resolve_path(fields['cwd'], cwd)
        path = fields.get('path')
        if isinstance(path, str) and Path(path).suffix.lower() == '.rs':
            for hunk in fields.get('hunks', fields.get('edits', [])):
                if isinstance(hunk, dict) and new_ignore(hunk.get('Target', hunk.get('target', '')),
                                                       hunk.get('Replacement', hunk.get('replacement', ''))):
                    return True
            if new_ignore(fields.get('target', ''), fields.get('replacement', '')):
                return True
            for key in ('create', 'content'):
                if isinstance(fields.get(key), str):
                    old = ''
                    existing = resolve_path(path, cwd)
                    if (existing.is_relative_to(ROOT) and existing.is_file()
                            and not fields.get('append')):
                        old = existing.read_text(encoding='utf-8')
                    if new_ignore(old, fields[key]):
                        return True
        return any(adds_ignore(item, cwd) for item in value.values()
                   if isinstance(item, (dict, list)))
    if isinstance(value, list):
        return any(adds_ignore(item, cwd) for item in value)
    return False


def new_ignore(old, new):
    return isinstance(new, str) and len(IGNORE.findall(new)) > len(IGNORE.findall(old or ''))


def _deletes_product_path(tokens, cwd):
    for token in tokens:
        if token.startswith('-'):
            continue
        path = resolve_path(token, cwd)
        if path == ROOT or (path.is_relative_to(ROOT) and path.relative_to(ROOT).parts[:1] in [(d,) for d in PRODUCT_DIRS]):
            return True
    return False


def command_requires_ask(tokens, cwd):
    names = [Path(t).name for t in tokens]
    if 'sudo' in names:
        return 'sudo 需要用户确认。'
    for i, name in enumerate(names):
        tail = tokens[i + 1:]
        if name == 'defaults' and any(t in {'write', 'delete', 'import'} for t in tail):
            return '修改系统设置需要用户确认。'
        if name == 'networksetup' and any(t.startswith(('-set', '-create', '-delete', '-add', '-remove')) for t in tail):
            return '修改网络设置需要用户确认。'
        if name == 'security' and (any(t.startswith(('add-', 'delete-', 'set-', 'create-', 'import', 'unlock-', 'lock-', 'remove-', 'trust-settings-import')) for t in tail)
                or tail[:1] == ['authorizationdb'] and any(t in {'write', 'remove'} for t in tail)
                or tail[:1] in [['list-keychains'], ['default-keychain']] and '-s' in tail):
            return '修改 Keychain 需要用户确认。'
        if name == 'flutter' and tail and tail[0] in {'run', 'install'}:
            return '启动或安装应用需要用户确认。'
        if name == 'make' and any(t in {'test-ui', 'install', 'uninstall', 'uninstall-macos'} for t in tail):
            return '应用验收或安装需要用户确认。'
        if name in {'install', 'uninstall'}:
            return '安装或卸载需要用户确认。'
        if name == 'open' and any(t == '-a' or t == '-b' or t.lower().endswith('.app') for t in tail):
            return '启动应用需要用户确认。'
        if name == 'git':
            if tail and tail[0] == 'rm' and _deletes_product_path(tail[1:], cwd):
                return '删除产品文件需要用户确认。'
            if ('reset' in tail and '--hard' in tail or
                    'push' in tail and any(t == '-f' or t.startswith('--force') for t in tail) or
                    'clean' in tail and any(t == '--force' or t.startswith('-') and not t.startswith('--') and 'f' in t for t in tail) or
                    'checkout' in tail and '--' in tail and '.' in tail[tail.index('--') + 1:]):
                return '破坏性 Git 操作需要用户确认。'
        if name == 'rm' and _deletes_product_path(tail, cwd):
            return '删除产品文件需要用户确认。'
    mutation = any(name in {'cp', 'mv', 'rm', 'mkdir', 'ditto', 'rsync', 'tee'} for name in names) or any('>' in t for t in tokens)
    if mutation and any(resolve_path(t, cwd).is_relative_to(Path('/Applications'))
                        for t in tokens if not t.startswith('-')):
        return '写入 /Applications 需要用户确认。'
    return ''


def evaluate(payload):
    tool = payload.get('toolCall', {})
    args = tool.get('args', {})
    cwd = resolve_path(payload.get('cwd') or str(ROOT))
    ask_reason = ''
    for kind, value, local in walk_args(args, cwd):
        if kind == 'path':
            if sensitive_outside(value, local):
                return {'decision': 'deny', 'reason': '禁止访问仓库外的密码库或密钥文件。'}
            if tool.get('name') in {'write_file', 'edit_file', 'mcp_agy-fast_fast_apply_edits'} and resolve_path(value, local).is_relative_to(Path('/Applications')):
                ask_reason = '写入 /Applications 需要用户确认。'
        else:
            for tokens in shell_segments(value):
                if tokens and tokens[0] == 'cd' and len(tokens) > 1:
                    local = resolve_path(tokens[1], local)
                if any(sensitive_outside(token, local) for token in tokens):
                    return {'decision': 'deny', 'reason': '禁止访问仓库外的密码库或密钥文件。'}
                ask_reason = ask_reason or command_requires_ask(tokens, local)
    if adds_ignore(args, cwd):
        return {'decision': 'deny', 'reason': '禁止新增 Rust #[ignore]；修复失效测试。'}
    return {'decision': 'force_ask', 'reason': ask_reason} if ask_reason else {'decision': 'allow'}


# Public decision entry point for protocol fixtures.
decision = evaluate


def main():
    try:
        result = evaluate(json.load(sys.stdin))
    except (OSError, ValueError, TypeError, RuntimeError) as error:
        print(f'keelune pre hook: {type(error).__name__}', file=sys.stderr)
        result = {'decision': 'allow'}
    print(json.dumps(result, ensure_ascii=False))


if __name__ == '__main__':
    main()
