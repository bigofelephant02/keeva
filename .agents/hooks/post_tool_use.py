#!/usr/bin/env python3
"""Read-only targeted checks after edit_file, write_file, and safe apply_edits. Success never replaces tool output."""
import json
import subprocess
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
if str(ROOT / 'tools') not in sys.path:
    sys.path.insert(0, str(ROOT / 'tools'))
from check_arch import ARCH_PATHS  # noqa: E402

CHECK_TIMEOUT = 5
SELF_TEST_TIMEOUT = 20
TOKEN_FILES = frozenset({
    'design/tokens.json',
    'design/keeva-review.html',
    'extensions/chrome/ui.css',
    'extensions/chrome/brand.png',
    'app/lib/theme/tokens.g.dart',
    'app/lib/ui/glyphs.g.dart',
    'app/macos/Runner/SettingsWindowTokens.g.swift',
    'extensions/chrome/ui_assets.g.js',
})


def _parse_json_value(value):
    if not isinstance(value, str):
        return value
    try:
        return json.loads(value)
    except ValueError:
        return None


def _unwrap_apply_edits_args(tool_name, args):
    """Return effective apply_edits args dict if safe to post-check, else None.

    Skip dryRun (nothing written) and verify/bestEffort/diff (overwriteResult would hide
    important verification output, partial failures, or diffs). Stop hook still catches them.
    """
    if not isinstance(args, dict):
        return None
    if tool_name == 'call_mcp_tool':
        mcp_tool = args.get('ToolName', args.get('toolName'))
        server = args.get('ServerName', args.get('serverName'))
        if mcp_tool != 'apply_edits':
            return None
        if server is not None and server != 'agy-fast_fast':
            return None
        inner = _parse_json_value(args.get('Arguments', args.get('arguments')))
        if not isinstance(inner, dict):
            return None
        args = inner
    elif tool_name != 'mcp_agy-fast_fast_apply_edits':
        return None

    if args.get('dryRun') or args.get('verify') or args.get('bestEffort') or args.get('diff'):
        return None
    return args


def edited_paths(args, cwd=ROOT):
    """Extract edit destinations, not paths mentioned inside replacement text."""
    if not isinstance(args, dict):
        return []
    cwd = Path(args.get('cwd') or cwd).expanduser()
    if not cwd.is_absolute():
        cwd = ROOT / cwd

    raw_paths = []
    value = args.get('Path', args.get('path'))
    if isinstance(value, str):
        raw_paths.append(value)

    edits = _parse_json_value(args.get('edits'))
    if isinstance(edits, list):
        for entry in edits:
            if isinstance(entry, dict):
                entry_path = entry.get('path', entry.get('Path'))
                if isinstance(entry_path, str):
                    raw_paths.append(entry_path)

    resolved = []
    seen = set()
    for item in raw_paths:
        path = Path(item).expanduser()
        full = (path if path.is_absolute() else cwd / path).resolve()
        if full not in seen:
            seen.add(full)
            resolved.append(full)
    return resolved


def applicable_checks(paths, include_tokens=True):
    relative = sorted({
        p.resolve().relative_to(ROOT).as_posix()
        for p in paths
        if p.is_file() and p.resolve().is_relative_to(ROOT)
    })
    checks = []
    if include_tokens and any(p in TOKEN_FILES for p in relative):
        checks.append(('tokens', [sys.executable, '-B', 'tools/gen_tokens.py', '--check']))

    dart = [
        p for p in relative
        if p.startswith('app/lib/')
        and p.endswith('.dart')
        and not p.endswith(('.g.dart', '.freezed.dart'))
        and '/rust/' not in p
        and not Path(p).name.startswith('frb_generated')
    ]
    if 'tools/check_ui.py' in relative:
        checks.append(('ui', [sys.executable, '-B', 'tools/check_ui.py']))
    elif dart:
        checks.append(('ui', [sys.executable, '-B', 'tools/check_ui.py', *dart]))

    architecture = [
        p for p in relative
        if p.startswith(ARCH_PATHS)
        or p in {'Makefile', 'design/keeva-review.html'}
        or p.endswith('.md')
    ]
    if 'tools/check_arch.py' in relative:
        checks.append(('architecture', [sys.executable, '-B', 'tools/check_arch.py']))
    elif architecture:
        checks.append(('architecture', [sys.executable, '-B', 'tools/check_arch.py', *architecture]))

    if any(
        p.endswith('.py') and Path(p).parent.as_posix() in {'tools', '.agents/hooks'}
        for p in relative
    ):
        checks.append((
            'self-tests',
            [sys.executable, '-B', '-m', 'unittest', 'discover', '-s', 'tools', '-p', 'test_check_*.py'],
        ))
    return checks


def run_fast_checks(paths, include_tokens=True):
    failures = []
    for label, command in applicable_checks(paths, include_tokens=include_tokens):
        timeout = SELF_TEST_TIMEOUT if label == 'self-tests' else CHECK_TIMEOUT
        try:
            result = subprocess.run(
                command,
                cwd=ROOT,
                capture_output=True,
                text=True,
                timeout=timeout,
                check=False,
            )
            if result.returncode:
                diagnostic = (result.stdout + result.stderr).strip()[:3000]
                failures.append(f'{label} 检查失败（exit {result.returncode}）：\n{diagnostic}')
        except subprocess.TimeoutExpired:
            failures.append(f'{label} 检查超过 {timeout} 秒；请手动运行检查。')
        except OSError as error:
            failures.append(f'{label} 检查无法运行：{type(error).__name__}。')
    return failures


def evaluate(payload):
    if payload.get('error'):
        return {}
    tool = payload.get('toolCall', {})
    name = tool.get('name')
    raw_args = tool.get('args', {})
    if name in {'write_file', 'edit_file'}:
        effective_args = raw_args
    elif name in {'mcp_agy-fast_fast_apply_edits', 'call_mcp_tool'}:
        effective_args = _unwrap_apply_edits_args(name, raw_args)
        if effective_args is None:
            return {}
    else:
        return {}
    failures = run_fast_checks(edited_paths(effective_args, payload.get('cwd') or ROOT))
    if failures:
        return {
            'overwriteResult': (
                '工具已执行。后置检查失败。原工具结果未由 Hook 输入提供。\n'
                + '\n'.join(failures)[:1900]
            ),
        }
    return {}


def main():
    try:
        result = evaluate(json.load(sys.stdin))
    except (OSError, ValueError, TypeError, RuntimeError) as error:
        print(f'keeva post hook: {type(error).__name__}', file=sys.stderr)
        result = {}
    print(json.dumps(result, ensure_ascii=False))


if __name__ == '__main__':
    main()
