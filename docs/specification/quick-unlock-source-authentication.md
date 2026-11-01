# 配置后的快速 source 认证

F-04b Core 切片，产品开启 UI 与真实系统验收仍未完成。

`CoreHost::unlock_source_quick` 复用主密码认证原有的 source 快照、KDF/模型预算、source epoch、host generation 与 session 发布路径。可信 provider 必须验证完整受保护帧，Core 只同步接收一次、同线程的32字节 factor；材料不进入 DTO、日志或 Swift 业务状态。要求 durable Enabled 配置与唯一精确 Committed journal 匹配，冷启动不依赖旧 process receipt。

Quick 来源不能再次登记，普通只读 codec 不升 writer。取消、平台不可用、foreign、错误长度/回调次数、资源或格式失败不冒称密码变化；只有实际 KDBX 认证失败才撤销准确配置。持久撤销失败时 quarantine 本次 record，不能显示仍可快速解锁，也不假称 OS 项已经删除；Committed journal 保留精确清理责任。主密码入口仍可用。

## 最终发布有两重资格门

- provider 的 delivery gate 与 operation cancel 同门互斥，覆盖 protected read 成功后、KDF 期间才取消的窗口。Core 固定 host → config → provider 顺序，只在门内插入有界内存 session，不调用 OS、不做文件 IO。
- 配置缓存不足以授权。KDF 完成后、尚未取得 Core 锁时，可信 Store 的 `with_exact_current` 取得配置文件锁并读取完整168字节 expected；持同一锁进入 Core-only publication。另一进程已禁用而 OS 清理未完成时，旧缓存和旧 factor 也不能授权。锁不跨系统认证或 KDF。

publication 只能同步单次调用，异常返回、重复、错误 token、尾部错误或 panic 都精确回收本次新 token，保留旧 session。未实现 exact-current 的旧 adapter 默认拒绝，禁止退回缓存授权。

Core local-write 36组定向回归及全workspace/allfeatures/alltargets严格Clippy通过，证据见 evidence/quick-unlock-source-core-2026-11-02/。包括 provider-only KDF取消、旧缓存磁盘已禁用、journal不匹配、冷读、异常回执和旧adapter拒绝。实际 macOS 文件/双进程、Rust→Swift联合真实KDBX及应用构建证据由平台接线切片另行记录，不能用内存端口替代真实系统验收。

固定30/37完成、7未完成；F-04b继续开放。
