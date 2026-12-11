#!/usr/bin/env python3
"""Read-only targeted checks. Success never replaces the tool result.

The host does not supply the original result. On check failure only, replace it
with an explicit diagnostic; this cannot preserve the original tool output.
"""
import json
import subprocess
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
sys.path.insert(0, str(ROOT / 'tools'))
from check_arch import ARCH_PATHS

CHECK_TIMEOUT = 3


def edited_paths(args, cwd=ROOT):
    """Extract edit destinations, not paths mentioned inside replacement text."""
    if not isinstance(args, dict):
        return []
    cwd = Path(args.get('cwd') or cwd).expanduser()
    if not cwd.is_absolute():
        cwd = ROOT / cwd
    paths = []
    value = args.get('Path', args.get('path'))
    if isinstance(value, str):
        path = Path(value).expanduser()
        paths.append((path if path.is_absolute() else cwd / path).resolve())
    for edit in args.get('edits', []):
        paths.extend(edited_paths(edit, cwd))
    return paths


def applicable_checks(paths, include_tokens=True):
    existing = sorted({p.resolve() for p in paths
                       if p.is_file() and p.resolve().is_relative_to(ROOT)})
    relative = [p.relative_to(ROOT).as_posix() for p in existing]
    checks = []
    if include_tokens and 'design/tokens.json' in relative:
        checks.append(('tokens', [sys.executable, '-B', 'tools/gen_tokens.py', '--check']))
    dart = [p for p in relative if p.startswith('app/lib/') and p.endswith('.dart')
            and not p.endswith(('.g.dart', '.freezed.dart')) and '/rust/' not in p
            and not Path(p).name.startswith('frb_generated')]
    if dart:
        checks.append(('ui', [sys.executable, '-B', 'tools/check_ui.py', *dart]))
    architecture = [p for p in relative if p.startswith(ARCH_PATHS)
                    or p in {'docs/architecture.md', 'crates/keelune_platform/tests/contract.rs'}]
    if architecture or 'tools/check_arch.py' in relative:
        checks.append(('architecture', [sys.executable, '-B', 'tools/check_arch.py', *architecture]))
    return checks


def run_fast_checks(paths, include_tokens=True):
    failures = []
    for label, command in applicable_checks(paths, include_tokens=include_tokens):
        try:
            result = subprocess.run(command, cwd=ROOT, capture_output=True, text=True,
                                    timeout=CHECK_TIMEOUT, check=False)
            if result.returncode:
                diagnostic = (result.stdout + result.stderr).strip()[:3000]
                failures.append(f'{label} 检查失败（exit {result.returncode}）：\n{diagnostic}')
        except subprocess.TimeoutExpired:
            failures.append(f'{label} 检查超过 {CHECK_TIMEOUT} 秒；请手动运行检查。')
        except OSError as error:
            failures.append(f'{label} 检查无法运行：{type(error).__name__}。')
    return failures


def evaluate(payload):
    if payload.get('error'):
        return {}
    tool = payload.get('toolCall', {})
    if tool.get('name') not in {'write_file', 'edit_file', 'mcp_agy-fast_fast_apply_edits'}:
        return {}
    failures = run_fast_checks(edited_paths(tool.get('args', {}), payload.get('cwd') or ROOT))
    if failures:
        return {'overwriteResult': '工具已执行。后置检查失败。原工具结果未由 Hook 输入提供。\n' + '\n'.join(failures)[:1900]}
    return {}


def main():
    try:
        result = evaluate(json.load(sys.stdin))
    except (OSError, ValueError, TypeError, RuntimeError) as error:
        print(f'keelune post hook: {type(error).__name__}', file=sys.stderr)
        result = {}
    print(json.dumps(result, ensure_ascii=False))


if __name__ == '__main__':
    main()
