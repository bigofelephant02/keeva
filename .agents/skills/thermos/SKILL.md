---
name: thermos
description: "双路独立代码审查：单回合并行派发安全边界审查员与代码质量审查员，盲审数据安全、第一原则分层、epoch 撤销与结构膨胀。在功能完成、合并前或深度审查时触发。"
---

# 双路独立代码审查（Thermos）

编写代码的代理绝不能自审；测试全绿也不能替代独立盲审。

## 执行步骤

1. **锁定范围**：明确待审文件集或当前分支相对 `main`（含未提交工作区）的完整 diff 与改动目标。
2. **并行派发两路只读审查员**：同回合调用两次 `invoke_subagent`（`TypeName: "research"`，继承父模型），`Prompt` 首行写 `先用 read_file 完整读取当前仓库的 .agents/skills/keeva-mode/worker.md`，输入相同 diff 范围与目标：
   - **路 A（`Role: "Security & Boundary Reviewer"`）**：只审本次改动直接引入的风险，追查上下游源码给出确定结论（禁半截猜测）：
     1. KDBX 持久化：写前身份/哈希核对、外改阻断保草稿、`OutcomeUncertain` 读回、`connections-v1.json` fail-closed。
     2. 秘密防泄露：主密码、字段、投影、书签、URL、令牌不进日志/`Debug`/Dart FFI，自有缓冲用 `Zeroizing`。
     3. 撤销一致性：lock/shutdown/切库后在途读写、认证、HTTPS、扫码与关闭回执按 `epoch`/`generation` 彻底撤销。
     4. 第一原则：无业务流程、重试、菜单判定、`token` 比对或禁用词漏进 UI 或平台层。
     5. 门禁与构建：未破坏现有 `Makefile` 门禁或签名配置约定。
   - **路 B（`Role: "Code Quality & Simplification Reviewer"`）**：寻找能靠调整模型或边界直接删掉整层包装/分支的化简机会，阻断以下 6 项：
     1. 本次改动新增导致单文件无理由膨胀逼近或超过 600–1000 行却未拆职责。
     2. 往繁忙流程硬塞零散特判 `if`、一次性布尔或过渡分支。
     3. 单调用方薄包装或无第二实现的空壳适配器。
     4. 绕过编译器的强转或用静默默认值掩盖不变量。
     5. 绕开 `ui.dart` 共享组件或 `keeva_core` 既有工具重复造轮子。
     6. 可原子替换却写成易留半成品的分步可变涂改。
3. **主代理去重裁决**：核实源码并合并去重（两路同时命中提权），按严重度输出 `file:line`、触发机制与根因修复方案。环境无法派发子代理时如实标注 `BLOCKED: 独立审查未运行`。
