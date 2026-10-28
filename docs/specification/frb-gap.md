# flutter_rust_bridge 合同差距（A-05）

日期：2026-10-28。

## 现状

V1 规格选定 `flutter_rust_bridge`（FRB）作为 Flutter ↔ Rust 桥接。当前实现使用：

- Rust `extern "C"` ABI；
- Swift `CoreBridge` / `FlutterMethodChannel`；
- Dart `coreChannel` 手动 JSON 编解码；
- Swift harness + Rust tests 验证。

这满足业务状态源、epoch 撤销和独立客户端验证，但**不是规格指定的类型化 FRB 合同**。

## 为什么没有直接替换

- 现有 ABI 已覆盖 host/session/source/local-save/recovery/backup 等高风险生命周期；
- 直接引入 FRB 会同时改变异步边界、错误映射、锁/撤销时序与 Swift App Sandbox 权限；
- 需要重新审计所有现有故障注入与崩溃时序，不能只生成 Dart 绑定；
- 2026-10-28 已安装 `flutter_rust_bridge_codegen 2.13.0`；但尚未把 `flutter_rust_bridge` crate/Dart 包、codegen 产物和静态库链接到 macOS 构建，不能声称合同已迁移。

## 迁移门槛

1. 建立 `bridge/` crate + FRB 配置，生成类型化 Dart API；
2. 先迁移一个只读垂直切片（例如 HostState / groups page），保留现有 ABI；
3. 对 lock/shutdown/in-flight result 做 epoch 撤销一致性测试；
4. 再迁移 unlock/edit/save/recovery 等写入路径；
5. 双桥并存期间禁止两套状态源；
6. 完成 KeePassXC/故障矩阵回归后再删除 Swift 手写 JSON 路径。

## 结论

`A-05` 未完成，不能以“现有通道已类型化”勾选。它是 V1 架构门槛，不是 UI 细节。


## 下一步（A-05e）

1. 新建 `crates/vault_bridge`，仅暴露一个只读垂直切片（HostState）；
2. 加 `flutter_rust_bridge` 2.13 依赖，生成 `frb_generated.rs/dart`；
3. 将 `libvault_bridge.a` 加入 `OTHER_LDFLAGS`，与 `libvault_native.a` 并存；
4. 用 Dart 端类型直接替换 `BridgeHostState` 的 MethodChannel 读取；
5. 验证 epoch 撤销测试与双桥并存无第二状态源，再提交；
6. 未完成前 A-05 保持未勾选。
