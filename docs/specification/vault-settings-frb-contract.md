# 当前库设置类型化只读合同（F-03o）

2026-10-30。承接 F-03n，不增加写入资格或产品设置表单。

`query_vault_settings(host_handle, session_handle, epoch)` 通过现有 HostRegistry 调用 CoreHost.vault_settings。查询前后复核会话/模型，返回 epoch/revision 与名称、原始 HistoryMaxItems/HistoryMaxSize、回收站状态/组标识；None、-1 和非整 MiB 值不会被默认值替换。C ABI 10 与 FRB 协议 2 未改变；重新生成并配对提交 Rust/Dart 绑定及内容哈希。

Dart 只调用类型化查询，无 MethodChannel 回退。历史上限保留 BigInt 精度；投影校验 epoch 与 revision，snapshot.matches 比对完整 host/handle/epoch/selection。未来 UI 发布结果仍须检查自己的操作代次。稳定错误映射为用户可操作说明，未预期传输异常统一脱敏。

验证：新增 Rust 两项覆盖原始值、跨 host/旧 epoch/移除 host 拒绝、锁定/关闭撤销在途读取；Dart 14 项覆盖空值、无限制、零、超过2^53与signed64最大值、错误和无回退。Flutter 全套362项、analyze、Native all-features/all-targets严格Clippy通过，Native all-features全套23项及doc-tests通过。常规完整Foundation正在运行，结果另补；不宣称已通过。测试中的 MethodChannel adapter 仅位于 test/flutter_test_config.dart，不进入产品。

这些是 Rust API 与 Dart 测试替身的合同证据，不能冒充实际 FRB wire、设置 GUI、Sandbox 或 VoiceOver 验收。产品表单、metadata 写入、高风险备份、回收站配置和完整设置验收仍缺。当前安装的应用仍是稳定窗口 build16，不包含本次尚未交付的读取接口切片。
