# ADR 041：正式单文件目录存储与恢复命名空间

状态：阶段 A 实施中；正式适配器保持独立 opt-in，默认 Native 和产品界面未启用写入。实际回归与独立客户端结果见对应证据。

## 授权合同

`vault_storage/authorized-storage` 提供 `AuthorizedFileState` 与同步借用的 provider，不依赖合成 marker、固定凭据、Flutter 或 Swift 类型。state 只保留目录 dev/inode、确切单个 basename 和有界版本观察表；不保留路径、FD 或平台授权。一次选择／授权对应一个 state，重新授权不能借用旧 state 的观察版本。

构造与每次 bind 都要求调用者提供 NamespaceFence；所有 IO 继续通过共享 FD 适配器的检查，rename／link／unlink 都必须经 fence 发布。命名空间回调保持只做单个短 syscall，禁止在其中批量 IO、hash、fsync 或重入 Core。IO 拒绝仅通知当前 accessor 记录标志，真正授权撤销仍须在 lease／scope／Core 栅栏外完成。Rust 类型不证明 OS scope，也不能验证调用者是否给出了真正的 Native 授权；后续 Native 注册表必须负责这个合同。

普通用户目录不要求 0700。新快照、备份与 journal 仍为 0600，打开拒绝 symlink／非 regular file／FIFO，读入与版本检测复用长度、内容 SHA、descriptor 前后和 named identity／时间校验。basename 接受 Unicode、空格和大小写后缀，最多255 UTF-8 bytes；不接受空名、斜杠、NUL或点开头名称。点开头文件当前不能经此适配器写入，避免与内部恢复命名空间混淆；这不是产品已支持任意本地文件名的声明。

## 共享事务与 journal v2

既有路径／借用FD fixture 保留 marker、0700、ASCII命名限制及 `KLSTORE1` 的105字节格式。正式适配器使用相同事务引擎，但采用137字节 `KLSTORE2`，额外记录确切 basename 的SHA256，并将该 scope 纳入checksum。旧/新加密摘要与备份核对方式不变；正式恢复拒绝无scope的旧journal及scope不符的journal，不猜测覆盖。

正式目录内使用一套固定隐藏 lock／new／backup-new／intent／restore 名字，备份按basename摘要命名。选择整个目录而非每个拼写分别建锁，避免在不区分大小写或Unicode规范化的卷上使用别名绕开正在进行的事务。另一个文件遇到pending intent同样需要恢复；只有原来的确切文件名可以执行该恢复，其他名称包括拼写别名返回Conflict并保留证据。Native 后续需要持久保留原选择的确切名称，不能从失败时的任意输入推断恢复对象。

create-only 发布使用hard link，直到清理临时链接前，目标与new具有相同inode属于正常状态；不能把这直接判断为攻击或删除目标。异常／孤立临时链接清理只删除sidecar目录项，保留独立目标目录项。

备份、最后复查、原子发布、文件／目录同步、CommitUncertain和显式恢复继续沿用既有合同。CooperatingWriters不升级为任意外部writer的原子CAS；最后复查与rename之间仍有不配合协议的竞争窗口。进程SIGKILL不等于掉电，普通fsync也不宣称F_FULLFSYNC或文件提供商保证。

## 验证与下一项

正式特性单独编译与测试，组合特性保持fixture隔离。新增回归覆盖普通目录／中文名称、单目标和重新绑定、外国目录与旧授权版本拒绝、symlink／保留名拒绝、真实权限拒绝通知、撤销、全部错误阶段、外部修改、坏checksum／错误scope／旧journal、备份校验和缺失目标恢复、孤立hard link清理。

内部强制退出harness扩展到路径／fixtureFD／正式目录三个适配器，每个create／replace八阶段，共48点；正式目录用中文basename和0755目录。独立客户端工具增加 `--authorized-directory`，沿正式多字段编辑、Core发布栅栏及新适配器检查24组合和实际编辑候选48点强制退出。CLI仍强制新建marker合成输入及固定合成凭据，只输出汇总／hash，不接受用户库或在产品中提供入口。

本切片不改变Native ABI6、不编译新writer进默认Native、不操作用户库／窗口。没有新的实际沙盒联合保存证明，也没有磁盘持久加密草稿。下一项为持久恢复、正式Native保存桥及编辑／保存／冲突界面；完整产品目标和十项验收保持未完成。
