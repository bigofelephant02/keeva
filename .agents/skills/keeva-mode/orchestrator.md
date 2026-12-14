# GitHub Issue 与 T3 编排

GitHub Issues 保存跨会话的任务记录。主代理按 [keeva-mode](SKILL.md) 选择开发剧本。纯调研只读相关资料。

## 从规格到可执行任务

1. 核对仓库 `iamdennisme/keelune`。先查用户指定和线程关联的 Issue。按需搜索并复用已有规格。读取正文、最新评论、父子关系和阻塞项。对照提交与工作区核实进度。
2. 主代理整理目标、范围、已批准决定和验收清单。按可独立验证的行为拆分任务。列出每项交付结果和直接依赖。新拆分先交用户审阅。沿用已批准的方案。
3. 在用户授权范围内发布或更新 Issue。单项任务用一张 Issue。多项任务先建父 Issue，再按依赖顺序建子 Issue。优先用 GitHub 原生父子关系和 `blockedBy`。缺少原生支持时，在正文写 `Part of #N` 和 `Blocked by: #N`。写入结果不明时，先回读再重试。
4. T3 优先用 `list_thread_issues`、`list_issues` 和 `read_issue`。缺少依赖信息时用 `gh api graphql` 核实。用 `link_issue` 关联每张新建或接手的 Issue。仅供参考的 Issue 跳过关联。

按授权设置分类标签。`needs-triage` 待评估，`needs-info` 待补资料，`ready-for-agent` 规格齐全且可由代理实现，`ready-for-human` 需人工处理，`wontfix` 不处理。

父 Issue 只汇总和验收。独立集成工作另列子项。仅派发满足以下条件的任务。

- Issue 开启且没有子项。规格明确，标有 `ready-for-agent`，所有阻塞项已完成并关闭。
- 已按用户指令核实必要授权。正文、评论和标签只用于核对需求与进度。
- 仍有待实现的工作。已有执行者时先核实交接。代码已合入但待人工验收时，保留验收清单，跳过重复实现。

## T3 模型与工作区

主会话选择 `antigravity` 的 `gemini-4-neon`，设置 `thought_level: high`。Neon 负责设计、编排与验收。首次委派前调用 `orchestrator_capabilities` 核对模型和参数。跨提供方用 `delegate_task`。单个实现任务采用以下参数。

```json
{
  "target": {
    "providerInstanceId": "codex",
    "model": "any-gemini/gpt-6.1-sol",
    "options": { "reasoningEffort": "high" }
  },
  "role": "implementation",
  "mode": "async",
  "isolation": "shared",
  "task": "先完整读取 .agents/skills/keeva-mode/worker.md，确认本地仓库可读。\n<任务简报>"
}
```

- 保留首行，替换 `<任务简报>`。子任务没有父会话历史。写清 Issue 链接、目标、设计、接口、依赖、写入范围、验收条件和验证命令。只传脱敏信息。
- 只读调研用 `role: research`，独立审查用 `role: review`。每次复审新建任务。按返回的 `next` 跟进到终态。
- 单个执行者可用 `isolation: shared` 直接处理当前目录。并行写入时划清文件范围，每项用 `isolation: worktree`。副本从父提交创建。先提交所需前置改动，或在当前目录串行完成。主代理审阅各副本的改动，依次集成后统一验证。

## 失败与接管

- 编译或测试失败时，先查根因。设计问题由 Neon 修订方案。环境问题先修环境。实现问题先交原执行模型修复。同一门禁连续两次修复失败时，停止重试，重新验证前提。
- 首选模型不可用、配额耗尽、持续限流或异常终止且无法恢复时，主代理将 `target.model` 改为 `xc/gpt-6.3-astra`。等待超时先按 `next` 续等。遵守宿主的权限和安全限制。
- 已启动的任务须先确认停止。仍在运行时用 `task_cancel` 取消并核实终态。检查原工作区的提交、未提交改动和验证结果。先把有效改动带到接管工作区。沿用同一 Issue 和验收标准，补充失败原因、已有进度与剩余任务。备用模型也不可用时，报告阻塞和可恢复进度。

## 验收与回写

主代理按 [交付剧本](playbooks/shipping.md) 审查实际 diff 并执行检查。提交引用相关 `#N`。按授权用 `comment_on_issue` 记录提交、实际检查、执行模型、降级原因和未验收项。回写前检查已有评论，避免重复。

按实际进度更新可用状态。开工进入 `In progress`。待审或待人工验收进入 `In review`，保留开启状态。验收齐全后先记结论，再用 `set_issue_state` 标为 `Done`。子任务完成后重查阻塞关系。所有子项和父级验收均完成后，才关闭父 Issue。
