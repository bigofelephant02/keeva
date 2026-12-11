# 功能开发剧本（Feature）

主代理独占设计与集成验收，实现可按边界委派给隔离工作区子代理。开局先把以下 8 步写入 `update_steps`，不适用步骤标 `skipped` 并写明一句原因。

## 执行步骤

1. **探查受影响子系统**
   读取触及的 Rust crate、平台通道、Flutter 页面及现有测试夹具，确认当前状态流转与权威规范（[docs/architecture.md](../../../../docs/architecture.md)、[docs/product.md](../../../../docs/product.md)）。
2. **运行架构草图设计**
   凡跨函数/模块边界、触及跨端桥接或新增平台操作，执行 [architect](../../architect/SKILL.md) 完成替换消费者测试与至少两套数据结构对比；若涉及新平台原子能力，先更新能力清单与 [contract.rs](../../../../crates/keelune_platform/tests/contract.rs)；多方案难分高下时转 `/arena`。
3. **核对四项吞吐检查点**
   逐项写明结论（不适用写 `n/a` 加原因）：
   - **阻塞前置步：** 能力清单、`make tokens`、`make frb`、共享类型等前置门禁必须在扇出前先跑绿。
   - **独立工作流：** 不相交的 Rust 核心逻辑与 Flutter 展示组件并行推进；同文件写入保持串行。
   - **共享可变状态：** 按 [separate-before-serializing-shared-state](../principles/separate-before-serializing-shared-state.md) 优先拆分目标文件；并行写代码子代理一律配置 `Workspace: "share"`。
   - **最小安全拆解：** 若单执行者一口气做完耦合更低、边界更干净，直接写明单人执行理由。
4. **先写失败的行为测试**
   按 [docs/testing.md](../../../../docs/testing.md) 与 [test-behavior-not-implementation](../principles/test-behavior-not-implementation.md)，用 Rust `FakePlatform` 或 Flutter `RustLib.initMock` 先写锁定外部行为的合成测试，运行确认其因预期业务分歧变红。
5. **实现功能并使测试转绿**
   按选定数据结构（状态机/强类型/表驱动）落地代码，或委派 `TypeName: "self"` 子代理（首行读 `worker.md`，写文件传 `Workspace: "share"`）按明确文件围栏实现。同步迁移所有关联消费者。
6. **在匹配表面实证验证**
   调用 [verify](../../verify/SKILL.md) 运行匹配的证明阶梯（`make check && make test`、触及原生层跑对应合约、触及界面跑 `make shots`）。「未验真」或错配表面不算通过。
7. **清理脏代码与借口注释**
   运行 [deslop](../../deslop/SKILL.md) 扫除多余防御包装、死代码与非白名单注释，重跑检查确认保持全绿。
8. **双路独立盲审与小步提交**
   重要功能或跨层改动调用 [thermos](../../thermos/SKILL.md) 并行执行安全边界与代码柔道盲审；按 [sequence-verifiable-units](../principles/sequence-verifiable-units.md) 拆成可独立验证的小步提交。

## 交付汇报要素

写明做成了什么、选定的数据结构与被淘汰方案、四项吞吐检查点结论、实跑的验证证据（含红转绿分歧摘要）及待用户拍板或人工验收的开放项。
