# FRB 与 Native 共享 Host：架构决策

日期：2026-10-28。本文件记录当时的架构选择；单静态库与共享注册表已落地，类型化接口应按实际调用链及 [第一原则](architecture-boundaries.md) 核对。

## 结论

`vault_bridge` 与 `vault_native` **不能各自链接一份 `vault_host`**，也不能靠未解析 C ABI 直连；已实测后者启动挂起。正确做法是：

**把 FRB API 放进 `vault_native` 本身，只保留一个 Rust 静态库、一个 HostRegistry。**

## 原因

- 两个 staticlib 会各自携带 `vault_host::HostRegistry` 的静态单例；
- `-force_load` 让两套代码都进入进程，产生两个状态源；
- FRB 通过未解析 C ABI 调用 Native 时，运行时出现启动挂起（2026-10-28 实测），不适合继续；
- 规格要求 Rust 是唯一业务状态源。

## 当时的实施步骤（A-05i；当前单静态库与 HostState JSON 已落地）

1. 在 `vault_native` 增加 `frb_api` 模块，定义 `host_state(handle)` 等只读函数，直接使用本 crate 的 `hosts()`；
2. `flutter_rust_bridge.yaml` 的 `rust_root` 改为 `crates/vault_native`，生成绑定；
3. 删除 `crates/vault_bridge`，避免第二静态库；
4. 在 `AppInfo.xcconfig` 对 `libvault_native.a` 使用 `-export_dynamic`，必要时 `-force_load`，保留现有 `kl_*` C ABI；
5. Dart 端用 FRB `hostState` 替换 `synchronize` 的 MethodChannel 读取，旧通道保留 fallback；
6. 验证：
   - unlock/lock/shutdown 后 epoch 撤销；
   - FRB 返回的 generation/sessions 与旧 snapshot 一致；
   - 单元/集成/全量发布验证；
7. 验证通过后再删除手写 HostState JSON 路径。

## 风险

- `vault_native` 当前是 `rlib/staticlib/cdylib`，加入 FRB 会增大静态库并引入 Dart API 符号；
- codegen 后必须 `cargo fmt --all`，否则全量验证的 fmt gate 失败；
- 不能在双桥并存时出现第二状态源；切换必须一次完成。
