# vault_native

范围：`crates/vault_native/src`、`include/keeplune.h`。

- 职责：把共享 Rust 暴露给宿主——FRB（`api.rs`、`frb_handler.rs`，`frb_generated.rs` 为生成文件）与同步 C ABI（契约见 `include/keeplune.h`）；以效果指令（`effect.rs`）驱动平台原子能力；`panic_boundary.rs` 隔离 panic。
- 禁止：在桥接层新增业务判断；让平台保存或比较 epoch/generation。
- ABI 变更同时更新 C header、Swift harness、错误映射与生命周期契约。FFI 入口统一放行 `too_many_arguments`。
- 入口：`lib.rs`、`api.rs`、`effect.rs`。
