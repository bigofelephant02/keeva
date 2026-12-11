#!/usr/bin/env python3
"""Check existing changed files once, only on normal completion."""
import json
import subprocess
import sys
from pathlib import Path

from post_tool_use import ROOT, run_fast_checks


def changed_paths(status):
    """Parse porcelain -z, including destination/source pairs for renames."""
    fields = iter(status.split('\0'))
    paths = []
    for field in fields:
        if len(field) < 4:
            continue
        code, name = field[:2], field[3:]
        if 'R' in code or 'C' in code:
            next(fields, None)  # -z places the destination first.
        path = (ROOT / name).resolve()
        if path.is_relative_to(ROOT) and path.is_file():
            paths.append(path)
    return paths


def evaluate(payload):
    if (payload.get('terminationReason') != 'NO_TOOL_CALL'
            or payload.get('continuationActive') or payload.get('error')
            or payload.get('fullyIdle') is False):
        return {}
    try:
        result = subprocess.run(['git', 'status', '--porcelain', '-z', '--untracked-files=all'],
                                cwd=ROOT, capture_output=True, text=True, timeout=2, check=False)
    except (OSError, subprocess.TimeoutExpired):
        return {'decision': 'continue', 'reason': '无法获取改动文件。请手动运行快速检查并说明结果。'}
    if result.returncode:
        return {'decision': 'continue', 'reason': '无法获取改动文件。请手动运行快速检查并说明结果。'}
    failures = run_fast_checks(changed_paths(result.stdout), include_tokens=False)
    if failures:
        return {'decision': 'continue', 'reason': '快速检查未通过。请修复或说明缺口。\n' + '\n'.join(failures)[:1900]}
    return {}


def main():
    try:
        result = evaluate(json.load(sys.stdin))
    except (OSError, ValueError, TypeError, RuntimeError) as error:
        print(f'keelune stop hook: {type(error).__name__}', file=sys.stderr)
        result = {}
    print(json.dumps(result, ensure_ascii=False))


if __name__ == '__main__':
    main()
