#!/usr/bin/env python3
"""Stop hook: check changed files + lightweight repo-wide inventory/docs/secrets once on normal completion."""
import json
import subprocess
import sys

from post_tool_use import ROOT, run_fast_checks

if str(ROOT / 'tools') not in sys.path:
    sys.path.insert(0, str(ROOT / 'tools'))
import check_arch  # noqa: E402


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


def run_repo_checks(root=ROOT, *, include_inventory_and_docs=True):
    """Lightweight argument-free repo checks (inventory + tracked/staged secrets + docs)."""
    problems = []
    if include_inventory_and_docs:
        problems.extend(check_arch.check_inventory(root))
    problems.extend(check_arch.check_sensitive_files(root))
    if (root / '.git').exists():
        try:
            staged = subprocess.run(
                ['git', 'diff', '--cached', '--name-only'],
                cwd=root,
                capture_output=True,
                text=True,
                timeout=1.5,
                check=False,
            )
            if staged.returncode == 0:
                staged_rels = [line.strip() for line in staged.stdout.splitlines() if line.strip()]
                problems.extend(check_arch.check_sensitive_files(root, rel_paths=staged_rels))
        except (OSError, subprocess.TimeoutExpired):
            pass
    if include_inventory_and_docs:
        problems.extend(check_arch.check_docs(root))
    # Preserve order while deduplicating.
    deduped = list(dict.fromkeys(problems))
    return ['repository 检查失败：\n' + '\n'.join(deduped)[:3000]] if deduped else []


def evaluate(payload):
    if (
        not isinstance(payload, dict)
        or payload.get('terminationReason') != 'NO_TOOL_CALL'
        or payload.get('continuationActive')
        or payload.get('error')
        or payload.get('fullyIdle') is False
    ):
        return {'decision': 'allow'}
    try:
        result = subprocess.run(
            ['git', 'status', '--porcelain', '-z', '--untracked-files=all'],
            cwd=ROOT,
            capture_output=True,
            text=True,
            timeout=2,
            check=False,
        )
    except (OSError, subprocess.TimeoutExpired):
        return {'decision': 'continue', 'reason': '无法获取改动文件。请手动运行快速检查并说明结果。'}
    if result.returncode:
        return {'decision': 'continue', 'reason': '无法获取改动文件。请手动运行快速检查并说明结果。'}
    paths = changed_paths(result.stdout)
    check_arch_path = (ROOT / 'tools/check_arch.py').resolve()
    full_arch_already_ran = any(p.resolve() == check_arch_path for p in paths)
    repo_failures = (
        run_repo_checks(ROOT, include_inventory_and_docs=False)
        if full_arch_already_ran
        else run_repo_checks(ROOT)
    )
    failures = [
        *run_fast_checks(paths, include_tokens=True),
        *repo_failures,
    ]
    if failures:
        return {
            'decision': 'continue',
            'reason': '快速检查未通过。请修复或说明缺口。\n' + '\n'.join(failures)[:1900],
        }
    return {'decision': 'allow'}


def main():
    try:
        result = evaluate(json.load(sys.stdin))
    except Exception as error:  # noqa: BLE001
        print(f'keelune stop hook: {type(error).__name__}', file=sys.stderr)
        result = {'decision': 'allow'}
    print(json.dumps(result, ensure_ascii=False))


if __name__ == '__main__':
    main()
