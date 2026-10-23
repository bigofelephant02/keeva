# ADR 001：Rust Core 与独立原生入口

日期：2026-10-20。状态：接受分层与 Foundation ABI 方向；FRB 产品集成待 F4 验证。

## 决策

`vault_domain` 定义有限投影/错误，`vault_application` 持有会话和 ports，`vault_kdbx` 隔离第三方库，`vault_native` 提供 C ABI。核心不依赖 Flutter/Dart/FRB。Swift harness 分别验证静态和动态链接，扩展仍须经过实际签名 target 的 F3 验收。

Foundation 当前 ABI v5（保留 v1/v2/v3/v4 入口），为同步实验入口，仅供合成数据验证。密码/keyfile 借用调用者缓冲区，库内临时 key 由 codec 管理；不保留主密码用于未来保存。组合凭据及存在性 flags 见 [ADR 011](011-composite-credentials-and-keyfiles.md)，只读 source/ticket 与跨层撤销见 [ADR 014](014-read-source-binding.md)。查询使用调用者提供的缓冲区，仅返回标题/用户名/ID，protected 标题和用户名默认省略。调用者负责清理投影内存。

宿主和会话句柄在进程内单调分配且不复用，达到整数上限即拒绝；跨进程传递无效。单会话 lock 增加 epoch 并释放文档；host lock_all 清除所有会话并撤销已经开始的 unlock 发布。close/destroy 再次调用返回 InvalidHandle。shutdown 不等待 KDF 完成，但禁止其结果重新发布。

## 替代与后果

FRB 可减少 Flutter 接线工作，保留为主应用候选；Swift/Kotlin 不依赖它的初始化。全产品统一 C ABI 可减少入口差异，但需要承担 Dart 内存与异步协议维护，因此等 F4 同场景验证后再决定。

首切片不包含异步回调/订阅，不承诺 ABI 稳定。同步查询在锁之前完成计算时可能晚于锁返回到调用者，必须用 epoch 拒绝迟到投影；不能声称 lock 能擦除调用者已经持有的数据。panic unwind 被 ABI 截获后撤销本 native image 的全部宿主；OOM/abort/非法指针不受此保证保护。

## 后续关卡

F2 的头部/KDF/有界解压/XML 和 keyfile 读取已实现并验证；多算法独立互操作、LocalProvider 和独立客户端写入保真仍待验收。F3：真正扩展与 OS 授权。F4：异步执行、有界事件、多 Engine 单一状态镜像。未经这些关卡，禁止作为真实凭据存储产品发布。

后续更新：ADR 015 已接受 Foundation 有界轮询事件与原子生命周期快照；异步推送与实际多 Engine 仍待 F4。
