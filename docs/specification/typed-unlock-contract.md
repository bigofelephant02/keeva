# 普通解锁的类型化合同

2026-11-01，A-05ao，Release53。普通主密码解锁由Flutter→FRB `unlock_vault`→同一Rust HostRegistry完成；Swift旧普通 `unlock` 产品分支已删除，不再收到普通解锁密码，也不再选择可编辑/只读codec。恢复草稿在本切片初版独立保留；现已由A-05ap迁移并删除restoreUnlock，见typed-recovery-unlock-contract.md。创建及私有恢复副本等其余凭据流程仍未全部离开Swift。

## 职责与身份

Swift `prepareUnlock` 只提供当前选择的host/source、平台是否具有恢复workspace、一次性ticket；reset、lock和discard撤销票据。Rust请求只有主密码及文件能力引用，立即将password String置于Zeroizing；空字符串保留为显式空主密码，超预算拒绝，不把它当缺失凭据。requestEditable仅表达平台能力请求；Rust决定codec，只有UnsupportedFormat才尝试只读fallback，其他认证、预算或格式错误不重试。无local-product构建只能只读。返回host/source/session/epoch/editable和认证库名；editable是格式能力，写入仍须真实授权及typed writeState，不表示已经取得写权限。

Rust复核源epoch、hostgeneration、同一registry所有者、会话epoch与source关联；名字读取或最终门禁失败只清本次返回token。在途lock、shutdown和源替换撤销结果。abandon_vault_unlock使用Core原子close_token核对epoch后移除，调用方仅在结果未成功发布/已失效时使用；没有声称Rust可独立推断Native是否已接纳，也不另建pending状态源。

Flutter严格核对scope/返回身份、整数可表示性与当前operation，再用无密码的 `activateUnlocked` 接纳。Swift仅绑定现有安全作用域及本机窗口/输入/计时展示，接纳前后复核会话epoch。平台拒绝、迟到或响应失败时，Flutter精确关闭该Rust token并按selection/host/handle/epoch清对应Native展示；不全host锁、不撤销新票据。接纳后首状态读取失败也走同一清理，回归验证能重新解锁。未知传输异常统一固定文案，不记录底层错误、密码、字段或解密模型。

## 验证范围

Rust可编辑构建5组与默认只读构建5组，含真实空/非空密码、认证/预算、错误不fallback、跨host/source、lock/shutdown/替换/名字阶段撤销与epoch精确清理；Application77、严格workspace/all-features Clippy及Foundation66阶段通过。FRB真实codegen后仅cargo fmt整理生成导入顺序；C ABI13与FRB协议2不变，无新C业务入口。

Flutter全量802通过；随后仅收窄失败结果平台清理的最终修订通过13项adapter/窗口/lifecycle定向与analyze，不能冒称最终修订又执行全量802。测试传输中的legacy unlock仅位于test-only SyntheticRustApi，不是产品fallback。

Release52合成GUI错误密码拒绝、纠正密码解锁、lock后重解锁；最终53冷启动解锁并正确显示认证库名/条目、lock清除内容通过。输入合成cipher SHA保持不变。真实只读格式/在途竞态GUI、完整VoiceOver、恢复解锁/创建/另存迁移和发布关仍开放。证据：evidence/typed-unlock-2026-11-01/release53-verification.json与截图。

复现：`cargo test -p vault_native --features local-product typed_unlock --locked`、默认features同名测试、`cargo test -p vault_application --locked`、严格workspace Clippy、`python3 scripts/verify_foundation.py`；Flutter固定工具链下运行 `fvm flutter test`，最终定向为 `test/vault_unlock_test.dart test/lifecycle_test.dart`。实机只能使用内部合成副本，不读取真实库。
