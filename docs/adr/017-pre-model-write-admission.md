# ADR 017：模型构造前的字典与引用准入

日期：2026-10-21。状态：接受读取身份防护与开发写入准入；生产保存资格尚未放行。

## 写入准入

第三方模型可能将重复键/UUID、缺失引用或特殊历史结构合并、丢弃，甚至在建立内部句柄时触发 panic。不能只在模型构造后检查写回资格：损失的信息届时已不可见。开发 writer 因而在认证、有界解压之后、第三方模型分配之前依次执行结构、字典与引用检查。不改变密码学算法，不启用新的产品保存入口。

- 字典按其真实作用域去重：每份当前/历史 Entry 的 String 和 Binary 分开，Meta/Group/Entry CustomData 各自独立。键将普通文本、CDATA、字符引用和预定义实体合并后比较；同名跨容器合法。缺少 Key/Value 的项拒绝。
- Group 与当前 Entry UUID 必须非空、唯一；自定义图标 UUID 在其池内唯一。历史 Entry UUID 必须属于所属当前 Entry；允许历史在 owner UUID 元素之前出现。历史内再次嵌套历史拒绝。已删除对象不当作活动对象。
- 当前和历史附件 Ref 必须指向实际 inner-header binary 记录；存在但未验证保真的 legacy XML binary pool 保持拒绝。Group/icon/entry 引用先收集、后解析，允许前向引用和零值可选引用，未解析引用拒绝。此策略可能将客户端可读但含悬空引用的库保留为只读，不能叫作文件损坏。
- 写入仅接受目前验证的 XML 1.0。未知 XML/属性/注释和外层 comment 继续依 ADR 012 拒绝。保护属性取值、全部可选标量、header/inner-header 保真与生产只读原因仍需后续完成；通过这些检查不能直接标记数据库“可安全保存”。

所有检查都在已有 32 MiB payload / 24 MiB XML、深度/节点/事件/文本限额内；不输出键名、字段或 XML。检查器只保留键和 UUID 索引，不复制完整解密模型。它们不是全进程常驻模型/KDF/队列资源预算。

## 读取身份防护

负向认证样本暴露：历史 Entry UUID 与当前 Entry 不符时，固定第三方库会依据历史 UUID 访问 owner map，可能经过其 expect 路径。相同 UUID 的不同活动对象也可能损坏内部图。因此生产只读 codec 也在模型构造前检查必要身份不变量，映射为现有 InvalidDatabase，避免让畸形输入先构造内部句柄。

读取身份检查仅识别模型实际消费的 KeePassFile/Root/Group/Entry/History/Meta/CustomIcons 路径，未知扩展子树保持不透明，不把其中同名 Group/UUID 当对象。读取不套用写回的悬空可选引用/legacy binary pool 政策。副作用是重复活动身份、缺失/零身份及不属于当前 Entry 的历史在模型分配前被拒绝，而非发生 panic 或静默合并；未改 ABI、错误码、epoch 或第三方源码。

## 合成证据与边界

- 官方 pinned KeePass 引擎生成并重打包认证负向样本，增加当前/历史字典重复、重复活动 UUID、当前/历史附件悬空引用、历史身份不符、自定义图标/previous-parent 悬空引用。生成器和固定低成本凭据仅在显式 fixture 工具中；不成为应用加密 API。
- 独立工具结果按实际记录：一些异常库仍可由 KeePass/KeePassXC 读取，另一些被拒绝；KeePassXC 对重复 group UUID 样本出现超时，测试在 5 秒后结束该子进程。超时不算兼容通过，也不冒充正常拒绝。
- 每个负向样本的开发 writer 均必须在创建输出前拒绝，输入与原始源 hash 不变。生产 Core 的身份异常返回 InvalidDatabase；其他悬空可选引用的只读能力保持。负向结果见 `docs/f2-write-admission-evidence.json`。
- 正向回归包括 KeePass 引擎 24 个算法/凭据样本与 KeePassXC 7 个配置样本的语义、历史、附件、header custom data 比较；常规 Foundation 另验证 Rust/Swift 生命周期和 16 点 SIGKILL 存储恢复。

只读原因 DTO/界面、写权限能力、生产事务适配、dirty/恢复交互与资源/性能证据仍待完成，目标继续 active。默认 Native 依赖图继续排除开发 writer。实际 OS stale/权限移除、物理故障、F3/F4 与真正产品保存不由这些检查替代。
