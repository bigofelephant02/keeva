# vault_platform_contract

范围：`crates/vault_platform_contract`。仅测试，不进产品构建。

- 职责：原子能力合约测试与假平台流程测试（[测试规则](../../guides/testing-rules.md) §2）——`Platform` trait、通用执行器 `drive`、只实现能力清单的 `FakePlatform`（`src/lib.rs`、`tests/contract.rs`）；以及平台清单一致性测试（`tests/inventory.rs`）：Swift 宿主通道方法与 `config/first-principle-platform-ports.toml` 双向一致、`keeplune.h` 与 `vault_native` C 导出一致。
- 禁止：被任何产品 crate 依赖；为让测试能跑而给产品加开关、ABI 或 feature；在 `FakePlatform` 里保存业务状态。
- 新增或删除平台能力时，inventory 测试会点名漂移的方法或符号：先改 [架构边界](../../guides/architecture-boundaries.md) 能力清单，再改 toml，最后改代码。
- 入口：`make test`。
