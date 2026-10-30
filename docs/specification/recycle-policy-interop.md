# 停用回收站：独立客户端定向验证

本记录属于 F-03 当前库设置和回收站删除流程，不是完整 V1 / F2 放行报告。仅使用内部合成库与合成凭据。

## 已验证

- 正式 `NativeLocalWriteBinding` / Rust Core / 实际临时目录保存：AES KDF + AES cipher，密码、组合凭据、仅密钥文件、空密码组合四种模式。
- 每种凭据执行单条永久删除、分组永久删除、84 层回收容器祖先拒绝三个场景，共 **12 场景 / 24 快照**。
- 第一快照只停用回收站：原回收容器 UUID、当前及历史字段、当前/历史-only 附件、既有合成自定义数据和公开头字典均保留。
- 单条删除独立核对历史/附件随所属条目删除、准确 tombstone；分组删除核对子分组和条目 tombstones，并清理其他当前条目及历史中的 `PreviousParentGroup` 引用。
- 即使回收站停用，也拒绝删除其 84 层祖先、回收容器本身和根组；拒绝 trash 请求，不自动永久删除。这些拒绝不增加 revision，两个快照密文字节完全一致。
- KeePassLib 2.61.1 的原 `Canonical` 完整比较、独立重存后再次比较全部通过；没有新增忽略项。KeePassXC 再核原生启用标记 / UUID、保护配置及逐个当前附件的实际字节。历史-only 附件由独立 KeePass 引擎比较真实字节，不以仅检查引用代替。
- 四项复用产物保护测试、Python 导入/静态检查、严格 Swift 6 typecheck，以及当前 C# 工具构建和基础保存/读取检查通过。

完整 JSON、加密文件 hash、Native 构建来源及日志见 [recycle-policy-interop-evidence.json](recycle-policy-interop-evidence.json)。证据已保存到 `docs/specification/evidence/`，不依赖 target 缓存继续存在。

## 复现

普通入口保留原有 6 算法组合 × 4 凭据 × 8 阶段验证。新增 `--disabled-policy` 只运行本切片，`--profile` / `--credentials` 可显式选范围。以下命令不启动 Cargo，而是复用已单独验证的正式 Native Release 静态库，并重新编译当前 Swift harness：

```sh
python3 -m unittest discover -s scripts -p test_verify_recycle.py
python3 scripts/verify_recycle.py --disabled-policy --reuse-native-build \
  --native-archive-sha256 "$KEEPLUNE_VERIFIED_NATIVE_SHA256" --profile aes-aes
```

`KEEPLUNE_VERIFIED_NATIVE_SHA256` 必须来自当前源码已成功构建的 `target/local-product/verified-native-build.json`。未提供 hash、实际 archive 不匹配、archive 缺失或 Rust/Cargo/header 输入晚于 archive，验证均拒绝继续。验证输出同时记录复用 artifact 的实际 hash 和输入观察指纹，不把旧产物冒充当前源码构建。首次缺缓存时先准备固定的内部 KeePass 工具，再由统一构建入口生成 `target/local-product/release/libvault_native.a`。

首轮尝试因新 Python glue 错把 `stage` 参数传给既有 `checked` 而失败；改为复用原 `probe` 后完整 12 场景重新运行通过。未修改产品实现或放宽比较器来绕过失败。

## 仍未证明

- 本轮只跑 AES-AES 开发 fixture；不等于其他算法组合或原 24 组矩阵全部重新通过。
- Scope backend 为合成注入，不能代替真实 App Sandbox 目录授权、系统书签或 GUI 验收。
- 这里只检查既有高风险分类确实要求备份；实际平台快照创建、失败阻断及产品弹窗流程仍需单独实测。
- 不据此勾选 F-03m、F-03、A-04 或完整 V1 发布关卡。
