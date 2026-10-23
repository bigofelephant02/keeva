# ADR 008：KDBX 头部、KDF 与有界解压/XML

日期：2026-10-20。状态：接受 F2 读取资源限制；异步任务、取消、排队准入和常驻模型总预算待验证。

## 背景与决策

32 MiB 加密文件限制不能约束 KDF 的内存与计算成本。固定版本 `keepass 0.17.0` 的 KDF 路径将 Argon2 的 u64 参数转换为 u32，VariantDictionary 数字读取还假设长度合法。不能依靠事后检查或 ABI catch_unwind 作为输入验证。

在 `vault_kdbx` 适配器中，先确认 KDBX 4.0/4.1，再以借用切片扫描外层头部，之后才调用第三方有界 parse。Domain/Application 与 ABI 不变，不复制字段内容、不记录字典值。头部预检不做密码认证，不替代 codec 的 SHA-256/HMAC 校验。

| 项目 | 当前上限/策略 |
|---|---|
| 外层头部 | 含 12 字节版本头、字段头和结束字段，最多 64 KiB / 64 个字段；后续 64 字节 hash/HMAC 不计入头部预算但必须存在 |
| VariantDictionary | 最多 64 项，键最多 128 字节；标量长度、UTF-8、终止符、重复键严格检查；KDF 和 public custom data 都检查 |
| AES-KDF | 最多 10,000,000 rounds；种子必须为 32 字节；兼容两个 AES-KDF UUID |
| Argon2d / Argon2id | 内存最多 256 MiB，iterations 最多 100，parallelism 最多 8；memory × iterations 最多 8 GiB；先检查上限和乘法溢出，再交给 codec |
| Argon2 参数有效性 | 内存为整 KiB 且至少 parallelism × 8 KiB；iterations / parallelism 非零；盐 8–64 字节；版本 0x10 / 0x13 |
| 未实现语义 | 未知 KDF UUID/参数（包括 codec 忽略的 secret/associated data）返回 UnsupportedFormat，不静默忽略 |
| 错误 | 超预算返回既有 ResourceLimit，畸形结构返回 InvalidDatabase；未支持格式返回 UnsupportedFormat；错误中无文件内容 |
| 同时执行 | 每个 native image 的所有 KdbxCodec 实例共用一个解锁互斥门，最多一个 KDF/解压/建模在执行；等待时不持有 CoreHost 状态锁，发布时仍需 generation 检查 |
| 解压输出 | inner header + XML 最多 32 MiB；gzip 流式读取最多预算外一个探测字节并在追加前拒绝，未压缩模式在复制前检查 |
| inner header / 附件 | 附件最多 1,024 个、合计 16 MiB；检查固定宽度、重复字段、flags、长度、结束字段；XML 内嵌 gzip 附件也占用累计 16 MiB 预算 |
| XML | 最多 24 MiB、64 层、100,000 节点、400,000 事件；每个元素直接文本累计最多 1 MiB、每元素最多 32 属性、属性值最多 4 KiB；DTD/处理指令/非 UTF-8 声明拒绝 |

头部除 comment 外的字段不允许重复。结束字段接受标准 CRLFCRLF 和本项目固定 codec 合成写入器产生的空值；独立客户端 fixtures 仍须验收。

最初的 Argon2 10 iterations / 1 GiB 工作量门槛拒绝了用户专门创建的 KeePassXC 测试库（64 MiB、79 iterations、4 lanes）。因此采用以上有限上限，并将同一 native image 的解锁串行执行；不修改输入文件或降低其 KDF 参数。设备/扩展性能测量仍待完成。

## 第三方补丁维护

固定的上游没有有界解压接口。`vendor/keepass` 保留 MIT 许可证和上游指纹，提供 opt-in `parse_kdbx4_limited`：认证后流式解压，在 inner header 分配和 XML 模型反序列化前调用适配器预检；在旧 XML 附件解压路径执行累计预算。密码学实现没有修改。

`keeplune.patch` 为完整差异；常规验证先反向应用补丁并检查原始文件 SHA-256，再运行补丁的两个定向单测。上游未使用的 native dev-dependencies 已移除，避免其新版本要求高于项目固定 Rust。上游原 parse API 保留原行为，但产品适配器不调用它。

## 后果与重新评估条件

这些是当前实验读取入口的准入上限，不是创建数据库的 KDF 默认值，也不是实际峰值内存或耗时保证。一个 native image 内同时执行的 KDF 数量已受限，但未限制全部调用者的排队数、多个动态库副本/进程或多个常驻解密模型的总成本。超预算库直接拒绝，不自动降低 KDF。上限必须在未来扩展/设备预算与性能测量后重新评估。

未选择自行重写密码学/解密路径，也未把第三方完整解析放进 Core。释放模型仍不保证所有秘密副本清零；未经过产品安全审计。F2 文件存储恢复、独立客户端完整字段保真等关卡尚未通过，没有新增保存 API。

测试覆盖预算边界、极端整数、总工作量、重复字段/键、畸形标量、截断、头部/字典上限和真实合成 AES/Argon2 解锁，增加认证压缩炸弹、XML 深度/文本/节点/属性和 inner header 附件限额。补丁定向单测验证 gzip 边界/CRC 与旧 XML 压缩附件的累计预算。不运行恶意 KDF，也不把同库生成/读取视为独立互操作证据。

2026-10-22 补充：ADR 024 为同一 CoreHost 的直接／source 解锁增加四个真实工作名额与 64 会话预留；撤销后由实际工作返回归还，不建立无界 Core 等待队列。多个 host／image、常驻模型与编码中间缓冲区的全局字节预算仍未完成。
