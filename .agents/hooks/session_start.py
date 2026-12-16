#!/usr/bin/env python3
"""SessionStart hook: inject concise pstack routing instructions."""
import json
import sys

ROUTING_MESSAGE = (
    '[pstack 路由] 涉及多步骤改造、改接口或架构、界面改动、根因未知的 Bug 或性能问题时，'
    '先用 read_file 读取 .agents/skills/poteto-mode/SKILL.md（Antigravity 映射见 .agents/docs/harness/antigravity.md）；'
    '收到重复纠正或同类错误再犯时先读 .agents/skills/correct/SKILL.md。'
    'Keeva 业务边界、授权红线与沟通规范以 AGENTS.md 为准。'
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
        print(f'keeva session_start hook: {type(error).__name__}', file=sys.stderr)
        result = {}
    print(json.dumps(result, ensure_ascii=False))


if __name__ == '__main__':
    main()
