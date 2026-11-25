# 架构与 UI 变更门禁

按本轮改动查阅 [第一原则](architecture-boundaries.md)、[UI 标准](../keeplune_ui/frontend/ui-standard.md) 和 [V1 规格](../product/v1.md)。构建、测试和启动遵循用户当前授权及 [AGENTS.md](../../../AGENTS.md)。

## 门禁分层

| 层 | 时机 | 入口 |
| --- | --- | --- |
| L0 | 每次提交，自动 | `.githooks/pre-commit`（`make check` 同款）、`.githooks/commit-msg` |
| L1 | 阶段/功能完成，AI 主动执行 | `make test` |
| L2 | 用户要求时 | `make release`、Release 构建、真机与互操作验收 |

L2 脚本归类：`verify_foundation.py`/`verify_release.py`（发布总门禁）、`verify_keepass*`/`verify_preservation` 等互操作脚本（KDBX 独立客户端）、`verify_mac_*`/`verify_enospc`/`verify_conflict`（真实沙箱与故障）。新增检查优先写成 L1 契约测试，不再新增 `verify_*_gui` 固定证据脚本。

每个克隆启用 `git config --local core.hooksPath .githooks`。AI 在提交前按下表自审暂存差异，结论写进提交说明，不另存回执。业务或桥接提交说明须包含：

```
Rust 决定点：<文件:函数，由谁判定>
失败场景：<或「撤销场景：」，对应测试名>
```

## 按改动范围审查

| 改动 | 审查重点 |
| --- | --- |
| 文档、工具配置 | 目标、内容、链接及受影响的入口。 |
| UI | 与本轮确认的 [统一 HTML](../../../docs/design/reference/keelune-review.html) 对照，确认共享控件、受影响状态与正式入口。详见 [Flutter 验收参考](../../../.agents/skills/flutter-cross-platform-uiux/references/workflow-and-acceptance.md#keelune-ui-对照)。 |
| 业务与桥接 | 沿正式调用链找到 Rust 决定点，确认替换 UI 或增加平台可复用流程。给出至少一个对应的失败或撤销场景。迁移时核对旧入口、异常回退与事务合同。 |
| 产品规则 | 先单独提交用户已批准的决定、变化范围和仍适用的约束，再按 HEAD 中的决定实现。架构规则、门禁要求和既定安全约束继续适用。 |

## 记录证据

在提交说明和交付说明写明依据、改动位置、实际执行的检查及剩余缺口。区分设计确认、实现、实机核对和用户验收，按项目约定保留可复核的技术证据。
