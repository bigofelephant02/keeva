#!/usr/bin/env python3
"""SessionStart hook: inject concise keelune-mode playbook routing instructions."""
import json
import sys

ROUTING_MESSAGE = (
    '[keelune-mode 路由] 当任务涉及跨文件修改、改变跨模块调用签名、架构或分层决策、界面改动、'
    '根因未知的 Bug 或性能问题时，先用 read_file 完整读取 .agents/skills/keelune-mode/SKILL.md '
    '并按匹配剧本推进；单文件局部小改或纯问答直接执行并在真实产物上验证。所有用户指令与 AGENTS.md 优先。'
)


def evaluate(payload):
    if not isinstance(payload, dict):
        raise TypeError('SessionStart payload must be a JSON object')
    return {
        'injectSteps': [
            {
                'systemMessage': {
                    'systemMessage': ROUTING_MESSAGE,
                },
            },
        ],
    }


def main():
    try:
        result = evaluate(json.load(sys.stdin))
    except Exception as error:  # noqa: BLE001
        print(f'keelune session_start hook: {type(error).__name__}', file=sys.stderr)
        result = {}
    print(json.dumps(result, ensure_ascii=False))


if __name__ == '__main__':
    main()
