# 架构与 UI 变更门禁

按本轮改动查阅 [第一原则](architecture-boundaries.md)、[UI 标准](../keeplune_ui/frontend/ui-standard.md) 和 [V1 规格](../../../docs/specification/Keelune_V1_SPEC.md)。构建、测试和启动遵循用户当前授权及 [AGENTS.md](../../../AGENTS.md)。

## 提交前 AI 审查

1. 暂存本次提交的范围，运行 `python3 scripts/review_first_principle.py snapshot` 获取快照 ID。
2. 当前会话用 `git diff --cached` 审查暂存差异，按下节核对受影响的路径。用 `git show :路径` 查看暂存源码，用 `git show HEAD:路径` 查基线和已批准规则。
3. 记录回执。修复审查发现的问题后，重新暂存、审查并记录。未通过时可用 `--verdict block` 留下结论。

   ```sh
   python3 scripts/review_first_principle.py record <快照ID> --reviewer codex --session <会话ID> --verdict pass --reason '<文件路径和判断依据>'
   ```

4. 执行 `git commit`。本地 Git 钩子用 HEAD 中的校验脚本核对实际索引树、HEAD 和合并父提交。内容或父提交改变后须重审。按路径提交、`-a` 和自动合并也以 Git 最终使用的索引为准。

每个克隆准备 Python 3，启用 `git config --local core.hooksPath .githooks`。在 Codex 或 DSH 信任项目 Hook 后，尝试提交时会检查当前会话的回执。DSH Desktop 使用 `dsh-codex-hooks` 读取 `.dsh/hooks.json`，回执来源填 `dsh`。其他工具填写实际来源和会话 ID。回执留在本地 Git 元数据，Git 只校验回执与快照，审查结论由当前会话负责。

## 按改动范围审查

| 改动 | 审查重点 |
| --- | --- |
| 文档、工具配置 | 目标、内容、链接及受影响的入口。 |
| UI | 与本轮确认的 [统一 HTML](../../../docs/design/reference/keelune-review.html) 对照，确认共享控件、受影响状态与正式入口。详见 [Flutter 验收参考](../../../.agents/skills/flutter-cross-platform-uiux/references/workflow-and-acceptance.md#keelune-ui-对照)。 |
| 业务与桥接 | 沿正式调用链找到 Rust 决定点，确认替换 UI 或增加平台可复用流程。给出至少一个对应的失败或撤销场景。迁移时核对旧入口、异常回退与事务合同。 |
| 产品规则 | 先单独提交用户已批准的决定、变化范围和仍适用的约束，再按 HEAD 中的决定实现。架构规则、门禁要求和既定安全约束继续适用。 |

## 记录证据

在提交说明和交付说明写明依据、改动位置、实际执行的检查及剩余缺口。区分设计确认、实现、实机核对和用户验收，按项目约定保留可复核的技术证据。

## 专项验证

- [第一原则专项核查](change-gate-verification.md) 收录全仓调用链审计、源码检查、17 组行为回归、平台证据和命令。
- [备份恢复合同](../../../docs/specification/backup-restore-lifecycle.md#跨平台备份事务与回归) 收录跨平台备份边界及 Windows 正式入口验收。
- GitHub 的 macOS 和 Windows 自动检查已停用。项目验证按授权通过各自的本地入口执行。
