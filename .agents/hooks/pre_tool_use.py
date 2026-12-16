#!/usr/bin/env python3
"""Workspace PreToolUse guard for secret/vault isolation, zero-skip tests, and risky ops."""
import fnmatch
import json
import re
import shlex
import subprocess
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
if str(ROOT / 'tools') not in sys.path:
    sys.path.insert(0, str(ROOT / 'tools'))
from check_arch import (  # noqa: E402
    LOCAL_SECRET_SAMPLES,
    SENSITIVE_OUTSIDE_SUFFIXES,
    count_test_skips,
    is_local_secret_name,
    test_skip_rule,
)

PATH_KEYS = {
    'path', 'paths', 'filepath', 'directory', 'workingdirectory', 'cwd',
    'outlines', 'symbols', 'lineranges',
}
COMMAND_KEYS = {'commandline', 'command', 'verify'}
JSON_CONTAINER_KEYS = {'arguments', 'edits', 'hunks', 'queries', 'commands'}
_LOCAL_SECRET_SAMPLES_LOWER = tuple(sample.lower() for sample in LOCAL_SECRET_SAMPLES)
FULL_WILDCARD_NAMES = frozenset({'*', '**', '*.*', '.*?', '.+?'})
BRACE_GROUP = re.compile(r'\{([^{}]+)\}')
PROTECTED_PATHS = frozenset({
    'app', 'crates', 'extensions', 'tools', 'design', 'docs', '.agents',
    'vendor', 'installer', 'tests', 'config',
    'Makefile', 'Cargo.toml', 'AGENTS.md', 'CLAUDE.md',
    'README.md', 'README.zh-CN.md', 'rust-toolchain.toml', '.flutter-version',
})
ASK_MAKE_TARGETS = frozenset({
    'test-ui', 'install', 'uninstall', 'uninstall-macos',
    'register-chrome-dev', 'unregister-chrome-dev',
})
GIT_MESSAGE_SUBCOMMANDS = frozenset({'commit', 'tag', 'merge', 'notes', 'stash'})
SUBCOMMAND_SPECS = {
    'git': {
        'opts_with_value': frozenset({
            '-C', '-c', '--git-dir', '--work-tree', '--namespace', '--super-prefix', '--config-env',
        }),
        'attached_prefixes': ('-C', '-c', '--git-dir=', '--work-tree=', '--namespace=', '--config-env='),
        'cwd_opt': '-C',
    },
    'flutter': {
        'opts_with_value': frozenset({
            '-d', '--device-id', '--local-engine', '--local-engine-src-path',
            '--local-engine-host', '-P', '--packages',
        }),
        'attached_prefixes': (
            '--device-id=', '--local-engine=', '--local-engine-src-path=',
            '--local-engine-host=', '--packages=',
        ),
    },
    'adb': {
        'opts_with_value': frozenset({'-s', '-t', '-H', '-P', '-L'}),
        'attached_prefixes': (),
    },
}
ENV_ASSIGNMENT = re.compile(r'^[A-Za-z_][A-Za-z0-9_]*=.*')
OUTSIDE_SENSITIVE_TOKEN = re.compile(
    r'(?:~|\.\.|/[A-Za-z0-9._-]+)(?:/[A-Za-z0-9._*?\[\]-]+)*\.(?:kdbx|keyx|key|p12|pfx|jks|keystore|pem|mobileprovision)\b',
    re.I,
)
INLINE_STRING = re.compile(
    r"'''([\s\S]*?)'''"
    r'|"""([\s\S]*?)"""'
    r"|'([^'\\]*(?:\\.[^'\\]*)*)'"
    r'|"([^"\\]*(?:\\.[^"\\]*)*)"'
    r'|`([^`\\]*(?:\\.[^`\\]*)*)`',
)


class _JsonArgParseError(ValueError):
    def __init__(self, raw_text, cwd):
        super().__init__('Malformed JSON string argument')
        self.raw_text = raw_text
        self.cwd = cwd


def resolve_path(value, cwd=ROOT):
    path = Path(value).expanduser()
    return (path if path.is_absolute() else cwd / path).resolve()


def is_applications_path(value, cwd=ROOT):
    return resolve_path(value, cwd).is_relative_to(resolve_path('/Applications', cwd))


def key_name(key):
    return key.replace('_', '').lower()


def strings(value):
    if isinstance(value, str):
        yield value
    elif isinstance(value, list):
        for item in value:
            yield from strings(item)


def _parse_json_container(raw_text, cwd):
    try:
        parsed = json.loads(raw_text)
    except ValueError as err:
        raise _JsonArgParseError(raw_text, cwd) from err
    if not isinstance(parsed, (dict, list)):
        raise _JsonArgParseError(raw_text, cwd)
    return parsed


def _has_shell_substitution(command):
    """Detect active backtick, $(...), <(...), or >(...) outside single-quoted literals and comments."""
    state = 'unquoted'
    idx = 0
    n = len(command)
    while idx < n:
        ch = command[idx]
        if state == 'single':
            if ch == "'":
                state = 'unquoted'
            idx += 1
            continue
        if state == 'comment':
            if ch == '\n':
                state = 'unquoted'
            idx += 1
            continue
        if state == 'double':
            if ch == '\\':
                idx += 2
                continue
            if ch == '"':
                state = 'unquoted'
                idx += 1
                continue
            if ch == '`' or (ch == '$' and idx + 1 < n and command[idx + 1] == '('):
                return True
            idx += 1
            continue
        # unquoted
        if ch == '\\':
            idx += 2
            continue
        if ch == "'":
            state = 'single'
            idx += 1
            continue
        if ch == '"':
            state = 'double'
            idx += 1
            continue
        if ch == '#' and (idx == 0 or command[idx - 1] in ' \t\r\n;|&()'):
            state = 'comment'
            idx += 1
            continue
        if ch == '`' or (ch in '$<>' and idx + 1 < n and command[idx + 1] == '('):
            return True
        idx += 1
    return False


def shell_segments(command):
    """Return (segments, parse_ok). Never silently drop malformed shell syntax."""
    try:
        lexer = shlex.shlex(command, posix=True, punctuation_chars=';&|<>()\n')
        lexer.whitespace = ' \t\r'
        lexer.whitespace_split = True
        lexer.commenters = '#'
        segments = []
        segment = []
        for token in lexer:
            if token and all(c in ';&|()\n' for c in token):
                if segment:
                    segments.append(segment)
                    segment = []
            else:
                segment.append(token)
        if segment:
            segments.append(segment)
        return segments, True
    except ValueError:
        return [], False


def walk_args(value, cwd):
    """Yield (kind, value, cwd) from typed argument fields (including JSON-encoded MCP strings)."""
    if isinstance(value, dict):
        local = next(
            (v for k, v in value.items() if key_name(k) in {'cwd', 'workingdirectory'} and isinstance(v, str)),
            None,
        )
        if local:
            cwd = resolve_path(local, cwd)
            yield 'cwd', local, cwd
        queries_val = value.get('queries')
        if isinstance(queries_val, str):
            queries_val = _parse_json_container(queries_val, cwd)
        if isinstance(queries_val, list):
            yield 'queries', queries_val, cwd
        for key, item in value.items():
            name = key_name(key)
            if name == 'queries':
                continue
            if name in JSON_CONTAINER_KEYS and isinstance(item, str):
                item = _parse_json_container(item, cwd)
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


def _strip_flag_prefix(value):
    if '=' in value and not value.startswith(('~', '/', '.')):
        return value.rsplit('=', 1)[-1]
    if value.startswith('-') and '=' in value:
        return value.rsplit('=', 1)[-1]
    return value


def _expand_braces(text, limit=32):
    results = [text]
    while len(results) < limit:
        next_results = []
        changed = False
        for item in results:
            match = BRACE_GROUP.search(item)
            if not match:
                next_results.append(item)
                continue
            changed = True
            prefix, suffix = item[:match.start()], item[match.end():]
            for alt in match[1].split(','):
                next_results.append(prefix + alt + suffix)
                if len(next_results) >= limit:
                    break
        results = next_results
        if not changed:
            break
    return results


def is_local_secret_path(value, cwd):
    raw = _strip_flag_prefix(value).strip()
    if not raw:
        return False
    for candidate in _expand_braces(raw):
        if not candidate:
            continue
        base_name = Path(candidate).name
        base_lower = base_name.lower()
        if base_lower.endswith('.example'):
            continue
        if any(ch in base_lower for ch in '*?['):
            if base_lower not in FULL_WILDCARD_NAMES and any(
                fnmatch.fnmatchcase(sample, base_lower) for sample in _LOCAL_SECRET_SAMPLES_LOWER
            ):
                return True
        if any(ch in candidate for ch in '*?[') and is_local_secret_name(base_name):
            return True
        try:
            path = resolve_path(candidate, cwd)
            if path.is_relative_to(ROOT) and is_local_secret_name(path.name):
                return True
        except (OSError, ValueError, RuntimeError):
            continue
    return False


def sensitive_outside(value, cwd):
    raw = _strip_flag_prefix(value).strip()
    if not raw:
        return False
    for candidate in _expand_braces(raw):
        if not candidate:
            continue
        try:
            path = resolve_path(candidate, cwd)
            if path.suffix.lower() in SENSITIVE_OUTSIDE_SUFFIXES and not path.is_relative_to(ROOT):
                return True
        except (OSError, ValueError, RuntimeError):
            continue
    return False


def _has_sensitive_suffix_pattern(text):
    for candidate in _expand_braces(text):
        lower = candidate.lower()
        if any(
            lower.endswith(ext) or (ext in lower and re.search(re.escape(ext) + r'(?:$|[^a-z0-9_])', lower))
            for ext in SENSITIVE_OUTSIDE_SUFFIXES
        ):
            return True
    return False


def _iter_inline_string_literals(code):
    for match in INLINE_STRING.finditer(code):
        lit = next((g for g in match.groups() if g is not None), '')
        if not lit:
            continue
        yield lit
        if '\\"' in lit or "\\'" in lit:
            unescaped = lit.replace('\\"', '"').replace("\\'", "'")
            for sub in INLINE_STRING.finditer(unescaped):
                sub_lit = next((g for g in sub.groups() if g is not None), '')
                if sub_lit:
                    yield sub_lit


def _raw_command_touches_secret_or_outside_vault(raw_command, cwd):
    for match in OUTSIDE_SENSITIVE_TOKEN.finditer(raw_command):
        if sensitive_outside(match[0], cwd):
            return '禁止访问仓库外的密码库、证书或密钥文件。'
    for lit in _iter_inline_string_literals(raw_command):
        if is_local_secret_path(lit, cwd):
            return '禁止读取或修改仓库内本机秘密文件（.env / .signing.env / key.properties / LocalSigning.xcconfig）；请查看 *.example 模板。'
        if sensitive_outside(lit, cwd):
            return '禁止访问仓库外的密码库、证书或密钥文件。'
    for rough in re.split(r"""[\s'"`;&|()<>]+""", raw_command):
        if not rough:
            continue
        if is_local_secret_path(rough, cwd):
            return '禁止读取或修改仓库内本机秘密文件（.env / .signing.env / key.properties / LocalSigning.xcconfig）；请查看 *.example 模板。'
        if sensitive_outside(rough, cwd):
            return '禁止访问仓库外的密码库、证书或密钥文件。'
    return ''


def inspect_search_queries(queries, cwd):
    for query in queries:
        if not isinstance(query, dict):
            continue
        q_cwd = cwd
        q_path = query.get('path')
        if isinstance(q_path, str) and q_path:
            if is_local_secret_path(q_path, cwd):
                return '禁止搜索本机秘密文件（.env / .signing.env / key.properties / LocalSigning.xcconfig）。'
            if sensitive_outside(q_path, cwd):
                return '禁止搜索仓库外的密码库、证书或密钥文件。'
            q_cwd = resolve_path(q_path, cwd)
        q_glob = query.get('glob')
        if isinstance(q_glob, str) and q_glob:
            if is_local_secret_path(q_glob, q_cwd):
                return '禁止通过 glob 匹配本机秘密文件。'
            if sensitive_outside(q_glob, q_cwd) or (
                not q_cwd.is_relative_to(ROOT) and _has_sensitive_suffix_pattern(q_glob)
            ):
                return '禁止在仓库外通过 glob 搜索密码库、证书或密钥文件。'
        q_pattern = query.get('pattern')
        q_type = str(query.get('type') or '')
        if isinstance(q_pattern, str) and q_pattern:
            if q_type in {'glob', 'fuzzy', ''}:
                if is_local_secret_path(q_pattern, q_cwd):
                    return '禁止通过文件模式搜索本机秘密文件。'
                if sensitive_outside(q_pattern, q_cwd):
                    return '禁止在仓库外搜索密码库、证书或密钥文件。'
            if q_type == 'git':
                for part in re.split(r'[\s:]+', q_pattern):
                    if part and (is_local_secret_path(part, q_cwd) or sensitive_outside(part, q_cwd)):
                        return '禁止通过 git 查询读取本机秘密或仓库外密钥文件。'
            if not q_cwd.is_relative_to(ROOT) and _has_sensitive_suffix_pattern(q_pattern):
                return '禁止在仓库外搜索密码库、证书或密钥后缀。'
            for match in OUTSIDE_SENSITIVE_TOKEN.finditer(q_pattern):
                if sensitive_outside(match[0], q_cwd):
                    return '禁止搜索仓库外的密码库、证书或密钥路径。'
    return ''


def adds_skip_or_ignore(value, cwd):
    """Return non-empty deny reason if edit/write introduces new test skip/ignore markers."""
    if isinstance(value, dict):
        fields = {key_name(k): v for k, v in value.items()}
        if isinstance(fields.get('cwd'), str):
            cwd = resolve_path(fields['cwd'], cwd)
        for json_key in ('arguments', 'edits', 'hunks'):
            if isinstance(fields.get(json_key), str):
                fields[json_key] = _parse_json_container(fields[json_key], cwd)
        path = fields.get('path')
        if isinstance(path, str):
            existing = resolve_path(path, cwd)
            rel_posix = (
                existing.relative_to(ROOT).as_posix()
                if existing.is_relative_to(ROOT)
                else Path(path).as_posix()
            )
            rule = test_skip_rule(rel_posix)
            if rule is not None:
                reason = rule[3]
                hunks = fields.get('hunks', fields.get('edits', []))
                if isinstance(hunks, list):
                    for hunk in hunks:
                        if isinstance(hunk, dict):
                            hfields = {key_name(k): v for k, v in hunk.items()}
                            if 'path' in hfields:
                                continue
                            old_h = hfields.get('target', hfields.get('oldstring', '')) or ''
                            new_h = hfields.get('replacement', hfields.get('newstring', ''))
                            if isinstance(new_h, str) and (
                                count_test_skips(rel_posix, new_h)
                                > count_test_skips(rel_posix, old_h if isinstance(old_h, str) else '')
                            ):
                                return reason
                old_top = fields.get('target', fields.get('oldstring', '')) or ''
                new_top = fields.get('replacement', fields.get('newstring'))
                if isinstance(new_top, str) and (
                    count_test_skips(rel_posix, new_top)
                    > count_test_skips(rel_posix, old_top if isinstance(old_top, str) else '')
                ):
                    return reason
                for key in ('create', 'content'):
                    if isinstance(fields.get(key), str):
                        old_file = ''
                        if existing.is_relative_to(ROOT) and existing.is_file() and not fields.get('append'):
                            old_file = existing.read_text(encoding='utf-8')
                        if count_test_skips(rel_posix, fields[key]) > count_test_skips(rel_posix, old_file):
                            return reason
        for key, item in value.items():
            if key_name(key) in {'arguments', 'edits', 'hunks'} and isinstance(item, str):
                item = _parse_json_container(item, cwd)
            if isinstance(item, (dict, list)):
                found = adds_skip_or_ignore(item, cwd)
                if found:
                    return found
    elif isinstance(value, list):
        for item in value:
            found = adds_skip_or_ignore(item, cwd)
            if found:
                return found
    return ''


def _resolve_cd_target(args, local):
    """Resolve effective target directory for a shell `cd` command."""
    idx = 0
    n = len(args)
    while idx < n:
        tok = args[idx]
        if tok == '--':
            idx += 1
            break
        if tok.startswith('-') and len(tok) > 1 and all(ch in 'LPe@' for ch in tok[1:]):
            idx += 1
            continue
        break
    if idx >= n:
        return resolve_path('~', local)
    target = args[idx]
    if target == '-':
        return local
    return resolve_path(target, local)


def _unwrap_command_with_cwd(tokens, cwd=ROOT):
    """Strip leading env assignments and transparent command wrappers.
    Returns (is_sudo, cmd_token, cmd_name, args, effective_cwd).
    """
    idx = 0
    n = len(tokens)
    seg_cwd = cwd
    while idx < n:
        tok = tokens[idx]
        if tok in {'{', '!', 'if', 'then', 'elif', 'else', 'do', 'while', 'until'} or ENV_ASSIGNMENT.match(tok):
            idx += 1
            continue
        name = Path(tok).name
        if name == 'sudo':
            return True, tok, 'sudo', tokens[idx + 1:], seg_cwd
        if name == 'env':
            env_idx = idx
            idx += 1
            has_split_string = False
            while idx < n:
                cur = tokens[idx]
                if ENV_ASSIGNMENT.match(cur) or cur in {'-i', '-0', '-v', '--null', '--ignore-environment', '--debug'}:
                    idx += 1
                elif cur in {'-S', '--split-string'} or cur.startswith('--split-string=') or (
                    cur.startswith('-') and not cur.startswith('--') and 'S' in cur[1:]
                ):
                    has_split_string = True
                    break
                elif cur in {'-C', '--chdir'} and idx + 1 < n:
                    seg_cwd = resolve_path(tokens[idx + 1], seg_cwd)
                    idx += 2
                elif cur.startswith('--chdir='):
                    seg_cwd = resolve_path(cur.split('=', 1)[1], seg_cwd)
                    idx += 1
                elif cur.startswith('-C') and len(cur) > 2:
                    seg_cwd = resolve_path(cur[2:], seg_cwd)
                    idx += 1
                elif cur in {'-u', '--unset', '-P', '-a', '--argv0'} and idx + 1 < n:
                    idx += 2
                elif cur.startswith(('--unset=', '--argv0=')) or (
                    cur.startswith('-') and not cur.startswith('--') and len(cur) > 2 and cur[1] in {'u', 'P', 'a'}
                ):
                    idx += 1
                elif cur == '--':
                    idx += 1
                    break
                elif cur.startswith('-'):
                    idx += 1
                else:
                    break
            if has_split_string:
                return False, tok, 'env', tokens[env_idx + 1:], seg_cwd
            continue
        if name == 'command':
            if idx + 1 < n and tokens[idx + 1] in {'-v', '-V'}:
                return False, tok, 'command', tokens[idx + 1:], seg_cwd
            idx += 1
            while idx < n and tokens[idx] in {'-p', '--'}:
                idx += 1
            continue
        if name == 'nice':
            idx += 1
            while idx < n:
                cur = tokens[idx]
                if cur in {'-n', '--adjustment'} and idx + 1 < n:
                    idx += 2
                elif (
                    cur.startswith('--adjustment=')
                    or (cur.startswith('-n') and len(cur) > 2 and cur[2:].lstrip('+-').isdigit())
                    or (cur.startswith('--') and len(cur) > 2 and cur[2:].isdigit())
                    or (len(cur) > 1 and cur[0] in '+-' and cur[1:].isdigit())
                ):
                    idx += 1
                elif cur == '--':
                    idx += 1
                    break
                else:
                    break
            continue
        if name == 'exec':
            idx += 1
            while idx < n:
                cur = tokens[idx]
                if cur == '-a' and idx + 1 < n:
                    idx += 2
                elif cur == '--':
                    idx += 1
                    break
                elif cur.startswith('-'):
                    idx += 1
                else:
                    break
            continue
        if name in {'nohup', 'time', 'builtin'}:
            idx += 1
            while idx < n:
                cur = tokens[idx]
                if cur == '--':
                    idx += 1
                    break
                if cur.startswith('-'):
                    idx += 1
                else:
                    break
            continue
        if name == 'fenv' and idx + 2 <= n and tokens[idx + 1] == 'exec':
            idx += 2
            if idx < n and tokens[idx] == '--':
                idx += 1
            continue
        if name == 'xcrun':
            idx += 1
            while idx < n and tokens[idx] in {'-sdk', '--sdk'} and idx + 1 < n:
                idx += 2
            continue
        return False, tok, name, tokens[idx + 1:], seg_cwd
    return False, '', '', [], seg_cwd


def _unwrap_command(tokens):
    """Strip leading env assignments and transparent command wrappers.
    Returns (is_sudo, cmd_token, cmd_name, args).
    """
    return _unwrap_command_with_cwd(tokens, ROOT)[:4]


def _parse_subcommand(tool, args, cwd=ROOT):
    """Table-driven subcommand extractor for git, flutter, and adb."""
    spec = SUBCOMMAND_SPECS[tool]
    opts_with_value = spec['opts_with_value']
    attached_prefixes = spec['attached_prefixes']
    cwd_opt = spec.get('cwd_opt')
    cmd_cwd = cwd
    idx = 0
    n = len(args)
    while idx < n:
        tok = args[idx]
        if tok == '--':
            idx += 1
            return (args[idx], args[idx + 1:], cmd_cwd) if idx < n else ('', [], cmd_cwd)
        if tok in opts_with_value:
            if cwd_opt and tok == cwd_opt and idx + 1 < n:
                cmd_cwd = resolve_path(args[idx + 1], cmd_cwd)
            idx += 2
            continue
        if cwd_opt and tok.startswith(cwd_opt) and len(tok) > len(cwd_opt):
            cmd_cwd = resolve_path(tok[len(cwd_opt):], cmd_cwd)
            idx += 1
            continue
        if attached_prefixes and tok.startswith(attached_prefixes):
            idx += 1
            continue
        if tok.startswith('-'):
            idx += 1
            continue
        return tok, args[idx + 1:], cmd_cwd
    return '', [], cmd_cwd


def _is_forbidden_staging_target(raw_target, cwd):
    candidate = raw_target.strip()
    if not candidate:
        return False
    if is_local_secret_path(candidate, cwd) or sensitive_outside(candidate, cwd):
        return True
    if _has_sensitive_suffix_pattern(candidate):
        return True
    try:
        path = resolve_path(candidate, cwd)
        if path.suffix.lower() in SENSITIVE_OUTSIDE_SUFFIXES:
            return True
        if path == (ROOT / 'test-vaults') or path.is_relative_to(ROOT / 'test-vaults'):
            return True
    except (OSError, ValueError, RuntimeError):
        return False
    return False


def _git_staging_guard(subcmd, subargs, git_cwd):
    """Return ('deny'|'force_ask'|'', reason) for git add / git commit."""
    if subcmd == 'add':
        has_force = False
        has_broad = False
        after_double_dash = False
        for tok in subargs:
            if not after_double_dash and tok == '--':
                after_double_dash = True
                continue
            if not after_double_dash and tok.startswith('-'):
                if tok in {'-f', '--force'} or (not tok.startswith('--') and 'f' in tok[1:]):
                    has_force = True
                if tok in {'-A', '--all', '-u', '--update'}:
                    has_broad = True
                continue
            if tok in {'.', './'}:
                has_broad = True
            if _is_forbidden_staging_target(tok, git_cwd):
                return ('deny', f'禁止暂存本机秘密、签名密钥或密码库文件（{tok}）。')
        if has_force and has_broad:
            return ('deny', '禁止使用 git add -f 全量暂存，防止将 gitignore 中的本机秘密纳入版本控制。')
        return ('', '')

    if subcmd == 'commit':
        include_unstaged = False
        skip_next = False
        after_double_dash = False
        opts_with_arg = {
            '-m', '--message', '-F', '--file', '-c', '-C', '--reuse-message',
            '--reedit-message', '--fixup', '--squash', '--author', '--date',
            '-u', '--untracked-files', '--cleanup', '-S', '--gpg-sign',
        }
        for tok in subargs:
            if skip_next:
                skip_next = False
                continue
            if not after_double_dash and tok == '--':
                after_double_dash = True
                continue
            if not after_double_dash and tok.startswith('-'):
                if tok in opts_with_arg:
                    skip_next = True
                elif tok == '--all':
                    include_unstaged = True
                elif not tok.startswith('--'):
                    short = tok[1:]
                    if 'm' in short or 'F' in short or 'C' in short or 'c' in short:
                        # If m/F/C/c is the last char of combined short options, next token is its argument.
                        if short[-1] in {'m', 'F', 'C', 'c'}:
                            skip_next = True
                        short_flags = re.sub(r'[mFCc].*$', '', short)
                    else:
                        short_flags = short
                    if 'a' in short_flags:
                        include_unstaged = True
                continue
            if _is_forbidden_staging_target(tok, git_cwd):
                return ('deny', f'禁止直接提交本机秘密、签名密钥或密码库文件（{tok}）。')

        diff_cmds = [['git', 'diff', '--cached', '--name-only', '-z']]
        if include_unstaged:
            diff_cmds.append(['git', 'diff', '--name-only', '-z'])
        for cmd in diff_cmds:
            try:
                proc = subprocess.run(
                    cmd,
                    cwd=git_cwd,
                    capture_output=True,
                    text=True,
                    timeout=1.5,
                    check=False,
                )
            except (OSError, subprocess.TimeoutExpired):
                return ('force_ask', '无法校验 Git 暂存区是否含敏感文件，提交需要用户确认。')
            if proc.returncode != 0:
                return ('force_ask', '无法读取 Git 暂存区列表，提交需要用户确认。')
            entries = proc.stdout.split('\0') if '\0' in proc.stdout else proc.stdout.splitlines()
            for entry in entries:
                item = entry.strip()
                if item and _is_forbidden_staging_target(item, git_cwd):
                    return (
                        'deny',
                        f'暂存区包含禁止提交的敏感文件或密码库（{item}）；请先运行 git restore --staged 移除。',
                    )
    return ('', '')


def _deletes_protected_path(tokens, cwd):
    after_double_dash = False
    for token in tokens:
        if not after_double_dash and token == '--':
            after_double_dash = True
            continue
        if not after_double_dash and token.startswith('-'):
            continue
        path = resolve_path(token, cwd)
        if path == ROOT:
            return True
        if path.is_relative_to(ROOT):
            parts = path.relative_to(ROOT).parts
            if parts and parts[0] in PROTECTED_PATHS:
                return True
    return False


def _make_targets_and_dir(args, cwd):
    make_cwd = cwd
    targets = []
    idx = 0
    n = len(args)
    opts_with_value = {'-C', '--directory', '-f', '--file', '--makefile', '-W', '-o', '-I'}
    while idx < n:
        tok = args[idx]
        if tok in opts_with_value:
            if tok in {'-C', '--directory'} and idx + 1 < n:
                make_cwd = resolve_path(args[idx + 1], make_cwd)
            idx += 2
            continue
        if tok == '-j' and idx + 1 < n and args[idx + 1].isdigit():
            idx += 2
            continue
        if tok.startswith(('--directory=', '--file=', '--makefile=')):
            if tok.startswith('--directory='):
                make_cwd = resolve_path(tok.split('=', 1)[1], make_cwd)
            idx += 1
            continue
        if tok.startswith('-') or '=' in tok:
            idx += 1
            continue
        targets.append(tok)
        idx += 1
    return targets, make_cwd


def _is_special_macos_tool(path_str, cwd):
    try:
        resolved = resolve_path(path_str, cwd)
    except (OSError, ValueError, RuntimeError):
        return False
    return resolved in {
        (ROOT / 'tools/macos/chrome_host.py').resolve(),
        (ROOT / 'tools/macos/uninstall.sh').resolve(),
    }


def command_requires_ask(tokens, cwd):
    is_sudo, cmd_token, name, args = _unwrap_command(tokens)
    if is_sudo:
        return 'sudo 需要用户确认。'
    if not name:
        return ''
    if _is_special_macos_tool(cmd_token, cwd):
        return '执行安装、卸载或 Chrome 宿主登记脚本需要用户确认。'
    if name in {'install', 'uninstall', 'installer'} or name == 'uninstall.sh':
        return '安装或卸载需要用户确认。'
    if name in {'sh', 'bash', 'zsh', 'dash', 'ksh'}:
        for arg in args:
            if arg.startswith('-'):
                continue
            if _is_special_macos_tool(arg, cwd):
                return '执行卸载或宿主登记脚本需要用户确认。'
            break
    if name.startswith('python'):
        idx = 0
        while idx < len(args):
            tok = args[idx]
            if tok in {'-m', '-W', '-X'} and idx + 1 < len(args):
                idx += 2
                continue
            if tok.startswith('-'):
                idx += 1
                continue
            if _is_special_macos_tool(tok, cwd):
                return '执行 Chrome 宿主登记脚本需要用户确认。'
            break
    if name == 'defaults' and any(t in {'write', 'delete', 'import'} for t in args):
        return '修改系统设置需要用户确认。'
    if name == 'networksetup' and any(t.startswith(('-set', '-create', '-delete', '-add', '-remove')) for t in args):
        return '修改网络设置需要用户确认。'
    if name == 'security':
        sub = next((t for t in args if not t.startswith('-')), '')
        if (
            sub.startswith(('add-', 'delete-', 'set-', 'create-', 'import', 'unlock-', 'lock-', 'remove-', 'trust-settings-import'))
            or (sub == 'authorizationdb' and any(t in {'write', 'remove'} for t in args))
            or (sub in {'list-keychains', 'default-keychain'} and '-s' in args)
        ):
            return '修改 Keychain 需要用户确认。'
    if name == 'flutter':
        sub, _, _ = _parse_subcommand('flutter', args)
        if sub in {'run', 'install'}:
            return '启动或安装应用需要用户确认。'
    if name == 'adb':
        sub, subargs, _ = _parse_subcommand('adb', args)
        if sub in {'install', 'install-multiple', 'install-multi-package', 'uninstall'}:
            return '安装或卸载 Android 应用需要用户确认。'
        if sub == 'shell' and re.search(r'\bam\s+start(?:service|-activity)?\b', ' '.join(subargs)):
            return '启动 Android 应用需要用户确认。'
    if name == 'make':
        targets, _ = _make_targets_and_dir(args, cwd)
        if any(t in ASK_MAKE_TARGETS for t in targets):
            return '应用验收、安装卸载或主机登记需要用户确认。'
    if name == 'open' and any(
        t in {'-a', '-b'}
        or (t.startswith(('-a', '-b')) and len(t) > 2 and not t.startswith('--'))
        or t.lower().rstrip('/').endswith(('.app', '.pkg'))
        for t in args
    ):
        return '启动应用或打开安装包需要用户确认。'
    if name == 'git':
        subcmd, subargs, git_cwd = _parse_subcommand('git', args, cwd)
        global_len = len(args) - (1 + len(subargs) if subcmd else 0)
        g_idx = 0
        while g_idx < global_len:
            gtok = args[g_idx]
            if gtok in {'-c', '--config-env'} and g_idx + 1 < global_len:
                if args[g_idx + 1].lstrip().lower().startswith('alias.'):
                    return '通过 git -c 定义别名执行命令需要用户确认。'
                g_idx += 2
                continue
            if gtok.startswith('-c') and len(gtok) > 2:
                if gtok[2:].lstrip().lower().startswith('alias.'):
                    return '通过 git -c 定义别名执行命令需要用户确认。'
            elif gtok.startswith('--config-env='):
                if gtok[len('--config-env='):].lstrip().lower().startswith('alias.'):
                    return '通过 git -c 定义别名执行命令需要用户确认。'
            g_idx += 1
        if subcmd == 'rm' and _deletes_protected_path(subargs, git_cwd):
            return '删除受保护仓库文件需要用户确认。'
        if subcmd in {'push', 'send-pack'}:
            return '推送到远端仓库需要用户确认。'
        if (
            (subcmd == 'reset' and '--hard' in subargs)
            or (subcmd == 'clean' and any(t == '--force' or (t.startswith('-') and not t.startswith('--') and 'f' in t[1:]) for t in subargs))
            or (subcmd == 'checkout' and any(t in {'.', './'} for t in subargs))
            or (subcmd == 'restore' and any(t in {'.', './'} for t in subargs))
            or (subcmd == 'branch' and any(t == '-D' or (t.startswith('-') and not t.startswith('--') and 'D' in t[1:]) for t in subargs))
            or (subcmd == 'stash' and subargs[:1] in (['drop'], ['clear']))
        ):
            return '破坏性 Git 操作需要用户确认。'
    if name in {'rm', 'unlink'} and _deletes_protected_path(args, cwd):
        return '删除受保护仓库文件需要用户确认。'

    mutation = name in {'cp', 'mv', 'rm', 'mkdir', 'ditto', 'rsync', 'tee', 'ln', 'touch'} or any('>' in t for t in tokens)
    if mutation:
        for tok in tokens:
            if tok.startswith('-') or tok in {'>', '>>', '1>', '1>>', '2>', '2>>', '&>'}:
                continue
            cleaned = tok.lstrip('>')
            if not cleaned:
                continue
            try:
                if is_applications_path(cleaned, cwd):
                    return '写入 /Applications 需要用户确认。'
            except (OSError, ValueError, RuntimeError):
                continue
    return ''


def _extract_inline_codes(tokens):
    """Yield ('shell'|'script', inline_code) for inline interpreter flags (-c / -e / -p) and env -S / eval."""
    _, _, name, args = _unwrap_command(tokens)
    if name == 'eval':
        eval_args = args[1:] if args and args[0] == '--' else args
        if eval_args:
            yield 'shell', ' '.join(eval_args)
        return
    if name == 'env':
        idx = 0
        while idx < len(args):
            tok = args[idx]
            if tok == '--':
                break
            if tok in {'-S', '--split-string'} and idx + 1 < len(args):
                tail = ' '.join(args[idx + 2:])
                yield 'shell', f'{args[idx + 1]} {tail}'.strip()
                return
            if tok.startswith('--split-string='):
                tail = ' '.join(args[idx + 1:])
                yield 'shell', f'{tok.split("=", 1)[1]} {tail}'.strip()
                return
            if tok.startswith('-') and not tok.startswith('--') and 'S' in tok[1:]:
                s_pos = tok.find('S', 1)
                if s_pos == len(tok) - 1 and idx + 1 < len(args):
                    tail = ' '.join(args[idx + 2:])
                    yield 'shell', f'{args[idx + 1]} {tail}'.strip()
                elif s_pos < len(tok) - 1:
                    tail = ' '.join(args[idx + 1:])
                    yield 'shell', f'{tok[s_pos + 1:]} {tail}'.strip()
                return
            if tok in {'-u', '--unset', '-C', '--chdir', '-P', '-a', '--argv0'} and idx + 1 < len(args):
                idx += 2
                continue
            idx += 1
        return
    if name in {'sh', 'bash', 'zsh', 'dash', 'ksh'}:
        for idx, tok in enumerate(args):
            if tok == '--':
                break
            if (
                tok == '-c'
                or (tok.startswith('-') and not tok.startswith('--') and 'c' in tok[1:])
            ) and idx + 1 < len(args):
                yield 'shell', args[idx + 1]
                return
        return

    if name.startswith('python'):
        idx = 0
        while idx < len(args):
            tok = args[idx]
            if tok in {'--', '-m'}:
                break
            if tok in {'-W', '-X', '--check-hash-based-pycs'}:
                idx += 2
                continue
            if tok.startswith('-') and not tok.startswith('--'):
                short = tok[1:]
                c_pos = short.find('c')
                if c_pos != -1 and all(ch in 'bBdEhiIOqsSuvVx' for ch in short[:c_pos]):
                    if c_pos == len(short) - 1 and idx + 1 < len(args):
                        yield 'script', args[idx + 1]
                    elif c_pos < len(short) - 1:
                        yield 'script', short[c_pos + 1:]
                    return
                idx += 1
                continue
            break
        return

    if name in {'node', 'nodejs'}:
        idx = 0
        while idx < len(args):
            tok = args[idx]
            if tok == '--':
                break
            if tok in {'-e', '--eval', '-p', '--print'} and idx + 1 < len(args):
                yield 'script', args[idx + 1]
                idx += 2
                continue
            if tok.startswith(('--eval=', '--print=')):
                yield 'script', tok.split('=', 1)[1]
                idx += 1
                continue
            if tok in {'-r', '--require', '--import', '--loader'} and idx + 1 < len(args):
                idx += 2
                continue
            if tok.startswith('-') and not tok.startswith('--'):
                short = tok[1:]
                ep_positions = [pos for pos, ch in enumerate(short) if ch in {'e', 'p'}]
                if ep_positions and all(ch in 'ceip' for ch in short[:ep_positions[0]]):
                    pos = ep_positions[-1]
                    if pos == len(short) - 1 and idx + 1 < len(args):
                        yield 'script', args[idx + 1]
                        idx += 2
                        continue
                    if pos < len(short) - 1:
                        yield 'script', short[pos + 1:]
                        idx += 1
                        continue
                idx += 1
                continue
            break
        return

    if name in {'perl', 'ruby'}:
        idx = 0
        while idx < len(args):
            tok = args[idx]
            if tok == '--':
                break
            if tok in {'-I', '-M', '-m', '-F', '-C', '-r', '-x'} and idx + 1 < len(args):
                idx += 2
                continue
            if tok.startswith('-') and not tok.startswith('--'):
                short = tok[1:]
                if short and short[0] in 'IMmFCrx':
                    idx += 1
                    continue
                e_positions = [pos for pos, ch in enumerate(short) if ch in {'e', 'E'}]
                if e_positions:
                    pos = e_positions[0]
                    if pos == len(short) - 1 and idx + 1 < len(args):
                        yield 'script', args[idx + 1]
                        idx += 2
                        continue
                    if pos < len(short) - 1:
                        yield 'script', short[pos + 1:]
                        idx += 1
                        continue
                idx += 1
                continue
            break
        return

    if name == 'osascript':
        idx = 0
        while idx < len(args):
            tok = args[idx]
            if tok == '--':
                break
            if tok == '-e' and idx + 1 < len(args):
                yield 'script', args[idx + 1]
                idx += 2
                continue
            if tok in {'-l', '-s'} and idx + 1 < len(args):
                idx += 2
                continue
            if tok.startswith('-'):
                idx += 1
                continue
            break


def _git_non_message_tokens(tokens, head_args, subcmd, subargs, local, git_cwd):
    """Yield (token, effective_cwd) for git command tokens, omitting pure -m/--message prose."""
    prefix_len = len(tokens) - len(head_args)
    for tok in tokens[:prefix_len]:
        yield tok, local

    global_len = len(head_args) - (1 + len(subargs) if subcmd else 0)
    cur_cwd = local
    idx = 0
    while idx < global_len:
        tok = head_args[idx]
        if tok == '-C' and idx + 1 < global_len:
            yield head_args[idx + 1], cur_cwd
            cur_cwd = resolve_path(head_args[idx + 1], cur_cwd)
            idx += 2
            continue
        if tok.startswith('-C') and len(tok) > 2:
            yield tok[2:], cur_cwd
            cur_cwd = resolve_path(tok[2:], cur_cwd)
            idx += 1
            continue
        yield tok, cur_cwd
        idx += 1

    after_double_dash = False
    idx = 0
    n = len(subargs)
    while idx < n:
        tok = subargs[idx]
        if not after_double_dash and tok == '--':
            after_double_dash = True
            idx += 1
            continue
        if not after_double_dash:
            if tok == '--message':
                idx += 2
                continue
            if tok.startswith('--message='):
                idx += 1
                continue
            if subcmd in GIT_MESSAGE_SUBCOMMANDS:
                if tok == '-m':
                    idx += 2
                    continue
                if tok.startswith('-m') and len(tok) > 2:
                    idx += 1
                    continue
                if (
                    tok.startswith('-')
                    and not tok.startswith('--')
                    and len(tok) > 2
                    and tok.endswith('m')
                    and all(ch in 'asnvquz' for ch in tok[1:-1])
                ):
                    idx += 2
                    continue
        yield tok, git_cwd
        idx += 1


def _token_touches_secret_or_outside(token, tok_cwd, *, is_git=False):
    candidates = [(token, tok_cwd)]
    if is_git:
        if token.startswith('-') and not token.startswith('--') and 'F' in token[1:]:
            f_pos = token.find('F', 1)
            if f_pos + 1 < len(token):
                candidates.append((token[f_pos + 1:], tok_cwd))
        if ':' in token and not token.startswith(('http://', 'https://', 'ssh://', 'git://', 'file://')):
            rev_path = token.rsplit(':', 1)[-1]
            if rev_path:
                candidates.append((rev_path, ROOT))
                candidates.append((rev_path, tok_cwd))
    for cand, cand_cwd in candidates:
        if is_local_secret_path(cand, cand_cwd):
            return '禁止通过命令访问本机秘密文件（.env / .signing.env / key.properties / LocalSigning.xcconfig）；请改为查看 *.example 模板。'
        if sensitive_outside(cand, cand_cwd):
            return '禁止访问仓库外的密码库、证书或密钥文件。'
    return ''


def _segment_combines_outside_dir_and_sensitive_glob(tokens, local):
    has_outside_dir = False
    has_sensitive_glob = False
    for tok in tokens:
        val = _strip_flag_prefix(tok)
        if not val or tok in {'-name', '-iname', '-path', '-g', '--glob'}:
            continue
        if _has_sensitive_suffix_pattern(val) and any(ch in val for ch in '*?['):
            has_sensitive_glob = True
        if val.startswith(('~', '/', '..')):
            try:
                resolved = resolve_path(val, local)
                if not resolved.is_relative_to(ROOT) and not str(resolved).startswith(('/dev/', '/usr/', '/bin/', '/sbin/')):
                    has_outside_dir = True
            except (OSError, ValueError, RuntimeError):
                continue
    return has_outside_dir and has_sensitive_glob


def _evaluate_command(command_str, local, depth=0):
    """Return (deny_reason, ask_reason)."""
    if depth > 4:
        return ('', '嵌套 Shell 层数过深，需要用户确认。')

    ask_reason = ''
    if _has_shell_substitution(command_str):
        deny = _raw_command_touches_secret_or_outside_vault(command_str, local)
        if deny:
            return (deny, '')
        ask_reason = '命令包含子命令替换，需要用户确认。'

    segments, ok = shell_segments(command_str)
    if not ok:
        deny = _raw_command_touches_secret_or_outside_vault(command_str, local)
        if deny:
            return (deny, '')
        return ('', ask_reason or '无法安全解析复杂 Shell 语法，需要用户确认。')

    for tokens in segments:
        if not tokens:
            continue
        _, _, head_name, head_args, seg_cwd = _unwrap_command_with_cwd(tokens, local)
        if head_name == 'cd':
            local = _resolve_cd_target(head_args, seg_cwd)
            seg_cwd = local

        if head_name == 'git':
            subcmd, subargs, git_cwd = _parse_subcommand('git', head_args, seg_cwd)
            decision_kind, git_reason = _git_staging_guard(subcmd, subargs, git_cwd)
            if decision_kind == 'deny':
                return (git_reason, '')
            if decision_kind == 'force_ask':
                ask_reason = ask_reason or git_reason
            inspectable = list(_git_non_message_tokens(tokens, head_args, subcmd, subargs, seg_cwd, git_cwd))
            for tok, tok_cwd in inspectable:
                deny = _token_touches_secret_or_outside(tok, tok_cwd, is_git=True)
                if deny:
                    return (deny, '')
            non_msg_tokens = [tok for tok, _ in inspectable]
            if not git_cwd.is_relative_to(ROOT) and any(_has_sensitive_suffix_pattern(t) for t in non_msg_tokens):
                return ('禁止在仓库外目录访问或通配密码库与密钥文件。', '')
            if _segment_combines_outside_dir_and_sensitive_glob(non_msg_tokens, git_cwd):
                return ('禁止在仓库外搜索或通配密码库、证书或密钥文件。', '')
        else:
            for token in tokens:
                deny = _token_touches_secret_or_outside(token, seg_cwd)
                if deny:
                    return (deny, '')
            if not seg_cwd.is_relative_to(ROOT) and any(_has_sensitive_suffix_pattern(t) for t in tokens):
                return ('禁止在仓库外目录访问或通配密码库与密钥文件。', '')
            if _segment_combines_outside_dir_and_sensitive_glob(head_args, seg_cwd):
                return ('禁止在仓库外搜索或通配密码库、证书或密钥文件。', '')

        for inline_kind, inline_code in _extract_inline_codes(tokens):
            if inline_kind == 'shell':
                sub_deny, sub_ask = _evaluate_command(inline_code, seg_cwd, depth + 1)
                if sub_deny:
                    return (sub_deny, '')
                ask_reason = ask_reason or sub_ask
            elif inline_kind == 'script':
                for lit in _iter_inline_string_literals(inline_code):
                    if is_local_secret_path(lit, seg_cwd):
                        return ('禁止通过内联脚本读取本机秘密文件。', '')
                    if sensitive_outside(lit, seg_cwd):
                        return ('禁止通过内联脚本读取仓库外密码库或密钥文件。', '')
                deny = _raw_command_touches_secret_or_outside_vault(inline_code, seg_cwd)
                if deny:
                    return (deny, '')

        ask_reason = ask_reason or command_requires_ask(tokens, seg_cwd)
    return ('', ask_reason)


def evaluate(payload):
    if not isinstance(payload, dict):
        raise TypeError('PreToolUse payload must be a JSON object')
    tool = payload.get('toolCall', {})
    if not isinstance(tool, dict):
        raise TypeError('toolCall must be a JSON object')
    args = tool.get('args', {})
    if not isinstance(args, dict):
        raise TypeError('toolCall.args must be a JSON object')
    cwd = resolve_path(payload.get('cwd') or str(ROOT))
    tool_name = tool.get('name') or ''
    is_write_tool = tool_name in {'write_file', 'edit_file', 'mcp_agy-fast_fast_apply_edits'} or (
        tool_name == 'call_mcp_tool'
        and str(args.get('ToolName') or args.get('tool_name') or '') == 'apply_edits'
    )
    ask_reason = ''
    try:
        for kind, value, local in walk_args(args, cwd):
            if kind == 'cwd':
                if sensitive_outside(value, cwd):
                    return {'decision': 'deny', 'reason': '禁止将工作目录指向仓库外敏感文件。'}
            elif kind == 'queries':
                query_deny = inspect_search_queries(value, local)
                if query_deny:
                    return {'decision': 'deny', 'reason': query_deny}
            elif kind == 'path':
                if is_local_secret_path(value, local):
                    return {
                        'decision': 'deny',
                        'reason': '禁止读取或修改仓库内本机秘密文件（.env / .signing.env / key.properties / LocalSigning.xcconfig）；请查看 *.example 模板。',
                    }
                if sensitive_outside(value, local):
                    return {'decision': 'deny', 'reason': '禁止访问仓库外的密码库、证书或密钥文件。'}
                if is_write_tool and is_applications_path(value, local):
                    ask_reason = ask_reason or '写入 /Applications 需要用户确认。'
            elif kind == 'command':
                cmd_deny, cmd_ask = _evaluate_command(value, local)
                if cmd_deny:
                    return {'decision': 'deny', 'reason': cmd_deny}
                ask_reason = ask_reason or cmd_ask

        skip_deny = adds_skip_or_ignore(args, cwd)
        if skip_deny:
            return {'decision': 'deny', 'reason': skip_deny}
    except _JsonArgParseError as err:
        deny = _raw_command_touches_secret_or_outside_vault(err.raw_text, err.cwd)
        if deny:
            return {'decision': 'deny', 'reason': deny}
        return {'decision': 'force_ask', 'reason': '无法安全解析嵌套 JSON 工具参数，需要用户确认。'}
    return {'decision': 'force_ask', 'reason': ask_reason} if ask_reason else {'decision': 'allow'}


def main():
    try:
        result = evaluate(json.load(sys.stdin))
    except Exception as error:  # noqa: BLE001
        print(f'keeva pre hook: {type(error).__name__}', file=sys.stderr)
        result = {
            'decision': 'force_ask',
            'reason': f'安全预检无法解析工具调用输入（{type(error).__name__}），需要用户确认。',
        }
    print(json.dumps(result, ensure_ascii=False))


if __name__ == '__main__':
    main()
