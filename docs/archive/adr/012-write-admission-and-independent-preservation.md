# ADR 012：独立保真与未知结构的写入准入

日期：2026-10-20。状态：接受开发 fixture 检查；不批准产品写入。

## 决策

读取与写回资格分开验证。只读 codec 可以接受它能安全读取但未完整建模的内容；不能因此推导出它能安全写回。生产 Native 继续没有写入入口。

`vault_kdbx` 的 `write_safety` 只在 test / dev-fixtures 构建。开发 roundtrip 先做头部/KDF/资源预检，在认证解压后的 payload 回调中检查固定 codec 实际建模的 XML 层级与属性，再分配第三方模型。未知元素/属性、未知嵌套、无法保留的注释和头部 comment 一律拒绝。singleton 字段重复和容器中的非空白混合文本也拒绝。允许任意 CustomData 键和值，不把用户/插件的字典键当 XML schema 名称。

这个检查仅是结构准入：不证明所有字典重复键、UUID/引用关系或全部可选值语义。未来产品 writer 必须继续完成这些语义约束和保真验收，向 Application 提供可显示的只读原因；不能直接把 dev-fixtures 模块开关作为产品写入许可。

独立保真比较不能只导出 XML。KDBX public custom data 在外层头部；附件在 inner header。KeePass 引擎比较器因此同时比较所有七类 typed public custom data，并将当前/历史附件引用替换为实际字节摘要，保留字符串保护标记、组/历史顺序、元数据与自定义数据时间。仅归一化字典顺序、二进制池 ID，并排除 Generator/HeaderHash。KeePassXC 会在读取时重写 `_LAST_MODIFIED`，该客户端比较排除此值，由 KeePass 比较器精确核验。

## 已执行证据

- 固定官方 KeePassLib 2.61.1 C# 源码与原始 ZIP 指纹逐文件核对，格式/加密源码不变。headless 适配与工具依赖锁见 `foundation/interop/keepass/README.md`。不将适配引擎运行描述为已执行 packaged GUI/platform 验收。
- KeePass 生成的 4.1 丰富合成库：三种 KDF × 两种外层 cipher × password / combo / keyfile-only / empty-password-combo，共 24 用例。Core 读取、错误凭据、Rust 另存、KeePass 语义/历史字节比较、KeePass 再保存及 Core 重开、KeePassXC 读取/语义/当前附件字节通过。
- 该验证发现 `keepass 0.17.0` 未建模 `MasterKeyChangeForceOnce`，会静默丢失 true。已添加第三方适配模型/XML 往返字段和 true/false/absent 回归；上游 fingerprint 不变，完整本地 diff 更新。24 个独立样本现在全部包含 true，并通过比较。没有修改密码学算法或 Native ABI。
- 九种比较器突变被拒绝：force-once、回收站、public custom data、保留键、custom data 时间、图标名称、历史独占附件字节、字符串保护状态、历史顺序。
- 四个带有效认证信息的未知元素/属性/XML 注释/外层 comment 样本，KeePass、KeePassXC 与 Core 均读取成功；开发 writer 在创建输出前拒绝，源与原始样本 hash 不变。生成器仅对固定合成 AES fixture 使用 pinned KeePass 私有 key helper 重打包，明确不属于产品 API，也不复用到真实凭据。

命令、哈希和范围见 `docs/f2-keepass-evidence.json`。这些证据补齐特定格式场景，但不替代真实路径授权/协调、产品 dirty/恢复流程、资源测量、物理故障、签名扩展或安全审计。

后续 ADR 017 增加重复字典键、UUID/历史/附件与可选引用的开发准入，以及生产读取的必要身份防护；仍不是完整生产写回资格。
