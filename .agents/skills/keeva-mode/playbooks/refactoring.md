# 结构重构剧本（Refactoring）

你对行为契约负责。代码结构改变，但外部可观测行为分毫不改。
若清理途中发现缺失功能或真实 Bug，立即拆出单列，先在钉死的现有契约下完成结构变更。
开局先把以下 6 步原样写入 `update_steps`。

## 执行步骤

1. **先用行为测试钉死契约**
   摸清受影响子系统的公开输入、返回值、错误分类与效果指令，在动任何结构前确认或补齐表征测试（Rust `FakePlatform` 流程测试或 Flutter 交互测试）。
   编译通过、`cargo clippy` 与 `flutter analyze` 只检验语法与类型，不算钉死行为契约。

2. **指明缺失的数据结构与目标形态**
   按 [model-the-domain](../principles/model-the-domain.md) 与 [redesign-from-first-principles](../principles/redesign-from-first-principles.md) 写明当前代码缺了什么数据结构。
   若现有代码已足够局部直白则保留不动；重塑必须切实消灭条件分支或非法状态，绝不凭空增加间接层。
   目标形态跨越函数或模块边界时，动手前先运行 [architect](../../architect/SKILL.md)。

3. **先减后加**
   按 [subtract-before-you-add](../principles/subtract-before-you-add.md) 在引入新结构前，先删净死代码、拍平单调用方薄包装、移除核心内部重复校验与孤儿引用。
   每做一处减法都运行测试确认契约常绿；任何「顺手改改也许有用」的臆测清理一律回滚。

4. **同波次迁移全部调用方并删净旧接口**
   拆解与并行改码前先核对 [四项吞吐检查点](../SKILL.md#剧本路由与步骤纪律)（共享类型与 `make frb` 前置先行，并行写文件子代理传 `Workspace: "share"`）。
   按 [migrate-callers-then-delete-legacy-apis](../principles/migrate-callers-then-delete-legacy-apis.md)，在同一波次内改完 Rust、FRB、Dart 与原生层全部调用方并彻底删除旧 API。
   严禁保留向后兼容垫片，严禁留下新旧并存的双轨路径。
   使用 `mcp_agy-fast_fast_batch_search` 逐项核查字符串、配置与文档引用无遗漏。

5. **在真实产物上证明行为等价并净身**
   按 [prove-it-works](../principles/prove-it-works.md) 调用 [verify](../../verify/SKILL.md) 运行 `make check && make test` 及对应表面等价核验。
   运行 [deslop](../../deslop/SKILL.md) 扫除重构途中留下的过渡注释与死分支。

6. **核验认知负担下降并按序提交**
   按 [minimize-reader-load](../principles/minimize-reader-load.md) 检验，新读者能否在 30 秒内看清状态来源与变更路径？
   若追踪层数与可变状态均未下降，直接整批回滚；达标后按「先减法清理、后结构重塑」分小步提交。

## 交付汇报要素

写明变更的结构、用来钉死契约的测试、行为等价实证结果、读者认知负担的具体下降点，并声明零新增业务行为。
