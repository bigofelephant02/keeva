# Issue 跟踪：GitHub

本仓库的 issue 和规格放在 GitHub Issues（`iamdennisme/keelune`）。所有操作都用 `gh` CLI。

## 约定

- **创建 issue**：`gh issue create --title "..." --body "..."`。多行正文用 heredoc。
- **读取 issue**：`gh issue view <number> --json number,title,body,labels,comments`。
- **列出 issue**：`gh issue list --state open --json number,title,body,labels,comments --jq '[.[] | {number, title, body, labels: [.labels[].name], comments: [.comments[].body]}]'`，按需加 `--label` 和 `--state` 过滤。
- **设为父 issue 的子 issue**：`gh issue create --parent <parent> ...`，或之后运行 `gh issue edit <parent> --add-sub-issue <child>`（`gh` 2.94+）。旧版 `gh`：`gh api --method POST repos/<owner>/<repo>/issues/<parent>/sub_issues -F sub_issue_id=<child-db-id>`（database id，见下方「阻塞」）。不能用子 issue 时，在子 issue 正文顶部写 `Part of #<parent>`。
- **阻塞**：使用 GitHub **原生 issue 依赖**。它是标准表示，界面上可见。用 `gh issue create --blocked-by <n>,<n> ...` 或 `gh issue edit <child> --add-blocked-by <blocker>` 添加依赖（`gh` 2.94+）。旧版 `gh`：`gh api --method POST repos/<owner>/<repo>/issues/<child>/dependencies/blocked_by -F issue_id=<blocker-db-id>`。`<blocker-db-id>` 是阻塞 issue 的数字 **database id**（`gh api repos/<owner>/<repo>/issues/<n> --jq .id`），_不是_ `#number` 或 `node_id`。不能用依赖时，在子 issue 正文顶部写 `Blocked by: #<n>, #<n>`。所有阻塞 issue 关闭后，该 ticket 解除阻塞。
- **统计未关闭的阻塞 issue**：`gh api repos/<owner>/<repo>/issues/<n> --jq .issue_dependencies_summary.blocked_by`（只计未关闭的；0 表示可以开始）。`gh issue view <n> --json blockedBy` 也会列出已关闭的阻塞 issue，需要过滤：`--jq '[.blockedBy.nodes[] | select(.state == "OPEN")] | length'`。
- **评论**：`gh issue comment <number> --body "..."`
- **添加 / 移除标签**：`gh issue edit <number> --add-label "..."` / `--remove-label "..."`
- **关闭**：先用 `gh issue comment <number> --body "..."` 写明原因，再运行 `gh issue close <number>`。对已关闭的 issue，`gh issue close --comment` 会丢弃评论，且仍返回 0。

`gh` 在克隆目录内运行时，自动从 `git remote -v` 推断仓库。

只向 `iamdennisme/keelune` 提交 issue。不向 `mattpocock/skills`（这些 skill 的来源仓库）提交。每个会话第一次运行 `gh issue create` 前，用 `gh repo view --json nameWithOwner` 检查目标仓库。

## PR 作为 triage 入口

**PR 作为请求入口：no。** _（如果本仓库把外部 PR 当作功能请求，改为 `yes`；`/triage` 读取这个开关。）_

设为 `yes` 时，PR 使用与 issue 相同的标签和状态，命令用 `gh pr` 对应形式：

- **读取 PR**：`gh pr view <number>`，再运行 `gh pr view <number> --comments`（非 TTY 时 `--comments` 只输出评论，不含正文），用 `gh pr diff <number>` 看 diff。
- **列出待 triage 的外部 PR**：`gh api --paginate 'repos/{owner}/{repo}/pulls?state=open' --jq '.[] | select(.author_association | IN("OWNER","MEMBER","COLLABORATOR") | not) | {number, title, author: .user.login, author_association, labels: [.labels[].name]}'`。
- **评论 / 标签 / 关闭**：`gh pr comment`、`gh pr edit --add-label`/`--remove-label`、`gh pr close`。

GitHub 的 issue 和 PR 共用一套编号，单独的 `#42` 可能是两者之一：先运行 `gh pr view 42`，失败再运行 `gh issue view 42`。

## skill 要求「发布到 issue 跟踪」时

创建一个 GitHub issue。

## skill 要求「获取相关 ticket」时

按上方「读取 issue」读取。

## Wayfinding 操作

由 `/wayfinder` 使用。**map** 是一个 issue，它的 **子** issue 是 ticket。

- **Map**：一个带 `wayfinder:map` 标签的 issue，正文包含 Notes / Decisions-so-far / Fog。命令：`gh issue create --label wayfinder:map`。
- **子 ticket**：作为 GitHub 子 issue 关联到 map 的 issue（见「设为父 issue 的子 issue」）。不能用子 issue 时，把子 issue 加进 map 正文的任务列表，并在子 issue 正文顶部写 `Part of #<map>`。标签：`wayfinder:<type>`（`research`/`prototype`/`grilling`/`task`）。认领后，ticket 指派给执行的开发者。
- **阻塞**：见「约定」中的「阻塞」。
- **前沿查询**：列出 map 下未关闭的子 issue（`gh issue list --state open`，限定在 map 的子 issue / 任务列表），去掉有未关闭阻塞 issue（见「统计未关闭的阻塞 issue」，或 `Blocked by` 行中未关闭的 issue）或已有指派人的；按 map 中的顺序取第一个。
- **认领**：`gh issue edit <n> --add-assignee @me`，作为会话的第一次写操作。
- **解决**：`gh issue comment <n> --body "<answer>"`，再 `gh issue close <n>`，然后在 map 的 Decisions-so-far 追加上下文指针（要点 + 链接）。
