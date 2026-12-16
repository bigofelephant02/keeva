#!/usr/bin/env python3
"""SessionStart hook: inject concise keeva-mode inner-loop routing instructions."""
import json
import sys

ROUTING_MESSAGE = (
    '[keeva-mode 路由] 涉及多步骤改造、改接口或架构、界面改动、根因未知的 Bug 或性能问题时，'
    '先用 read_file 读取 .agents/skills/keeva-mode/SKILL.md；收到重复纠正或同类错误再犯时先读 .agents/skills/correct/SKILL.md。'
    '写文件前必须先说明目标、拟改文件与做法、验证命令；方案分叉或改架构边界/核心规范（未获批时）停下等确认，'
    '触碰 AGENTS.md 不可逆红线无条件停下确认；其余明确改动先说明再直接推进。所有用户指令与 AGENTS.md 优先。'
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
