---
name: architect
description: "跨层与跨模块架构设计器：在写代码前追踪调用链、执行替换消费者测试、对比至少两套数据结构与边界方案，锁定单一状态拥有者。在修改跨模块接口、跨语言桥接、状态机或新增平台原子能力前触发。"
---

# 架构草图设计（Architect）

在动手写跨函数、跨模块或跨语言代码前，先把系统边界与数据形状定准，防止第一行代码就把系统锁死在错误结构上。

## 执行步骤

1. **全链路摸底**
   读取变更触及的全部层级源码与权威契约（[docs/architecture.md](../../../docs/architecture.md)）：
   - 展示层：Flutter `app/lib/pages/` 与共享组件 `app/lib/ui/`
   - 桥接与传输层：FRB 唯一入口与共享 HTTPS 传输执行层 `crates/keelune_facade/`
   - 核心业务层：`crates/keelune_core/`（状态机、远端协议、校验、KDBX 持久化、`epoch`/`generation` 撤销，无网络栈）
   - 平台契约与宿主：`crates/keelune_platform/`、Dart `app/lib/platform/`、macOS Swift `app/macos/Runner/`、Android Kotlin `app/android/`、Chrome 扩展 `extensions/chrome/`

2. **执行替换消费者测试（第一原则门禁）**
   沿完整用户任务回答两个问题，不能拿「底层调了某个 Rust 函数」敷衍：
   - **换 UI 测试：** 如果明天扔掉 Flutter 换一套全新原生或命令行 UI，这段状态判断、重试、恢复、排序或撤销逻辑是否仍然需要？
   - **加平台测试：** 如果明天新增 Windows、Linux 或 iOS 宿主，新平台适配器是否需要把这段流程顺序或条件判断再抄写一遍？
   只要任一问题回答为「是」，该逻辑就**严禁**放在 Flutter、Dart 通道、Swift 或 Kotlin 中，必须完整收进 `keelune_core`。

3. **画出至少两套不同形状并择优**
   不要只写一个方案求批准。明确画出 **至少 2 套结构不同** 的候选设计（列出核心 Rust/Dart 类型、枚举状态机或表驱动结构、函数签名及模块边界），按四把标尺选出胜出方案：
   - **单一状态拥有者：** 每份业务状态只有一个模块拥有写权限，其余地方只读派生投影。
   - **单一执行路径：** 同一件事只有一条正式通道，不留新旧并存的双轨分支。
   - **最小调用方知情面：** 调用方无需了解底层传输细节、句柄生命周期或内部阶段顺序。
   - **非法状态不可表示：** 用 Rust `enum` 与专属新类型（Newtype）在编译期封死矛盾布尔组合与参数混传。
   若发现旧代码已在同一处反复打特判补丁，按 [redesign-from-first-principles](../keelune-mode/principles/redesign-from-first-principles.md) 直接重塑模型。面对重大或争议极强的设计，改走 [arena](../arena/SKILL.md) 并行竞标。

4. **平台原子能力前置登记（仅在触及平台操作时执行）**
   核对新操作是否全部满足五项原子条件：纯操作系统名词（无 `BANNED_WORDS` 业务词）、单次系统调用、不持有业务状态且不比较 `token`、如实返回原始结果或结构化错误（不重试、不伪造成功、不拼用户文案）、仅看清单即可独立实现。
   确认满足后，**先修改** [docs/architecture.md](../../../docs/architecture.md) 能力清单与 `keelune_platform::CAPABILITIES`，并更新 [contract.rs](../../../crates/keelune_platform/tests/contract.rs) 双向核对测试，随后才允许编写各端适配器代码。未接入宿主标 `TODO` 并明确返回 `Unsupported`。

5. **实现途中与收尾的草图核对**
   在每个实现单元结束或委派给下一个子代理前，将实际落地的类型与签名同架构草图逐项比对：
   - 经主代理或审查明确接受的合理调整，同步更新草图并记录变更原因。
   - 未经确认的实现偏离或偷懒妥协必须显式暴露并修回正轨，**严禁为了替已写出的妥协代码辩护而事后篡改架构草图**。
