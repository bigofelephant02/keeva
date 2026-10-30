# 构建与验证耗时：证据、计时和执行约定

核对日期：2026-10-30。本文件是内部开发记录，不是产品界面或 V1 验收通过说明。

## 已观察到的事实

- 当前 Foundation 不仅编译 Rust。它还顺序运行默认/多组 feature 测试、Clippy、开发符号排除、生产归档、Swift 编译和文件权限/恢复/存储 probe。
- 本轮旧脚本日志 `target/recycle-policy-foundation.log` 的多个已完成 Cargo 阶段分别是 19.93、22.04、26.27、26.76、29.59、37.06 秒；这些是 Cargo 自报构建阶段时间，不是整个 Foundation 的耗时。一次 `cargo test` 的编译结束后仍会启动/运行测试程序和 doc-tests，不能把整条命令的墙钟耗时都叫“Rust 编译”。
- 根 Agent 在本轮观察到部分测试进程启动后有较长的低 CPU 时段。现有日志没有足够证据把这归因于 macOS 安全扫描或某个系统服务；不通过关闭安全保护来试图加速。
- 后续对一次停滞的 `rustdoc` 进程（PID 34481）做 1 秒/1 毫秒采样：主线程等待 rustc 工作线程；该线程停在 `rustc_metadata::load_dylib → dyld::Loader::mapSegments → fcntl`，同期观察到低 CPU 已持续数分钟。可以说这一次是在过程宏动态库加载相关系统调用等待，而非 LLVM 满负载计算；不能继续断言具体系统服务或磁盘就是原因。原始本机采样保存在 `target/rustdoc-startup-sample.txt`，不提交到仓库。
- `df -h .` 实测 Data 卷容量 926 GiB，已用约 867 GiB、可用约 13 GiB，显示 99%。根 Agent 另测本机 16 GiB RAM / 8 CPU；`target/debug` 约 22 GiB。空间不足是实际需要处理的环境问题，但不能据此断言它解释了所有等待。
- 仓库没有关闭 Cargo 的默认开发增量编译。Release 保留 `lto="thin"`；没有通过修改正式优化参数或降低验证要求来制造更快的表象。
- 默认 Native、`target/local-product`、fixture bridge、vendor tests 的隔离有依赖/开发符号排除意义，不合并这些目录，不删除活跃 Cargo 缓存，不擅自清空废纸篓或应用数据。

## 本次改进

`python3 scripts/verify_foundation.py` 保留原验证矩阵，增加：

- 每阶段可见 `START` / `PASSED` / `FAILED` / `TIMED_OUT` / `INTERRUPTED`、单独耗时和最后最慢五项。
- 独立的 `target/verification-timings/foundation-*.json`，记录整体状态、阶段状态和墙钟秒数。每次运行使用唯一文件；阶段开始/结束及最终状态原子更新。异常只记录类型与退出码，不记录异常文本、命令输出、环境或完整 argv；终端标签也不展开注入的 Cargo 配置或临时 fixture 路径。
- 生产依赖图及归档符号检查也计时，且门控失败记录在对应阶段。
- 五份 `make_fixture` 输入从五次 `cargo run` 改为一次相同 feature 的 `cargo build --example make_fixture` 后直接运行同一个产物五次。仍生成两份单密码及 combo、keyfile-only、empty-combo，减少四次 Cargo 调度/缓存检查；不减少 fixture 或四凭据验证。没有未经测量的整体加速比例。
- `scripts/run_macos.py` 在显式 `flutter pub get` 成功后使用 `flutter build macos --release --no-pub`，避免构建默认再触发依赖解析。固定 SDK 3.47.7 的 `packages/flutter_tools/lib/src/runner/flutter_command.dart` 中 `usesPubOption` 默认 true，桌面构建调用该方法；`scripts/verify_desktop.py` 的隔离构建已有同样的 `--no-pub` 约定。前面的 pub get 失败仍立即退出，不会拿旧包继续构建；正式 Release 优化、签名和部署目标检查不变。

计时器的 Rust 阶段仍是整条命令的墙钟耗时，包含编译、锁等待、启动与测试。结合 Cargo 原有 `Finished ... in ...` 和测试结果判断瓶颈；它不是 compiler profiler。二级 Python 验证脚本内部的 Rust/Swift 耗时目前聚合在该脚本阶段内，不能声称已经逐子命令拆分。进程若被 SIGKILL 或机器中断，报告会停留 `running`；必须核对真实进程和日志，不能把陈旧报告当作活跃任务或通过证据。

原来已经启动的 Foundation 进程不会自动获得新计时功能，不重启它。新报告在下一次正常完整运行中生成。

## 日常迭代与完整关卡

1. 独立 Agent 可以并行读代码、实现不冲突的模块和运行 Flutter/Python 定向检查。Cargo 编译、FRB 代码生成、Release 构建由根 Agent 统一排队；同一 target 不并发启动多个 Cargo 任务等待文件锁。
2. 一个切片先跑与改动对应的单包/单 feature/单测过滤。例如元数据 Core 可以使用 `cargo test --locked -p vault_kdbx --features local-write --lib metadata`，配合适用的独立客户端往返；Flutter 使用 `fvm flutter test test/<相关测试>.dart` 和 `fvm flutter analyze --no-pub`。定向结果只证明对应范围。
3. ABI/权限/保存链路改动仍运行相应 Swift harness 和故障恢复验证。合并一批相互关联改动或进入阶段验收时，对冻结的源码运行完整 Foundation。不能拿一个旧或运行中快照的结果冒充最新 HEAD 完整通过。
4. 源码未变且相关检查已通过时，不因“多跑一次更安心”重复整套；出现新改动、失败或未解决风险时再扩展验证。全量关卡和正式 Release 配置不删减。
5. 如需磁盘整理，先清点确定可退役的产物，排除活跃 target、真实库/密钥、应用数据和保留证据。`cargo clean` 会丢掉增量缓存，可能让下一轮更慢；不作为日常优化。

## 本次验证范围

- `python3 -m unittest discover -s scripts -p test_verification_timing.py`：8 项通过，覆盖实时/终态、失败/超时/中断、报告不覆盖、错误数据不泄漏、Cargo 原参数/超时/线程环境保持，以及完整命令规划仍保留五 fixture 与关键独立验证关卡。另验证 macOS 正式构建只解析一次依赖、随后 no-pub 构建及签名检查仍执行，依赖解析失败则不构建。
- Python `py_compile` 与 `git diff --check` 通过。
- 使用现有 `target/debug/examples/make_fixture`，在独立临时目录直接执行全部五种输入，KDBX 签名/文件检查通过，总计约 0.865 秒；未启动 Cargo。该时间不包含构建，不能拿它与完整编译或整套 Foundation 比较。
- 未重新运行完整 Foundation 或真实应用构建、未改 Release/profile/cache 配置。新计时报告和完整流水线须由下一次常规完整运行验证；旧进程由根 Agent 管理。

## 编译器优化路线核对

- 本项目固定Rust 1.92.0。稳定版可先测`dev/test`的`debug="line-tables-only"`及依赖减少调试信息；保留故障栈行号，减少调试器变量信息。已准备下述显式选择的配置，未默认启用，已由固定Rust1.92实际构建与测试确认；同条件对比benchmark尚缺；需比较首次构建及改动后增量构建，Release保留原设置。见[Cargo官方优化指南](https://doc.rust-lang.org/nightly/cargo/guide/build-performance.html)。
- 并行前端`-Zthreads`与普通Cargo jobs不同；当前官方指南仍列为nightly实验，不能直接塞入固定stable配置。内存也须纳入衡量。见[稳定化推进](https://github.com/rust-lang/compiler-team/issues/1005)。
- Cranelift针对更快开发代码生成，官方列出macOS panic unwinding限制；本项目桥接使用unwind，不能未经兼容验证替换。见[官方backend说明](https://github.com/rust-lang/rust/blob/main/compiler/rustc_codegen_cranelift/Readme.md)。
- Rust1.90的默认LLD改进针对x86_64 Linux，不是这台Apple Silicon macOS的现成配置。见[发布说明](https://blog.rust-lang.org/2025/09/18/Rust-1.90.0/)。


## 可选择的 stable 开发配置（本机 Cargo 构建已验证）

`config/cargo-fast-dev.toml` 不属于自动加载的 `.cargo/config.toml`，正常命令不改变行为。显式选择后只调整：

- 工作区 `dev/test` 的 `debug="line-tables-only"`：保留回溯的文件/行号，省去变量与类型调试信息。
- `dev/test` 的 `package."*"` 设置 `debug=false`：Cargo 官方明确通配符只覆盖非工作区依赖，工作区 crate 仍保留上面的行号信息。这里的依赖也包括 vendor/path 等非工作区依赖，不只 crates.io 包。

没有修改固定 Rust 1.92.0、优化级别、断言、溢出检查、panic、LTO、Release 或任何 target 路径。原有开发/产品产物隔离不合并。调试器需要依赖变量/类型信息时，省略这个配置，使用原开发设置。

在仓库根目录显式叠加镜像与开发配置：

```sh
cargo test --config config/cargo-china.toml --config config/cargo-fast-dev.toml \
  --locked -p vault_kdbx --features local-write --lib metadata
```

不用镜像时省略第一个 `--config`。不能为“验证配置”再次并行占用现有 Cargo 队列；由根 Agent 在空档使用固定 Rust 1.92，先确认 Cargo 接受配置，再核对实际 `rustc` 命令中的调试信息及测试结果。2026-10-30已在清理后的固定target进行实际构建与测试：Cargo接受该配置，KDBX112项、Native26项全部通过，Cargo报告冷构建25.84秒；没有单独抓取rustc argv或完成同条件warm/代码修改对比，不能把这当作加速比例。日志及范围见evidence/parallel-2026-10-30/fast-dev-validation.json。

第一次切换配置会使相关构建指纹改变并重编；那一次不能当作 warm 增量基线。后续应在相同源码/feature/工具链/配置下测一次无改动 warm 构建，再对同一小改动测增量耗时。恢复原 debug 配置也可能再次构建。此实验不设置新 target-dir、不清缓存、不下载 nightly；空间余量本来不足，应先由根 Agent评估能否承担这轮重编。没有实测前不报告加速倍数。

依据：[Cargo 调试信息等级与覆盖规则](https://doc.rust-lang.org/cargo/reference/profiles.html#overrides)、[配置文件中的 profile 覆盖](https://doc.rust-lang.org/cargo/reference/config.html#profile)。`line-tables-only` 自Rust 1.71可用；但官方当前文档的兼容性说明不能替代固定1.92在本项目中的实际验证。
