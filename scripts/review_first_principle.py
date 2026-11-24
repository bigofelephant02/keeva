#!/usr/bin/env python3
"""Review the exact Git index selected by git commit, including --only commits."""
import argparse
import hashlib
import json
import os
from pathlib import Path
import subprocess
import sys
import tempfile


def git(*args):
    return subprocess.check_output(["git", *args], text=True).strip()


def parent():
    result = subprocess.run(["git", "rev-parse", "--verify", "--quiet", "HEAD"],
                            capture_output=True, text=True)
    if result.returncode not in (0, 1):
        raise RuntimeError("无法读取提交基线")
    return result.stdout.strip()


def unique_receipt_fields(pairs):
    fields = {}
    for key, value in pairs:
        if key in fields:
            raise ValueError("AI 审查结果包含重复字段")
        fields[key] = value
    return fields


def merge_parents():
    path = Path(git("rev-parse", "--path-format=absolute", "--git-path", "MERGE_HEAD"))
    try:
        return path.read_bytes()
    except FileNotFoundError:
        return None


def snapshot():
    base = parent()
    tree = git("write-tree")
    incoming = merge_parents()
    parents = incoming.decode("ascii").splitlines() if incoming else []
    candidate = {"parent": base, "tree": tree, "merge_parents": parents}
    candidate["id"] = hashlib.sha256(
        json.dumps(candidate, sort_keys=True).encode("utf-8")
    ).hexdigest()
    return candidate


def receipt_path():
    return Path(git("rev-parse", "--path-format=absolute", "--git-path",
                    "keelune-first-principle.json"))


def record(candidate_id, reviewer, session, verdict, reason):
    candidate = snapshot()
    if candidate["id"] != candidate_id:
        raise ValueError("暂存快照已变化，请重新审查")
    if not all(value.strip() for value in (reviewer, session, reason)):
        raise ValueError("请提供审查来源、会话和文件依据")
    receipt = {"snapshot": candidate, "reviewer": reviewer, "session": session,
               "verdict": verdict, "reason": reason}
    path = receipt_path()
    with tempfile.NamedTemporaryFile(mode="w", encoding="utf-8", dir=path.parent,
                                     delete=False) as output:
        temporary = Path(output.name)
        try:
            json.dump(receipt, output, ensure_ascii=False)
            output.close()
            temporary.replace(path)
        finally:
            temporary.unlink(missing_ok=True)


def review(expected_parent=None, expected_session=None):
    candidate = snapshot()
    if expected_parent is not None and candidate["parent"] != expected_parent:
        raise RuntimeError("读取审查脚本后提交基线已改变，请重新提交")
    try:
        receipt = json.loads(receipt_path().read_text(encoding="utf-8"),
                             object_pairs_hook=unique_receipt_fields)
    except FileNotFoundError:
        raise ValueError("缺少当前会话的审查回执，请先审查本次暂存快照") from None
    if not isinstance(receipt, dict) or receipt.get("snapshot") != candidate:
        raise ValueError("审查回执与本次实际提交不一致，请重新审查")
    for field in ("reviewer", "session", "reason"):
        if not isinstance(receipt.get(field), str) or not receipt[field].strip():
            raise ValueError("审查回执缺少来源、会话或依据")
    if expected_session is not None and receipt["session"] != expected_session:
        raise ValueError("审查回执来自其他会话，请在当前会话重新审查")
    if receipt.get("verdict") != "pass":
        raise ValueError("当前快照的审查未通过，请修正后重新审查")
    if snapshot() != candidate:
        raise RuntimeError("校验期间提交内容已改变，请重新提交")
    return 0


def main():
    # HEAD bootstrap passes a pinned parent directly, including the empty root.
    if len(sys.argv) == 2 and (not sys.argv[1] or
            len(sys.argv[1]) in (40, 64) and all(c in "0123456789abcdef" for c in sys.argv[1])):
        return review(sys.argv[1], expected_session=os.environ.get("CODEX_SESSION_ID") or None)
    parser = argparse.ArgumentParser(description=__doc__)
    commands = parser.add_subparsers(dest="command", required=True)
    commands.add_parser("snapshot")
    commands.add_parser("check").add_argument("--session")
    receipt = commands.add_parser("record")
    receipt.add_argument("snapshot_id")
    for key in ("reviewer", "session", "reason"):
        receipt.add_argument("--" + key, required=True)
    receipt.add_argument("--verdict", choices=("pass", "block"), required=True)
    args = parser.parse_args()
    if args.command == "snapshot":
        print(json.dumps(snapshot()))
    elif args.command == "check":
        return review(expected_session=args.session)
    else:
        record(args.snapshot_id, args.reviewer, args.session, args.verdict, args.reason)
    return 0


if __name__ == "__main__":
    try:
        sys.exit(main())
    except (OSError, ValueError, RuntimeError, subprocess.CalledProcessError) as error:
        print(f"First principle：{error}", file=sys.stderr)
        sys.exit(1)
