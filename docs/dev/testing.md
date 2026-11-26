# 测试规则

> 状态：2026-11-25 用户确认。2026-11-25 用户删除了以往全部自定义门禁、verify 脚本、脚本自测和 Dart 测试。之后新增的任何检查都必须先符合本文件。

## 1. 目的

测试只回答两个问题：

1. **用户数据会不会出事**：KDBX 读写不丢内容、保存不损坏源文件、锁定后在途结果被撤销。
2. **第一原则有没有被破坏**：换 UI 不用重写业务，加平台不用复制流程（见 [架构原则](architecture.md)）。

不能回答这两个问题之一的测试，不写。

## 2. 允许的测试类型

只允许以下四类。新增其他类型要先改本文件。

| 类型 | 放在哪 | 测什么 | 怎么跑 |
| --- | --- | --- | --- |
| Rust 单测 | 各 crate 内 `#[cfg(test)]` | 业务规则、效果状态机、epoch/generation 撤销、KDBX 编解码保真 | `make test` |
| 原子能力合约测试 | 与平台无关的一份合约，各平台实现共用 | 单项原子能力的输入、输出和失败行为 | `make test`（平台实现接入后再定入口） |
| 假平台流程测试 | 只实现能力清单的假平台 | 每条产品流程从意图到完成/失败收尾走通 | `make test` |
| 人工验收项 | 交付说明中列出 | 真实窗口、系统对话框、沙箱授权、独立 KDBX 客户端互操作 | 用户要求时执行，结果写进交付说明 |

不允许：

- 一次性探针或固定证据脚本（`verify_*_gui`、按 `phase` 分步的 harness 等）。
- 只断言某个控件存在、某段文案、某个像素布局的 UI 测试。
- 为了让测试能跑而进入产品的开关、ABI 或 feature。
- 读取真实密码库或真实凭据的测试。

## 3. 新增一项测试或检查的准入条件

全部满足才加：

1. 说得出它防的是第 1 节哪个问题，以及具体哪种失败。
2. 属于第 2 节四类之一。
3. 只用合成数据库和合成凭据；低成本 KDF 只出现在测试 fixture 里。
4. 能放进第 4 节的某个 Makefile target 稳定运行，或明确登记为人工验收项。
5. 失败时能看出是哪条规则坏了，而不是只报“结果不一致”。

## 4. 门禁

| 时机 | 入口 | 内容 |
| --- | --- | --- |
| 每次提交（自动） | `.githooks/pre-commit` | 改了 Rust：`cargo fmt --check` + 改动 crate 的 clippy；改了 Dart：`dart format` 检查 |
| 迭代（AI 每次改完） | `make quick` | fmt；改动 crate 的 clippy 与 `cargo test -p`；改了 Dart 时 format + analyze |
| 功能完成 | `make check`、`make test` | Rust fmt + clippy、dart format、`flutter analyze --fatal-infos`；`cargo test --workspace`（并行，含平台清单一致性测试） |
| 改了 Swift/Xcode 工程或要交付构建 | `make build-macos` | 先重编 `libvault_native.a` 再 macOS Debug 构建 |
| 用户要求时 | `make test-ui`、交付说明 | 真实窗口验收、Release 构建、KDBX 互操作、专项审计 |

- clippy 以 `-D warnings` 拦截，新增警告必须当场修掉或带理由局部放行。
- 新入口只能是 Makefile target，并登记在本节；不另起需要单独记住的脚本。

## 5. 维护

- 测试与代码脱节时直接删除或重写，不保留失效测试，不用 `#[ignore]` 长期挂起。
- 退役功能连同其测试一起删除。
- 提交说明写明实际跑过的检查和剩余缺口，不另存回执。

## 6. 已定事项（2026-11-25）

- 第一原则静态检查：暂不重建，由代码审查把关。增加第二个平台或实际发现越界时再评估。
- 原子能力合约测试与假平台：全部放在 Rust，放在 `crates/vault_platform_contract`（仅测试，不进产品构建）：`Platform` trait、通用执行器 `drive` 与只实现能力清单的 `FakePlatform`。
- Dart 测试：不新增。流程测试全部由 Rust 假平台承担，Dart 只做 UI 呈现。唯一保留的 `apps/desktop/integration_test/app_smoke_test.dart` 登记为人工验收项（真实窗口打开合成库、错误密码、解锁、锁定、二次打开），用户要求时用 `fvm flutter test integration_test -d macos` 执行，不进 `make test`。
- 平台清单一致性（2026-11-26）：不重建完整的第一原则静态检查，只在 `vault_platform_contract` 用 Rust 测试比对 Swift 通道方法 ↔ `config/first-principle-platform-ports.toml`、`keeplune.h` ↔ C 导出；`kl_acceptance_probe_*` 仅测试 feature 导出，按前缀豁免。
- clippy：存量警告已清理，`make check` 恢复 `-D warnings`。`vault_native` 对 FFI 入口统一放行 `too_many_arguments`；未接线的 effect 运行时以 `allow(dead_code)` 加 TODO 标注。
- 提交说明：不强制“Rust 决定点 / 失败场景”格式，写清行为变化和实际跑过的检查即可。
- CI（2026-11-26）：暂不使用 GitHub Actions，门禁只在本机跑（pre-commit、`make check`、`make test`）。需要时再恢复。

## 7. 本地 Release 与用户测试

- 改动需要用户验证时，先编译对应平台的项目本地 Release，构建成功后再交付；分别保留构建、stdout、stderr 日志，日志不提交，也不记录密码、字段值、解密模型、完整投影、书签原文或访问令牌。
- 不自动安装或覆盖正式应用，只在用户要求时更新。默认不启动应用、不抢焦点；需要替换正在运行的应用时先正常退出并保护未保存内容，不强退。用户测试期间保留本地构建，测试结束后再退出、注销和清理。
- 构建目录按固定用途复用，不保留每次修复的构建副本；验证结束清理旧隔离工作区的 `build`、`.dart_tool`、`ephemeral` 和废弃二进制。普通迭代保留增量缓存，不全量 `cargo clean`。Cargo、FRB 生成与 Release 构建串行执行，避免争锁。
- 真实扩展、真机运行、独立 KDBX 客户端互操作、性能与安全审计分别记录，不由构建或单元测试代替。
- macOS 应用链接 `target/local-product/release/libvault_native.a`（见 `apps/desktop/macos/Runner/Configs/AppInfo.xcconfig`），`fvm flutter build macos` 不会重建它。改了 Rust 后先执行：`MACOSX_DEPLOYMENT_TARGET=<项目部署目标> CARGO_PROFILE_RELEASE_STRIP=none cargo build --locked -p vault_native --features local-product --release --target-dir target/local-product`，否则构建链接的是旧库。

## 8. 这些检查通过不代表什么

汇报“检查通过”时只陈述实际跑过的项，不外推到下表右列。

| 通过了 | 不能据此判定 |
| --- | --- |
| `make test`（Rust 单测、假平台流程） | 真实 macOS 平台实现正确；系统对话框、沙箱授权、Keychain、Touch ID 行为正确 |
| 平台清单一致性测试 | 能力实现没有业务判断；Dart 侧没有越界；经字符串拼接分发的方法都已登记 |
| `make build-macos` | Release 构建、签名可用；真实窗口交互正确 |
| `flutter analyze` 无问题 | UI 符合统一 H5；交互流程可用 |

要声称上表右列成立，必须走第 2 节“人工验收项”或第 7 节本地 Release，并把实际执行写进交付说明。

- 测试并行（2026-11-26）：去掉 `RUST_TEST_THREADS=1`。并行全量连续两次 794/794 通过，耗时 79s→41s；确需串行的测试在测试内部加锁，不再全局串行。
