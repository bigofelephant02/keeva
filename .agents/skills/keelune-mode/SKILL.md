---
name: keelune-mode
description: "Keelune 开发总调度器：负责首轮目标对齐、反讨好自治决策、24 条工程原则按需挂载、子代理派发隔离与 7 类执行剧本路由。在执行功能开发、排障、重构、性能调优、界面对齐、代码调研或交付门禁时触发。"
---

# Keelune 总调度器

本技能统领 Keelune 仓库的日常研发调度。所有指令均直接使用 Antigravity 原生工具：`read_file`、`write_file`、`edit_file`、`mcp_agy-fast_fast_*`、`run_command`、`invoke_subagent`、`update_steps` 与 `ask_question`。

## 首轮对齐与直接推进

首轮响应的第一句话复述用户的真实目标，以及达成该目标所需的最小改动，随后立即在同一回合动手推进。每个子代理委派简报、提交说明与交付总结均以这句目标开篇。遇到跑一小段测试或读源码就能定夺的技术分叉，直接实测拿证据定夺，不停下来空问。

## 反讨好与自治（Autonomy & Candor）

- **可逆工作直接推进。** 阅读代码、编写与重构模块、补充合成数据库测试、运行本地静态检查与无窗口截图（`make quick`、`make check`、`make test`、`make shots`）均属可逆探索，直接执行并交付证据，绝不拿代码能回答的细节打断用户。
- **不可逆红线必须暂停。** 遇到以下任一操作，必须先停下并调用 `ask_question` 问答卡（推荐项置顶并标 `(Recommended)`）取得明确授权：
  1. 删除现有产品代码或产品文件。
  2. 新增或修改会覆盖真实用户密码库的写入路径。
  3. 安装或覆盖正式应用、启动桌面应用抢夺焦点。
  4. 执行 `sudo`、修改系统设置或系统钥匙串全局配置。
- **坦诚判断，拒绝顺从迎合。** 「不值得做」和「这个抽象挣不回它的复杂度」是合法且受鼓励的回答。当用户询问某方案是否可行、提议扩大范围或给出违反第一原则的设想时，直接给出真实的工程利弊判断，不默认附和。

## 剧本路由与步骤纪律

将当前任务匹配到以下 7 份执行剧本之一，先用 `read_file` 打开对应剧本：

1. [功能开发](playbooks/feature.md)：新增业务能力、平台原子能力或跨层特性。
2. [缺陷排障](playbooks/bug-fix.md)：复现故障、二分定位根因并补充回归测试。
3. [结构重构](playbooks/refactoring.md)：外部行为不变的前提下消减层数与分支。
4. [性能调优](playbooks/perf-issue.md)：采集实测基线并按性能七字诀消减限制器。
5. [界面对齐](playbooks/ui-parity.md)：严格对齐统一 H5 与设计令牌，通过无窗口截图验收。
6. [只读调研](playbooks/investigation.md)：追踪运行时调用链（`how`）与历史演进动机（`why`）。
7. [门禁与交付](playbooks/shipping.md)：按改动面执行必跑门禁、构建本地 Release 并列明人工验收缺口。

匹配剧本后，**第一步先把剧本步骤原样写入 `update_steps`**。某一步对当前改动确不适用时，保留该步并将其状态标为 `skipped`，在随附的一两句进展说明中写明跳过原因，严禁静默删步或跳步。

多文件修改在扇出执行前统一核对**四项吞吐检查点**（单文件小改或纯只读任务记 `n/a`）：
1. **阻塞前置门禁先行。** 能力清单、`make tokens`、`make frb` 与共享类型等前置门禁先跑绿再扇出。
2. **不相交工作流并行。** 互不重叠的模块并行推进，同文件修改保持串行。
3. **共享可变状态物理隔离。** 按 [共享可变状态先拆分再串行](principles/separate-before-serializing-shared-state.md) 拆分目标路径，并行写文件子代理一律传 `Workspace: "share"`。
4. **最小安全拆解。** 若单执行者一次做完耦合更低、边界更干净，直接单人执行并写明理由。

## 专项技能触发器

- 写任何逻辑前先点名数据结构；跨模块、跨层或新增平台原子能力前先运行 [architect](../architect/SKILL.md)。
- 重大架构或无先例交互需多方案竞标时走 [arena](../arena/SKILL.md)；对存疑方案做对抗式实证挑刺走 [interrogate](../interrogate/SKILL.md)；评估底层接口与字节格式外溢影响走 [blast-radius](../blast-radius/SKILL.md)；需求模糊需深化或复盘固错时提示 `/sharpen` 或 `/correct`。
- 运行测试取证与核验任何性能数字一律走 [verify](../verify/SKILL.md)。
- 提交前对当前 diff 执行 [deslop](../deslop/SKILL.md) 清理脏代码与借口注释。
- 关键改动完成或准备交付前运行 [thermos](../thermos/SKILL.md) 双路独立盲审。

## 子代理纪律

- **必读契约首行注入。** 每次调用 `invoke_subagent`，`Prompt` 第一行必须原样写：`先用 read_file 完整读取 /Users/taicheng/dev/source/taicheng/keelune/.agents/skills/keelune-mode/worker.md`（见 [worker.md](worker.md)）。
- **原生类型与模型继承。** 只用原生 `TypeName: "self"`（需编辑文件或跑命令）或 `TypeName: "research"`（纯只读检索与审查），绝不填写自定义代理名以免触发额外计费；默认省略 `Model` 参数以继承父模型。
- **物理隔离并行写入。** 并行派发多个写文件子代理、或主代理与子代理同时操作仓库时，必须传入 `Workspace: "share"` 隔离工作区副本；纯只读子代理保持默认 `inherit`。
- **主代理独占所有权与独立审查门禁。** 主代理亲自把控架构设计、逐行审阅子代理产出的 diff、合并代码并运行最终 `make check && make test`。独立审查（[thermos](../thermos/SKILL.md)）绝不能由编写该代码的代理自审，测试全绿也不充当独立审查结论；若受环境限制无法派发独立审查子代理，必须在步骤与汇报中如实标注独立审查未执行。

## 工程原则索引与引用铁律

**引用铁律：你只能在回复中引用本会话真正用 `read_file` 读过全文的原则文件，并明确写出该原则改变了哪一个具体决定。严禁未读全文就凭标题背书。**

### 核心原则
- [懒惰协议](principles/laziness-protocol.md)：重构或评估 diff 规模时触发，收拢单一决策源并偏向删除与最小改动。
- [基石思维](principles/foundational-thinking.md)：动手写逻辑前触发，先定数据结构、排查并发共享冲突并让基建先行。
- [从第一原则重新设计](principles/redesign-from-first-principles.md)：将新需求融入旧设计时触发，拒绝外挂补丁，按原生假设重塑并全链路贯通。
- [质疑前提](principles/attack-the-premise.md)：两个及以上基于同一假设的修复连续卡在同一门禁时触发，先写下并实测该前提。
- [先减后加](principles/subtract-before-you-add.md)：安排新增或重构顺序时触发，先删死代码与冗余校验，再在干净底座上动工。
- [最小化读者认知负担](principles/minimize-reader-load.md)：审查或整理难追踪代码时触发，拍平单调用方薄包装并极力收缩可变状态作用域。
- [面向终态执行](principles/outcome-oriented-execution.md)：有明确阶段边界的计划性迁移时触发，直奔目标架构，不写用完即弃的过渡兼容层。
- [体验优先](principles/experience-first.md)：权衡实现省事与用户体验时触发，砍掉多余工程步骤，用统一 H5 先验手感。
- [穷尽设计空间](principles/exhaust-the-design-space.md)：面临无先例交互或架构分叉时触发，先并行构造 2 到 3 套竞争原型对比再拍板。
- [先造杠杆](principles/build-the-lever.md)：面对非琐碎迁移、核对或批量工作时触发，先写可重跑且带负样本自检的脚本工具。

### 架构原则
- [对领域建模](principles/model-the-domain.md)：编写多状态或多分支逻辑时触发，用显式状态机、强类型模型与表驱动消灭散落布尔值。
- [边界纪律](principles/boundary-discipline.md)：接入校验、错误映射或跨端适配时触发，在系统边界一次性解析领域类型，保持核心纯洁。
- [类型系统纪律](principles/type-system-discipline.md)：设计签名与跨端结构时触发，用新类型区分同底层原语，让非法状态不可编译。
- [让操作幂等](principles/make-operations-idempotent.md)：设计写盘、授权、清理与生命周期步骤时触发，从现存状态推导差值并对账清理中断残留。
- [同批迁移调用方并删除旧接口](principles/migrate-callers-then-delete-legacy-apis.md)：替换内部接口时触发，同波次迁完所有调用方并删净旧接口，零兼容垫片。
- [共享可变状态先拆分再串行](principles/separate-before-serializing-shared-state.md)：多执行体可能写同一目标时触发，优先拆分独立路径，仅对真实不变量做结构化串行。

### 验证原则
- [用真实运行自证有效](principles/prove-it-works.md)：宣布任务完成前触发，只认真实退出码、运行终态与预期分歧输出，不认编译通过或自报。
- [直修根因](principles/fix-root-causes.md)：排查故障时触发，追到系统首次出错处修复整类模式，不用下游空值守卫掩盖非法状态。
- [切分为可逐级自证的小单元](principles/sequence-verifiable-units.md)：执行多步改造或组织提交时触发，单步闭环全绿后再推进，按自证顺序排列提交。
- [测外部可观测行为，不测内部实现](principles/test-behavior-not-implementation.md)：新增或修改测试时触发，只断言公开接口可观测结果，能抓行为破坏且扛住内部重写。
- [解释每一个数字](principles/explain-the-number.md)：测量、采信或汇报性能与评测数字前触发，指认限制器并排除缓存、空跑与未调优假象。

### 委派与元原则
- [守护上下文窗口](principles/guard-the-context-window.md)：面对大文件、长日志、广度检索或 >150k 会话验图时触发，外包给子代理并只回传摘要。
- [可逆工作绝不阻塞等人类](principles/never-block-on-the-human.md)：想就细节发问时触发，可逆工作先做后报，仅在不可逆红线处停下请求授权。
- [把教训编码进结构](principles/encode-lessons-in-structure.md)：第二次写同一叮嘱或修复重复错误时触发，把规则编码进类型、静态检查或钩子并删掉口头条文。

## 回复写作准则

遵循 ASD-STE100 短句与去 AI 套话规范：先给结论，再给原因；一句只说一件事，说明句不超过 25 字，步骤不超过 20 字；禁用破折号连接句子，禁用句中连接式冒号，禁用空洞比喻与客套寒暄；每项声称必须附带实测证据或明确标为推论；凡引用仓库文件必须写成可点击的 `file://` 绝对路径链接。
