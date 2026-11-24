"""Prompt the invoking agent to review before running a Git commit."""
import json
import re
import subprocess
import sys

event = json.load(sys.stdin)
tool_input = event.get("tool_input") or {}
command = tool_input.get("command", tool_input.get("cmd", ""))
if isinstance(command, str) and re.search(r"\bgit\s+commit\b", command):
    session = event["session_id"]
    root = subprocess.check_output(
        ["git", "rev-parse", "--show-toplevel"], cwd=event["cwd"], text=True,
    ).strip()
    result = subprocess.run(
        ["python3", "-I", "scripts/review_first_principle.py", "check", "--session", session],
        cwd=root, capture_output=True,
    )
    if result.returncode:
        reason = (
            "在当前会话按 .trellis/spec/guides/change-gates.md 审查暂存快照，"
            "运行 python3 scripts/review_first_principle.py snapshot 获取快照 ID，"
            "审查后用 record 记录带文件依据的结论，再执行普通 git commit。"
            "会话 ID：" + session
        )
        if event.get("hook_event_name") == "tools/pre-execute":
            response = {"decision": "block", "reason": reason}
        else:
            response = {"hookSpecificOutput": {
                "hookEventName": "PreToolUse",
                "permissionDecision": "deny",
                "permissionDecisionReason": reason,
            }}
        print(json.dumps(response, ensure_ascii=False))
