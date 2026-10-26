# Keeplune 进度

用户范围更新（2026-10-23）：本次个人试用版仅支持 KDBX 4.1。KDBX 3.x／4.0 的兼容、转换和升级均不在本阶段范围；此前相关计划和ADR作为历史记录保留，不再作为当前任务或验收前置。继续完成4.1建库、日常管理、安全体验与安装交付，完整产品目标仍未完成。

更新：2026-10-23，macOS 本地完整个人试用目标实施中，产品 ABI v6。当前源码已接入合格4.1字段编辑保存与恢复／关闭选择，并通过独立应用首个闭环；完整建库／管理／另存及安装交付仍待完成；此记录描述实际结果，不等同产品可发布。

## 已完成

- F0：四层 Rust workspace、Rust 1.92.0 固定工具链、Cargo.lock、开发/验证说明、可选 rsproxy 配置、ADR 001。
- F1 首切片：独立 Rust Core、内存 StorageProvider 条件提交、真实合成 KDBX 4.1 主密码解锁与分页摘要、lock/close/shutdown、Native ABI v1、Swift 原生 harness。
- 句柄不复用且不跨宿主接受；同会话锁定增加 epoch；全宿主锁定与 shutdown 撤销已开始但未完成的解锁发布。
- 分页不序列化完整数据库，不返回密码/笔记/OTP/附件，protected 标题/用户名省略。
- Rust workspace 测试 9 项通过，包括 1,000 次会话释放、并发解锁撤销、内存存储冲突、错误密码、截断/篡改、ABI 空指针/失效句柄和 unwind 后宿主失效。
- `cargo fmt --check`、Clippy `-D warnings`、macOS arm64 release 原生库构建通过。
- Swift 静态链接和动态链接两种 harness 均通过真实合成库的解锁/查询/锁定/关闭；短缓冲区不写入部分结果。静态 harness 的依赖清单中没有 Flutter/Dart。
- `aarch64-apple-ios` release 原生库交叉构建通过；仅证明编译/链接，不代表已在 iPhone 或签名扩展运行。

## F2 第一切片：头部/KDF

- 在第三方 parse/KDF 之前检查 KDBX 4.1 外层头部：64 KiB、64 字段，拒绝重复字段、截断、非法定长字段和畸形 VariantDictionary；同时检查 public custom data 字典，避免畸形数字交给第三方定长读取。
- 初始 AES-KDF 上限为 10,000,000 rounds；Argon2d/id 上限为 256 MiB、10 iterations、8 lanes，memory × iterations 上限 1 GiB（Argon2 工作量门槛已由下面第二切片调整）。拒绝超大 u64 参数，避免第三方转换 u32 时截断；这些准入值不是产品 KDF 默认参数或实测资源保证。
- 未支持 KDF UUID/参数直接拒绝；不静默忽略 Argon2 secret/associated data。具体策略、兼容结束标记和限制见 [ADR 008](adr/008-resource-preflight.md)。ABI、错误码、epoch 生命周期保持原合同。
- 新增 6 项回归测试，覆盖头部/字典边界、畸形标量、重复键、极端整数、组合预算，以及实际合成 AES/Argon2d/id 文件解锁；超预算 AES 参数经 CoreHost 解锁入口返回 ResourceLimit。
- 常规验证全部通过：workspace 共 15 项测试，fmt、Clippy `-D warnings`、macOS release 构建，以及 Swift 静态/动态 harness。仅使用合成数据库和合成凭据；没有执行独立客户端、真机、性能或安全审计。本次没有重跑 iOS 交叉构建。
- 本次命令：`KEEPLUNE_CARGO_ARGS='--config config/cargo-china.toml --offline' python3 scripts/verify_foundation.py`；完整输出：`target/f2-preflight-verification.log`（不进入 Git）。
- 当时 F2 尚未放行：解压、inner header、XML 资源限额与并发总预算未实现；后续实现和实际验收如下。

## F2 第二切片：有界读取与独立客户端 smoke

- 维护 `keepass 0.17.0` 的最小本地有界读取补丁：保留许可证、registry archive checksum、上游源文件指纹和完整 diff；常规验证反向应用补丁并核对指纹。没有改动密码学算法，Domain/Application 与 ABI 合同不变。
- 认证后限制 inner header + XML 解压输出最多 32 MiB，XML 最多 24 MiB/64 层/100,000 节点/400,000 事件，单元素直接文本累计 1 MiB，最多 32 属性/属性值 4 KiB；在模型反序列化前拒绝超限。DTD/处理指令/非 UTF-8 声明拒绝。
- inner header 定长/重复/flags/结束字段校验；最多 1,024 附件、累计 16 MiB。旧 XML gzip 附件也执行累计二次解压预算，避免只限制外层 gzip。
- 用户明确为本项目新建并提供 KeePassXC 测试库。检测为 4.0、Argon2d 64 MiB / 79 iterations / 4 lanes；已用只读开发工具验证解锁、分页、锁定和关闭，前后 SHA-256 一致。原文件仍被 Git 忽略，凭据经关闭回显的标准输入传入，不保存密码或字段/投影。
- 增加 4.0/4.1 只读策略；3.1 与未来未知版本明确拒绝。由于上述正常客户端调优参数被初始上限拒绝，Argon2 上限调整为 100 iterations / memory × iterations 最多 8 GiB，仍限内存 256 MiB、8 lanes。每个 native image 共用一个 codec 解锁互斥门，避免并发运行多份 KDF；这不等于排队数或全部常驻模型的总内存已受控。
- 新增可重复 `scripts/verify_keepassxc.py`：本机 KeePassXC CLI 2.7.12 创建的 3.1 库按策略拒绝；Rust 4.1 合成库经独立客户端添加组和 Unicode 条目、保存后，Core 验证总数、正确/错误密码、分页/锁定/关闭通过。KeePassXC 保存结果为 4.0，因此这只证明窄互操作，不能证明 4.1 字段保真。见 ADR 009。
- 常规验证通过：workspace 共 23 项测试、补丁 2 项定向测试、上游指纹检查、fmt、Clippy `-D warnings`、macOS release、Swift 静态/动态 harness。覆盖认证压缩炸弹、XML 深度/文本/节点/属性上限、附件预算、gzip CRC 和旧 XML gzip 附件累计预算。
- 命令：`KEEPLUNE_CARGO_ARGS='--config config/cargo-china.toml --offline' python3 scripts/verify_foundation.py` 与同环境 `python3 scripts/verify_keepassxc.py`。日志分别为 `target/f2-payload-verification.log` 和 `target/keepassxc-read-verification.log`。补丁测试初次受未用上游测试依赖的新版 Rust 要求影响，已删除这组未被打包源代码引用的 native dev-dependencies，并固定独立测试 lockfile 后通过。
- 证据汇总：`docs/f2-read-evidence.json`。未执行 iOS 重编、真机/扩展、设备性能或安全审计；未新增产品写入 API。F2 的 LocalProvider/故障恢复、keyfile 和 KeePass/KeePassXC 完整保真仍未通过。

## F2 第三切片：keyfile / 组合凭据 / ABI v2

- Application 新增调用期间借用的 `UnlockCredentials`，密码与 keyfile 都是可选组件；`None` 密码与 `Some("")` 严格区分，没有组件返回 InvalidArgument。Domain/Application 不依赖第三方凭据类型；会话不保留解锁凭据。
- 适配器支持 raw32、hex64、XML v1（1.0/1.00）、XML v2（2.0）和任意普通文件 SHA-256。XML v2 验证 Hash 与 32 字节 key 的 SHA-256 前 4 字节一致；已识别但损坏的 KeyFile XML 不降级哈希。固定 64 字节 canonical hex 交给第三方，绕开其未校验的 XML v2 路径；中间密钥缓冲区使用 Zeroizing，调用者仍需清理自己的副本。
- keyfile 输入最多 1 MiB，KeyFile XML 最多 64 KiB/64 事件、结构限制、Data 最多 4096 字节/Version 最多 32 字节；重复、异常结构、DTD/实体/处理指令和未知版本拒绝。错误新增 InvalidKeyFile（native code 12），有效但错误的 keyfile/组合仍为 AuthenticationFailed。详见 ADR 011。
- Native ABI 更新为 v2，保留所有 v1 函数；新增 `kl_vault_unlock_with_keyfile` 与 PASSWORD/KEY_FILE 存在性 flags。同步更新 C header、Rust 错误映射和 Swift 静态/动态 harness。未知/空 flags、非法借用参数失败清零 token；epoch/generation 生命周期不变。
- Rust workspace 28 项测试通过（Application 7 / KDBX 20 / Native 1），另有 2 项 codec 补丁测试通过。新增测试覆盖三种 KDF（AES/Argon2d/Argon2id）与三种主密码状态、keyfile 形态、缺失/错误组件、空密码区别、坏 checksum/结构/资源限制以及在途组合解锁的 lock_all/shutdown 撤销。
- fmt、Clippy `-D warnings`（含开发 fixtures）、release 构建与 Swift 静态/动态 harness 通过。Swift 实际调用 v2 检查 password/keyfile/组合解锁、坏 checksum/错误组合、失败 token 清零和锁定后的旧 epoch 拒绝。
- `scripts/verify_keepassxc.py` 已扩展：KeePassXC 2.7.12 实际生成 v2 keyfile 并修改临时合成库的组合密钥。Core 与独立客户端均通过组合/keyfile-only 两种模式下的 XML v1/v2、raw32、hex64、任意文件哈希读取；坏 checksum 两端拒绝，Core 拒绝有效但错误的 keyfile，读取前后文件 hash 不变。只在临时合成副本上修改密钥，未使用用户提供的原文件。
- 实际命令为同环境 `python3 scripts/verify_foundation.py` 与 `python3 scripts/verify_keepassxc.py`；日志为 `target/f2-keyfile-verification.log` 与 `target/keepassxc-keyfile-verification.log`，证据为 `docs/f2-keyfile-evidence.json`。
- 本次没有新增生产写入入口、LocalProvider、UI 或签名扩展；没有进行 iOS 重编、真机、设备性能或安全审计。F2 的文件恢复与完整 4.1 字段保真仍待执行。

## F2 第四切片：本地事务 / 显式恢复（开发 fixture）

- Application 的 StorageProvider 新增能力声明与独立 StorageError：Conflict、Unavailable、RecoveryRequired、CommitUncertain 等状态不带底层 I/O 文本/路径；不是 Native ABI 的新增错误码，ABI 保持 v2。MemoryStorage 改为进程内唯一 opaque token，增加不同 locator/provider 版本不能互用的回归测试。
- 新建 `vault_storage` 适配器 crate，只在 `dev-fixtures` 下导出本地事务。FixtureWorkspace 创建私有临时目录/标记，provider 保持目录生命周期，限制平面 locator、拒绝穿越与符号链接，文件 0600/目录 0700。默认 Native 依赖图排除此 writer，常规验证自动检查；本次没有新增真实用户库的覆盖路径。
- 同一 locator 的参与进程通过持久锁文件协调。版本同时比较加密字节 SHA-256、dev/inode、长度及 mtime/ctime，提交前再次检查，拒绝陈旧 token、外部原地修改或原子替换；create-only 目标已存在不覆盖。
- 事务持久化同目录 `.new`、完整旧快照备份和带校验和的 intent，再发布并同步目录。发布后的错误返回 CommitUncertain，不能标记保存成功。create-only 用 hard link 发布，清理临时链接会改变 ctime，已修正为清理后重新观测再返回版本。
- 显式恢复只接受已知旧/新摘要；目标缺失时只从摘要匹配的备份 create-only 恢复。未知外部内容返回 Conflict 并保留现场，损坏 journal/备份拒绝恢复，未猜测覆盖。普通 read_snapshot 遇到 intent 返回 RecoveryRequired。
- 新增 9 项存储单测，通过创建/替换/重开/备份、两 provider 与外部修改、锁排他、8 阶段错误映射、实际目录权限拒绝、孤立事务清理、缺失目标/损坏备份、路径/尺寸限制和目录生命周期。磁盘满为部分写入后的 StorageFull 注入，未执行物理满盘。
- `storage_fault_harness` 对 create/replace 各 8 阶段暂停子进程并真正 SIGKILL（signal 9），验证参与进程排他、锁随进程退出释放、重开/恢复、完整旧/新 KDBX 或尚未发布创建时的原始缺失；恢复出的库经真实 codec 再次解锁、分页、锁定/关闭，旧备份字节一致。
- 完整 Foundation 通过：默认 workspace 29 项测试 + 开发存储 9 项 + codec 补丁 2 项，fmt、Clippy 全目标/开发 fixtures `-D warnings`、macOS release、16 个 SIGKILL 点、Swift 静态/动态 ABI v2 harness。命令仍为 `KEEPLUNE_CARGO_ARGS='--config config/cargo-china.toml --offline' python3 scripts/verify_foundation.py`，日志 `target/f2-storage-verification.log`，证据 `docs/f2-storage-evidence.json`。
- 具体协议及能力边界见 ADR 007：条件替换仅对配合协议的写入者成立，最终复查与 rename 之间的非配合外部写入窗口未消除。未做断电/物理满盘/网络卷、真实 bookmark 授权撤销/协调、设备性能或安全审计；仍无产品 UI、文件写入 ABI 或 signed extension，F2 和 macOS MVP 尚未放行。

## F2 第五切片：KeePassXC 4.1 丰富内容比较

- 新增 `scripts/verify_preservation.py`：在临时目录用 Python 组装合成 XML，经 KeePassXC 2.7.12 导入/保存为实际 4.1，再经有界 Rust codec 读取/另存，最后由 KeePassXC 重开、导出并比较。原始独立客户端文件字节不变；每个输出记录加密文件 SHA-256 和版本。
- 除保留原配置外，验证 AES-KDF / Argon2d / Argon2id × AES-256 / ChaCha20 六种输出配置。检查头部 KDF/cipher UUID 确实匹配用例，全部由 KeePassXC 成功认证/导出；Core 再开、分页、锁定/关闭通过。六种配置的低成本参数只在显式合成 fixture 中使用，尚非每种算法均由独立客户端生成的输入矩阵。
- 比较覆盖数据库元数据、组 tags、QualityCheck=False、PreviousParentGroup、图标 UUID/名称/修改时间/字节、自定义数据、两份有序历史、删除记录、Unicode/空字段及导出表示中的 protected 字段。两个当前条目的共享附件由 KeePassXC 分别导出并逐字节核对；历史比较引用关系，尚未独立提取只存在于历史中的附件。
- 比较器保留组/历史顺序，归一化字典顺序和二进制池 ID；通过七种内容突变和历史倒序负向检查。排除 Generator/HeaderHash，以及 KeePassXC 在解析时改写的保留 `_LAST_MODIFIED` 值（依据固定 2.7.12 的 `CustomData::set/updateLastModified` 源码）；该保留键的精确保真仍须 KeePass 引擎核验，不能由排除规则视为通过。
- 新增的 `roundtrip_synthetic_fixture` 仅由 `dev-fixtures` 导出，固定合成凭据/文件名、要求合成目录标记，并用 create_new 生成结果，不覆盖独立输入。未新增 Native 写入 ABI，未修改格式或加密算法代码。
- 实际验证：`KEEPLUNE_CARGO_ARGS='--config config/cargo-china.toml --offline' python3 scripts/verify_preservation.py`，7 个用例通过，证据 `docs/f2-preservation-evidence.json` / `target/keepassxc-preservation-verification.json`。Foundation 完整回归 29 + 9 + 2 项、fmt、Clippy、release、16 点 SIGKILL、Swift 静态/动态 ABI v2 通过，日志 `target/f2-preservation-foundation.log`。
- 独立 KeePass 工具准备：官方 2.61.1 源码 SHA-256 校验通过；.NET SDK 10.0.401 最初下载截断被 SHA-512 拒绝，分段补齐后校验通过，仅解压在 `target/interop-tools`。`scripts/prepare_keepass_interop.py` 重现下载/校验；`scripts/verify_keepass_engine.py` 验证全部上游 C# 源码与 ZIP 一致、锁定工具依赖后构建/运行。Headless 适配明确排除 UI/翻译/文件事务，以抛错 shim 代替不可用平台 API；未修改 KDBX/XML/加密算法源码。详见 `foundation/interop/keepass/README.md`。工具的内存合成 4.1 读写、protected 字段和组 tag 检查已通过；上游构建有 155 条旧 API/Windows 平台警告，不能将这一启动检查计为完整保真、GUI 客户端或平台 API 验收。
- F2 仍未放行：KeePass、保留键/历史独占附件、未知字段拒绝覆盖、嵌套组/回收站、完整组合凭据与独立算法输入、真实路径授权协调和资源测量仍待验证。

## F2 第六切片：KeePass 完整算法/凭据样本与未知结构准入

- `scripts/verify_keepass_preservation.py` 由固定官方 KeePassLib 2.61.1 headless 引擎生成 24 个实际 4.1 合成样本：AES-KDF / Argon2d / Argon2id × AES-256 / ChaCha20 × password / combo / keyfile-only / empty-password-combo。源/输出头部 UUID 验证算法真实匹配；正确凭据、错误密码/错误 keyfile、Core 分页/锁定/关闭均通过。
- 每个样本经 Rust 有界读取/另存后，由 KeePass 重新解密并比较完整模型导出的内存语义，随后 KeePass 独立再保存，Core 重开通过。KeePassXC 2.7.12 同时独立读取前后文件、比较 XML 表示并导出两个当前附件的实际字节。仅生成新文件，源 hash 不变，不输出字段/XML。
- 新增覆盖嵌套组、回收站、组/条目 previous-parent、两份有序历史、仅历史持有的附件字节、共享附件、自定义保护状态、保留 `_LAST_MODIFIED`、custom data 修改时间、图标元数据与删除记录。KeePass 比较器没有排除保留键；七类 public custom data 的类型与 wire value 另外纳入比较，避免只比较 XML 漏检头部数据。九种语义突变均被比较器拒绝。
- 独立样本暴露第三方 `keepass 0.17.0` 丢失 `MasterKeyChangeForceOnce=true`。已补模型/XML 读写字段和 true/false/absent 回归，更新完整 vendor diff，原始 upstream 指纹不变。24 用例全部包含 true 并已通过；未改动密码学算法、Domain/Application 或 Native ABI。
- 新增仅 test/dev-fixtures 的结构写入准入：未知 XML 元素/属性/嵌套、注释、头部 comment、重复 singleton 和容器非空白混合文本拒绝。此为固定 codec 的结构检查，尚不证明所有字典重复键或引用关系；产品仍无 writer，不把 fixture 准入等同生产写回资格。
- `scripts/verify_unknown_preservation.py` 对四类未知内容生成带合法 HMAC 的合成样本。KeePass/KeePassXC 与 Core 均认证读取成功，开发 writer 均在创建输出前拒绝，源与原始样本未变。生成器使用 pinned KeePass key helper 重打包固定合成 AES fixture，仅供 adversarial fixture，不作为产品加密代码。
- 实际命令为同 `KEEPLUNE_CARGO_ARGS='--config config/cargo-china.toml --offline'` 环境的 `python3 scripts/verify_keepass_preservation.py`、`python3 scripts/verify_unknown_preservation.py`、`python3 scripts/verify_preservation.py` 和 `python3 scripts/verify_foundation.py`。前述 24 + 4 用例及既有 KeePassXC 7 用例通过；Foundation 默认 30 + 开发存储 9 + vendor 3 项、fmt、Clippy、release、16 点 SIGKILL、Swift 静态/动态 ABI v2 通过。日志为 `target/keepass-rich-preservation.json`、`target/unknown-preservation-evidence.json`、`target/f2-keepass-foundation.log`，证据汇总 `docs/f2-keepass-evidence.json`，决策见 ADR 012。
- 这是带明确 headless 适配的官方引擎与已安装 KeePassXC CLI 验证，未执行 packaged KeePass GUI 或 Windows 平台 API 验收。F2 仍未放行：生产写回资格/只读原因、真实路径授权协调、dirty/恢复交互、队列与常驻模型预算、性能/物理故障证据尚缺，F3/F4 和产品 UI 尚未实现。

## F2 第七切片：原生文件能力 / 实际沙盒只读授权

- 新增 `native/apple/FileAccess.swift`：原生侧持有 security-scoped bookmark/URL，借助 opaque capability + generation 管理读取授权；Rust 继续管理 vault/session/editing/storage 决策。没有将授权对象转换为 Rust 路径字符串，也没有新增 Native 文件写入 ABI。
- read-only bookmark 恢复使用 withSecurityScope + withoutUI，stale 明确拒绝，scope start 失败无普通路径回退。成功 start 始终配对 stop；revoke/revokeAll/shutdown 取消在途 coordinator、撤销 capability 并阻止结果交付，解析 bookmark 期间的全量撤销也受 generation 约束。
- 只读 regular file，最多 32 MiB；读取在真实 NSFileCoordinator accessor 内，使用其提供的 URL，对照 descriptor 前后及 named-path 身份/mtime/ctime/长度和完整加密摘要。每 registry 限 64 grants / 4 in-flight reads，bookmark 最多 1 MiB；这不等于 Rust 全部模型/KDF/队列资源预算已完成。
- 测试发现 Foundation 自己可能在 accessor 之前阻塞于 FIFO。已将 regular-file 检查前移，并在 accessor 内以 no-follow/nonblocking open 再校验；真实 symlink/FIFO 均拒绝。类型预检与 Foundation 访问之间的敌意路径变化仍需后续审计，不声称消除了所有 namespace 竞态。
- 常规 Foundation 已新增 Swift 6 `-warnings-as-errors` harness，证明真实 bookmark 解析、另一进程协调 writer 导致读者等待/释放恢复、撤销取消实际等待、一个读者取消不影响另一个、在途 shutdown 不发布、准入/大小限制、scope 配对、实际原子替换 observation 变化，以及加密读取结果经现有 Rust ABI 解锁/分页/锁定/关闭。harness 中 stale/permission-denied 分支为注入故障，单独标明。
- 另执行 `verify_mac_file_grant.py` 的 prepare/select/restore/collect：临时 AppKit helper 以 ad-hoc 签名启用 App Sandbox、read-only user selection 和 app-scope bookmarks。首次启动对真实生成合成库的直接读取被 OS 拒绝，系统 NSOpenPanel 选取后真实 scoped read + Rust 解锁通过；退出后第二次独立启动，直接读取仍被拒绝，保存的只读 bookmark 恢复成功。两个阶段均验证撤销后的旧 capability 不能读取，样本 SHA-256 未变。
- 全部操作只用脚本生成且加密 SHA-256 固定的 synthetic.kdbx；helper 的 bookmark/result 保存在专属测试 container，bundle/样本位于忽略的 target/mac-file-grant。没有读取用户真实库、使用 Developer ID identity/Keychain 凭据或修改系统安全设置。该 helper 不是 F3 Credential Provider。
- 实际常规命令为 `KEEPLUNE_CARGO_ARGS='--config config/cargo-china.toml --offline' python3 scripts/verify_foundation.py`；默认 Rust 30 + 开发存储 9 + vendor 3、fmt、Clippy、release、16 点 SIGKILL、Swift 静态/动态 ABI v2 和新文件能力 harness 全部通过。日志 `target/f2-native-file-access.log`。交互沙盒命令/两个阶段结果见 `docs/f2-native-file-access-evidence.json` / `target/mac-file-grant/evidence.json`，合同见 ADR 013。
- F2 仍缺 Rust StorageProvider/host-event 接线、read-write 保存授权/事务协调、OS 实际 stale/权限移除、dirty/恢复交互和资源/设备测量；此切片不替代 F3 签名扩展、App Group/Keychain 或 F4 多 Engine 集成。

## F2 第八切片：只读文件源与跨层撤销

- Rust CoreHost 注册只读 source，由单次 read ticket 控制 Native I/O 的发布；ReadOnlySource 实现 StorageProvider，明确禁止 commit。URL/bookmark 留在 Swift，Rust 管理缓存、版本、pending read 与会话；见 ADR 014。
- Native ABI v3 保留 v1/v2 入口及错误码，同步维护 C header、Swift 静态/动态 harness、失败输出清零与生命周期合同。source unlock 支持主密码/keyfile/组合；重放或过期 ticket 拒绝。
- NativeReadSourceBinding 将 grant revoke/revokeAll/shutdown 同步传给 Rust，析构清理 source。注册时已撤销的授权失败；source 刷新删除旧会话，锁定取消 pending read/KDF 发布。lock_all/shutdown 清空 source 与缓存；不提供文件写入入口。
- 常规 Foundation 全部通过：Rust 默认 34 项（Application 12 / KDBX 21 / Native 1）、开发存储 9、vendor 3、fmt/Clippy/release、16 点 SIGKILL、Swift 静态/动态 ABI v3、Swift 6 文件 harness。新增测试覆盖各层撤销、读取暂停时旧 Rust 会话同步失效、晚到快照拒绝、跨 host/ticket 重放、64-source/4-pending/64 MiB 缓存限制。
- 命令为常规入口，日志 `target/f2-source-binding.log`，证据 `docs/f2-source-binding-evidence.json`。本次只运行合成非沙盒 source 接线；此前实际 App Sandbox 选取/恢复证据仍只覆盖 ADR 013 的直接字节解锁路径，新 binding 尚未在沙盒重验。
- 此切片没有 host 事件订阅、自动变更监听、OS 权限变化侦测、产品编辑/保存/恢复或全进程资源预算；F2/F3/F4/M1 均未宣称完成。

## F2 第九切片：有界事件与生命周期恢复

- Rust CoreHost 持有每 host 最近 256 个失效事件，每次最多 64 个，消费者各自持有唯一 stream/sequence cursor。查询/尺寸探测不消费记录；慢消费者溢出明确要求重新同步，不返回貌似完整的残缺增量。
- 新增同锁采集的生命周期快照：host generation、session handle/epoch/unlocked/source、source handle/epoch/has_snapshot/read_pending。没有条目、字段、路径、bookmark、凭据或模型序列化。source/session 变更与通知同锁发布；失败/被撤销的迟到结果不新增成功状态。
- ABI v4 保留 v1/v2/v3 与原错误码，新增 caller-owned JSON snapshot/events，限制 64 KiB。C header、Swift 静态/动态解码 harness、零输出/短缓冲区与恢复合同同时维护；见 ADR 015。
- 常规验证全部通过：Rust 默认 37 项（Application 15 / KDBX 21 / Native 1）、开发存储 9、vendor 3、fmt、Clippy、release、16 点 SIGKILL、Swift 静态/动态 ABI v4、原生 Swift 6 文件能力/撤销 harness。新增测试覆盖独立快慢消费者、分页与溢出、外来/未来 cursor、并发快照一致性和迟到结果不改变游标；Swift 用真实合成库验证锁定快照与漏事件恢复。
- 命令为常规入口，日志 `target/f2-host-events.log`，证据 `docs/f2-host-events-evidence.json`。没有重跑沙盒或独立客户端格式矩阵，未引入写入路径。
- 目前是非阻塞轮询协议，无 callback/subscriber/后台执行器；两个 cursor 测试不能算两个真实 Flutter Engine。F4 推送/界面集成、跨进程同步、OS 权限变化、写回资格/read-write 授权、dirty/恢复与资源预算仍待验收。

## macOS 可运行 Foundation 预览（ADR 016）

- 用户要求优先推进到 Mac 可运行软件，新增 `apps/desktop`：固定 FVM Flutter + 单 Engine 窗口，临时 MethodChannel/Swift/Rust ABI v4 接线，只读内置合成库/文件选择、主密码、摘要、分页筛选与锁定。无编辑/保存入口，不将此视为 F2/F3/F4/M1 全部放行。
- `fvm flutter --no-version-check build macos --release` 已通过，产物 `apps/desktop/build/macos/Build/Products/Release/Keeplune.app`（Apple Silicon）。codesign deep/strict 校验通过；已实际启动并看到解锁窗口和错误密码提示。文件选择 read-only/bookmark App Sandbox entitlements 存在；真实外部选文件路径未在该 Flutter 应用验收。
- Flutter analyze、离线 widget 迟到 unlock 在 lock 后丢弃的测试通过。真实 macOS integration test 在正确示例密码后未显示条目而失败，日志 `target/macos-app-integration.log`，没有宣称解锁端到端通过。同一合成库的 Rust 只读开发工具验证成功、bundle/source SHA-256 一致，待排查 Flutter 输入/传输/原生接线。
- 用户要求自行测试后停止自动操作应用窗口；当前不重启或替换其运行实例。启动/构建入口 `scripts/run_macos.py`，运行边界/未验收项见 ADR 016。原生仅持文件 capability 映射，Rust 为业务状态源；FRB/Riverpod、多真实 Engine、keyfile UI 和产品安全尚未验收。

## F2 安全保存目标：首轮修复与字典准入（2026-10-21）

- 已创建新的目标模式任务。用户手测成功单独记录；通过控制器布尔断言定位集成测试失败在模拟键盘未注册，已显式注册/清理测试键盘并增加平台任务的有界状态等待。
- `python3 scripts/verify_desktop.py` 使用独立应用名、bundle ID/container 和 target 构建目录。实际 macOS Flutter 集成已通过错误密码、正确解锁、筛选、锁定清理与二次打开；不操作用户现有窗口。该测试使用模拟键盘，不替代 OS 输入法/OpenPanel 验收。日志 `target/macos-isolated-integration.log`。
- 开发 writer 在第三方模型分配前增加重复字典键检查：String、Binary、Meta/Group/Entry CustomData 以及历史的独立作用域；合并 XML text/CDATA/实体后的键再判断重复，缺失 Key/Value 拒绝。正常跨容器同名键允许。产品仍无 writer。
- 官方 KeePass 认证负向样本从 4 扩至 10 个（增加当前/历史 String、Binary、entry/meta CustomData 与转义键重复），Core 可只读认证，开发 writer 均在创建输出前拒绝，源 hash 不变。KeePassXC 拒绝三个重复 String 样本，接受其余，按实际结果记录，不将拒绝算互操作失败或伪称全部接受。日志 `target/f2-dictionary-admission.log`。
- 随后增加 UUID/历史/附件与可选引用的开发准入，并将必要身份检查前移到生产读取模型构造之前（ADR 017）。负向与正向回归结果见下；生产只读原因、写授权/事务协调、dirty/恢复尚未完成，目标保持 active，F2 未放行。

## F2 模型前身份与引用验证结果（ADR 017）

- 活动 Group/Entry UUID 与自定义图标唯一性、历史身份归属及当前/历史附件、group/icon 引用检查已落地。前向引用和跨容器同名键允许；legacy XML binary pool 与尚未验证的 XML 1.1 写回拒绝。该开发准入仍不等于生产写回资格。
- 畸形历史身份样本暴露第三方历史句柄可能触发 expect 的路径。生产只读 codec 现在也在模型构造前校验必要身份不变量，将重复/缺失/零活动身份、历史身份不符映射为 InvalidDatabase；未知扩展路径保持不透明，可选悬空引用的只读能力不套用写入政策。
- 17 个认证负向样本全部在创建开发输出前拒绝，原始/变异输入 hash 不变。Core 无超时/internal error；重复活动身份与历史身份不符在模型前返回 InvalidDatabase。KeePassXC 对重复 group UUID 样本超过 5 秒，被测试终止，明确记录超时而不是兼容通过。
- 正向 24 个 KeePass 算法/凭据样本及 7 个 KeePassXC 配置保真全部通过。常规 Foundation 默认 Rust 43（Application 15 / KDBX 27 / Native 1）+ 开发存储 9 + vendor 3、fmt/Clippy/release、16 点 SIGKILL、Swift 静态/动态 ABI v4 与 Swift 6 原生能力 harness 全部通过。日志 target/f2-reference-*.log，汇总 docs/f2-write-admission-evidence.json；Flutter analyze 无问题。
- 隔离 macOS 运行证据见 docs/macos-runtime-evidence.json。下一项为生产只读原因/完整取值语义及写权限/事务生命周期，目标保持 active；未重新构建或操作用户正在使用的 Keeplune 窗口。

## F2 写回状态与只读原因（ADR 018）

- Domain/Application 新增粗粒度 WriteStatus，区分 writer 未放行、格式尚未完整验证、未知结构、重复键、未解析引用、无存储源/只读源和缺少写权限。当前 can_save 始终为 false；资格查询不产生事件，遵守 handle/epoch/lock/revoke/shutdown 生命周期。
- 只读 codec 在同次认证后的有界 callback 中收集格式限制，借用 Fn + 局部 Cell 替代全局暂存或二次解密；vendor opt-in callback 扩为 lifetime 借用，未改算法或原始指纹，完整 patch 反向校验通过。未启用生产 writer。
- ABI v5 保留所有旧函数及错误码，新增 session_write_status JSON 查询，C header/Swift 静态动态/失败输出/生命周期合同同步更新。桌面只显示固定码的本地化原因，锁定后清空；迟到 unlock/status 均不能恢复视图或发起分页。
- Rust 默认 45 项（Application 16 / KDBX 28 / Native 1）+ 开发存储 9 + vendor 3、fmt/Clippy/release、16 点 SIGKILL、Swift 静态/动态 ABI v5 与原生 Swift 6 能力通过。17 个负向可读样本的具体粗粒度限制与 24 个正常保真样本的基础限制均通过；保真/源不变继续通过。日志 target/f2-write-status-*.log，证据 docs/f2-write-status-evidence.json。
- 离线 Flutter 2 项生命周期测试通过；隔离 macOS App 集成验证只读原因披露、锁定清空和二次打开，输入仍为注册测试键盘。用户现有窗口和原 build 未被操作/替换。下一项：独立 write grant 与授权事务、完整取值资格及 dirty/恢复；目标保持 active。

## F2 独立目录写权限与发布撤销（ADR 019）

- 新增 NativeWriteDirectoryAccess，独立 WriteDirectoryCapability/intent 类型，不能自动从只读 grant 升级。URL/bookmark 只在 Native，scope 获取/释放、目录 FD 身份、32 grants / 4 resolving / 4 active 限额和 generation 撤销均已实现。
- 同步 borrowed FD lease 结束后关闭并拒绝再用；批量 staging 与短原子发布分开，发布在 grant mutex 栅栏内与撤销串行化。已完成的发布不假装回滚；Rust 后续仍须处理 uncertain/恢复与最终 epoch。尚未连接到 Core 保存或主应用 target，无 ABI 变更。
- Swift 6 严格 harness 通过真实目录 FD IO、过期 lease、解析/访问准入、staging/发布撤销竞争、目录身份替换、symlink/FIFO 以及真实跨进程目录协调等待/取消；scope 配对通过。
- 独立 ad-hoc App Sandbox helper 的 select / restore-readonly / restore-write 三次进程均通过：授权前实际写入被系统拒绝；只读 bookmark 实际不能写，伪造 write-intent envelope 也不能突破 OS 权限；明确 write bookmark 可冷启动恢复并完成 scoped/coordinated 合成探针，撤销后拒绝。所有探针清理，marker SHA-256 不变。只选择脚本生成目录，没有操作用户主应用窗口。
- 常规 Foundation 45 + 9 + 3、fmt/Clippy/release、16 点 SIGKILL、Swift ABI v5、既有读取能力与新目录能力均通过；日志 target/f2-write-authority-foundation.log，证据 docs/f2-write-authority-evidence.json。不是 Developer ID/F3 或生产保存验收。下一项为 borrowed FD 授权事务与 Rust save/dirty/恢复接线、外部冲突及合成修改独立重开闭环；目标 active。

## F2 借用目录 FD 事务（ADR 020）

- 收尾暂停时的事务重构：路径 fixture 与新 FD adapter 共享同一事务/恢复引擎，保持版本观察、备份、intent、原子发布及 CommitUncertain 合同。Domain/Application ports 与 ABI v5 不变。
- FdFixtureState 仅持目录身份与有界观察表，每次操作重新借用 FD；不保存/复制 descriptor，不转换为路径。相对 IO 使用 rustix，保留 forbid(unsafe_code)，拒绝 traversal/symlink/FIFO，最多读取 32 MiB；只编译进显式 dev-fixtures，默认 Native 图仍无 writer。
- 路径 9 项回归和新增 FD 9 项测试通过，覆盖重绑定与外来版本/目录、目录改名、不标记/不私有/非目录拒绝、外部原子替换/原地修改、最后复查冲突、8 阶段注入错误、实际权限拒绝、备份恢复和坏现场保留。
- storage_fault_harness 扩至 path/FD × create/replace × 8 阶段，共 32 个真实 SIGKILL 点，均验证排他、恢复完整旧/新加密库或创建前不存在、备份及 Rust KDBX 重开。不是硬件断电测试，也不是条目修改后的独立客户端往返。
- 常规 Foundation 最终通过：默认 Rust 45、开发存储 18、vendor 3、fmt/Clippy/release、32 点 SIGKILL、Swift 静态/动态 ABI v5 和原生读/目录能力。日志 target/f2-fd-transaction-foundation.log；证据 docs/f2-fd-transaction-evidence.json。
- 下一阶段明确为 Swift lease/发布撤销栅栏到 Rust 的开发桥接，随后 Core epoch/dirty/save/uncertain/recovery 与合成修改独立重开。此轮没有 Swift→Rust 写桥、实际沙盒 Rust 保存或生产写入；can_save=false，用户窗口与主 app build 未被操作/替换。目标工具仍保留先前 blocked 的 F2 总目标，新建阶段目标调用被拒绝；没有将未完成的总目标标记完成，工程按本阶段范围推进。

## F2 Native→Rust 发布撤销桥（ADR 021）与产品界面清理

- 新建独立 foundation/fixture_bridge workspace / 开发 ABI 1，仅同步借用目录 FD；fenced provider 的 rename/link/unlink 都通过封闭单 syscall 的 NamespaceMutation 与 Native grant mutex 串行化，批量 IO/hash/sync 不在栅栏中。运行时拒绝跨线程回调及零/两次 action；C header、错误/输出清零、Swift binding/生命周期合同同步维护。产品 ABI v5 不变，默认 Native 图/静态库都不含 writer/开发桥。
- Swift 6 跨层 harness 覆盖正常创建/替换/备份/过期版本、过期 lease、revoke/shutdown × 8 阶段的 16 个暂停点、create/replace × 4 namespace 的 8 个拒绝点、恢复 backup link 的撤销、新 Native authority 恢复及实际 FIFO/锁 FIFO 拒绝。撤销 staging 不等待，已发布结果不假装回滚；清理后才撤销时 intent 可以不存在，Clean 不代表本次保存成功，Core 仍需 attempted snapshot 身份。
- 验证遇到并行 mkfifo 子进程伴随瞬时 flock WouldBlock，测试未到目标注入点；移至 Swift 同进程构造并强化注入点断言后，8 次完整存储回归通过，不通过重试/放宽 Conflict 掩盖。临时诊断输出已移除。
- 最终常规 Foundation 全部通过：默认 Rust 45、存储 18、vendor 3、独立桥 ABI 测试 1、32 点 SIGKILL、fmt/Clippy/release、Swift ABI v5、读/目录能力及新事务桥。日志 target/f2-write-transaction-foundation.log，证据 docs/f2-write-transaction-evidence.json。本轮 scope 为注入后端，未声称实际沙盒 Rust 保存或独立客户端编辑往返。
- 用户明确要求产品不提供测试/调试能力，已永久记入 AGENTS.md。主应用删除 demo/示例密码与打包库、工程标签及内部资格面板，只有正常打开/解锁/浏览/锁定；开发验证不向用户暴露。Flutter 2 项生命周期测试与 analyze 通过，独立源码副本 release 构建、签名及无 kdbx 资源检查通过，日志 target/macos-clean-interface-release.log。
- 用户要求自行测试后立即停止独立集成自动化，因此本轮自动解锁不报通过。随后依用户明确要求重启一次干净 release，未代选密码库或输入密码；用户已反馈手测完成成功。新应用位于 target/macos-preview-source/build/macos/Build/Products/Release/Keeplune.app。
- 本阶段目标完成。用户授权继续自主推进，下一目标为 Core attempted snapshot/dirty/save/uncertain/recovery 与 epoch/权限撤销，再推进实际沙盒和合成条目修改的独立客户端验证。生产覆盖仍关闭；不新增产品测试/调试入口。

## F2 Core 保存状态机首切片（2026-10-22 / ADR 022）

- Core 的 model mutex 与 host 生命周期 mutex 分开，分页/格式查询/编码期间仍可锁定；迟到投影核对 epoch/revision。默认 ABI v5 和产品只读状态不变。
- Application 显式 dev-fixtures 内新增 revision/saved_revision、attempted ciphertext identity、编码/准备/保存/冲突/不确定/恢复状态、唯一 ticket、权限/source epoch、4 active/64 attempts/64 bindings 限额。Native 联合栅栏尚未接线。
- 保存成功须核对实际完整加密快照；成功/候选恢复更新 Core source 缓存并撤销同源其他旧模型，缓存预算失败时清除过时快照、不清 dirty。Source refresh begin、revoke、共享 source 锁定也撤销保存。重新授权、解绑、恢复不会丢失未保存 revision；未知外部内容保留记录。
- Core 27 项测试、默认 Rust 56、存储 18/vendor 3/开发桥 1、32 点 SIGKILL、fmt/Clippy/release、Swift ABI/权限/事务桥均通过；日志 target/f2-core-save-state-foundation.log。仍是合成模型，不宣称真实 KDBX 编辑或联合栅栏已经验收。
- 用户要求持续自主推进已登记新 F2 目标。下一项立即接独立合成编辑 codec 与 Core→Native 栅栏，再补真实加密库保存和独立重开；产品不新增示例/测试/诊断入口，不操作用户窗口，真实覆盖仍关闭。

## F2 真实合成编辑／Core–Native 联合保存（2026-10-22 / ADR 023、024）

- 新增仅开发功能的 SyntheticEditCodec，普通 KdbxCodec 始终只读。合成编辑保持标题保护标记、追加修改前历史、保持附件／元数据与原凭据，不改 KDF/cipher。官方 KeePass 的历史必须按时间追加，已为 vendor 增加 opt-in append_entry 与测试，原 add_entry/track_changes 不变；完整可逆 patch 通过校验。
- 独立开发桥更新 ABI v2，保留 v1 函数／布局；Core 保存 ticket 与 Native lease 在发布 syscall 前共同检查，Core→Native 固定锁顺序。Native 撤销在 grant mutex 外同步通知 Core，重叠撤销等待通知完成，旧 authority cookie 不撤销新授权；失败输出清零，发布后不确定状态优先于外围 lease 的撤销异常。产品 ABI 仍 v5，默认 Native 图／产物不含 writer 或开发桥。
- 真实合成 KDBX 的四种凭据完成修改／保存／完整备份／重开。lock、授权 revoke、shutdown × 八个事务阶段及四个 namespace 边界，共 36 点联合取消／恢复通过；恢复先取得独立新权限协调 sidecars，再交 Core 只读核对候选身份，不复活旧 token。原始在场的重新授权保留 dirty；候选在场才确认 saved。
- Core 补充同源单写绑定、禁止 refresh／解绑／重新绑定静默丢弃 dirty、真实 encoder permit 直到工作退出才释放，以及 cache 预算失败时拒绝迟到旧解码。随后每 host 的直接／source 解锁共享四个实际工作名额，提前预留 64 会话容量，超额在 codec 前拒绝；lock_all 不提前释放仍在工作的名额。全局字节预算、真实 KDF 中途取消及常驻模型预算仍未通过。
- 最新完整 Foundation 通过：默认 Rust 62（Application 33 / KDBX 28 / Native 1）、开发存储 18、KDBX 开发 29、vendor 4、独立桥 2；fmt／Clippy／release、32 点 SIGKILL、Swift 静态／动态 ABI v5、原生能力与事务／Core 保存 harness。最终日志 target/f2-unlock-admission-foundation.log；更早联合保存日志 target/f2-core-native-save-foundation.log。
- 新的独立编辑矩阵 24 例由 KeePass 官方 2.61.1 headless 引擎精确比较改动、保护状态、时间顺序历史、当前／仅历史附件字节，并再保存给 Core 有界重开；KeePassXC 2.7.12 同时比较 XML 与当前附件。实际编辑候选另通过 32 点进程 SIGKILL／完整旧新字节恢复。旧 KeePass 24、认证异常结构 17、KeePassXC 7 例回归通过；证据 docs/f2-edited-preservation-evidence.json 与 docs/f2-core-native-save-evidence.json。
- 修复旧 XC 比较器的变异定位：按固定合成 key，避免按字典第一项修改了被排除的保留键而漏检。另发现 XC 的 100ms 最低校准会随负载生成超过 Core AES 上限的输入；12 次诊断中两次被 ResourceLimit 正确拒绝。脚本保留产品上限，最多生成八个独立合成候选并记录超预算校准，选取预算内来源，不修改生成文件；七例重验通过。
- 新 verify_mac_core_save.py 的实际 App Sandbox helper 已构建／ad-hoc 签名，计划验证真实目录选择和独立冷启动恢复后的 Core 编辑／保存／备份／撤销／重新授权。但 macOS 锁屏，未完成选择，已关闭自己的 helper。此项明确待验收；旧 ADR 019 的平台 probe 不替代新联合接线。没有操作用户应用窗口或真实库。
- F2 总目标未标记完成。下一项为上述新沙盒 helper 的 select/restore/collect，以及跨 host／常驻模型／历史与编码中间缓冲区的资源预算，随后设计产品 dirty／冲突／恢复交互；产品继续无测试／调试入口，真实库覆盖仍关闭。

## F2 实际沙盒保存／跨 host 解锁准入（2026-10-22 / ADR 025）

- 新 Core／Native 保存 helper 的实际 App Sandbox 验收通过。真实系统面板只选择脚本生成合成目录；首次选择和第二次独立冷启动 bookmark 恢复，都先证明 OS 拒绝授权前写入，再完成 Core 编辑／条件保存／完整备份／重开、同步授权撤销、保留 dirty 的重新授权和锁定旧操作拒绝。共享池改动后重新构建再完整通过两阶段。仅使用固定 password 合成样本，四凭据与丰富历史／附件仍按既有分项证据记录。
- Application 默认构造的全部 CoreHost 现共享同一库映像 16 个实际解锁名额，保留每 host 四个和 64 会话容量预留。超额在 provider 复制／codec 前拒绝；关闭 host 不归还尚未退出的工作名额。跨两个 host 的真实暂停／关闭／继续／错误释放测试通过；产品 Native ABI v5 和 UI 不变。
- 最新完整 Foundation 全部通过：默认 Rust 63（Application 34 / KDBX 28 / Native 1），开发存储 18、开发 KDBX 29、vendor 4、独立桥 2；fmt／Clippy／release、生产图／符号隔离、32 点 SIGKILL、Swift ABI 与 36 点联合取消／恢复。日志 target/f2-cross-host-admission-foundation.log；证据 docs/f2-shared-unlock-evidence.json 和 docs/f2-core-save-sandbox-evidence.json。
- 本轮未读真实密码库、未操作用户主应用、未新增产品测试／诊断能力或真实覆盖入口。实际 sandbox 和显式 registry 撤销已验证；OS 外部移除权限侦测、不同 image／进程共享预算、常驻模型／缓存／历史／编码中间字节预算、设备测量与产品保存交互仍待验收，F2 未标记完成。

## F2 共享源密文字节预算（2026-10-22 / ADR 026）

- 增加同一 Application 库映像共享的 256 MiB ReadOnlySource 缓存／待发布密文预算，保留每文件 32 MiB、每 host 64 MiB。source refresh 在复制前原子预留，最终仍验证 ticket／epoch／本地预算。按 Vec capacity 收费，旧新替换需要同时支付两份；预算不足保留旧版本，可取消或待资源释放后重试。
- reservation 随实际缓存 buffer／provider 生命周期归还。删除 source、撤销、shutdown 不能提前归还仍被工作持有的旧缓存；字段释放顺序保证先释放 Vec 再归还额度。测试覆盖跨 host、晚退 owner、分配 capacity、溢出、错误池与替换重叠。
- 保存返回磁盘成功而共享缓存预算失败时，Core 保留 Uncertain／attempt，撤销旧模型和过时缓存；只有实际候选观察恢复并重新缓存后更新基线，不复活旧 token。新增小池回归完整覆盖此路径。
- 最新完整 Foundation 通过：默认 Rust 67（Application 38 / KDBX 28 / Native 1）、开发存储 18、开发 KDBX 29、vendor 4、独立桥 2；fmt／Clippy／release、生产图／符号隔离、32 点 SIGKILL、Swift ABI 和 36 点联合取消／恢复。日志 target/f2-shared-cache-foundation.log，证据 docs/f2-shared-cache-evidence.json。
- 本轮没有重跑独立格式矩阵或系统授权面板，先前沙盒／格式证据保留各自构建和合同范围；无用户库访问或产品调试入口。此预算不覆盖 read_snapshot 解码副本、Native／外部输入、SavePlan、MemoryStorage、明文模型／历史及 codec 中间缓冲区，也不等于 RSS 上限。继续这些资源预算与测量，F2 总关卡尚未放行。

## F2 不可变源快照解锁视图（2026-10-22 / ADR 027）

- Core unlock_source 不再调用 owned read_snapshot 克隆整份 Vec，而在短 source mutex 内取得 Arc<CachedSnapshot>，借用只读密文执行 codec。一个快照的并发解码共享同一 buffer 与 capacity 费用，旧快照在刷新／撤销后继续按实际视图生命周期占用 256 MiB 共享池，迟到结果仍检查 epoch／generation。
- 获得视图后立即释放 decoder 的 provider 引用，避免旧解码无意义地保留后来换入的新缓存。四个真实 Core 解码工作暂停时，输入指针均为原缓存指针；刷新及 revoke 无须等待解码退出，新缓存可释放、旧视图仍占预算，旧结果最终全部 StaleEpoch；最后视图退出后额度恢复。
- 新增两项回归，最新完整 Foundation 通过：默认 Rust 69（Application 40 / KDBX 28 / Native 1）、开发存储 18、开发 KDBX 29、vendor 4、独立桥 2；fmt／Clippy／release、生产图／符号隔离、32 点 SIGKILL、Swift ABI 和 36 点联合取消／恢复。日志 target/f2-source-snapshot-views-foundation.log，证据 docs/f2-source-snapshot-views-evidence.json。
- 通用 owned StorageProvider 的复制合同保留，私有 source adapter 不交给产品外部调用者。本轮没有重跑独立格式或实际沙盒矩阵，没有用户库／用户窗口操作、产品测试入口或真实覆盖开放。后续继续常驻明文模型／历史／SavePlan／codec 中间资源与设备测量，F2 尚未放行。

## F2 常驻模型／历史额度与候选读取一致性（2026-10-22 / ADR 028）

- 固定 codec 增加容量计费 API，覆盖保护值、字段／历史、附件／图标池及引用、元数据、自动输入和容器余量；同一 codec image 的模型共享 256 MiB、单模型及编辑预留上限 128 MiB。额度随真实模型所有者释放，锁定但查询仍持有时不提前归还。模型准入发生在有界解析完成后，不能宣称一次解析临时峰值已先支付。
- 合成编辑先预留 clone／字段表／历史扩容重叠，再原子变更；失败不丢字段／历史、不截断内容、不推进 revision。成功重算并归还多余预留；计费不变量异常有历史快照回滚。真实 Core 同时覆盖 Clean 与 Dirty 下失败保留、释放额度后继续编辑，重复历史增长无虚假额度累积。
- 修复小密文仍可能超过正常 XML 节点上限的保存缺口：100 个字段／400 次历史的合法认证候选原 writer 能写出、正常 Core 却无法读。现在 encode 在交付 SavePlan 前以正常有界读者重新认证／解析并核对结构写入准入，失败 Core 仍 Dirty／revision400／attemptNone。增加一次开发 KDF，不代表编码 DTO／XML／压缩／HMAC 中间分配峰值已限制。
- 最新完整 Foundation 通过：默认 Rust 72（Application 40 / KDBX 31 / Native 1）、开发 KDBX 34、存储 18、vendor 定向 6、独立桥 2；fmt／Clippy／release、上游可逆指纹、生产图／符号隔离、32 点 SIGKILL、Swift ABI 与 36 点联合取消／恢复。日志 target/f2-resident-budget-foundation.log，证据 docs/f2-resident-budget-evidence.json。
- 24 组实际编辑／独立 KeePass 与 KeePassXC 比较／再保存／Core 重开重新通过，实际编辑候选另通过 32 点 SIGKILL；证据 docs/f2-resident-edited-preservation-evidence.json。小型两个条目合成 Reader 另有三次 release RSS／耗时基线，精度 0.01 秒；不证明最大输入或目标设备预算。本轮未重跑实际沙盒，没有用户库或用户窗口操作。
- 新 vendor resource_charge.rs 明确列为 reviewed addition，反向 patch 必须删去该文件并还原原始指纹；UPSTREAM.json／crate checksum 不变，没有密码学算法变化。产品仍无测试／调试或真实覆盖入口。下一项为 SavePlan 实际生命周期额度、编码和解析中间峰值与最坏样本测量，再补 OS 权限变化及产品恢复交互，F2 未完成。

## F2 SavePlan 实际所有权字节预算（2026-10-22 / ADR 029）

- 同一 Application image 的开发 CoreHost 共享独立 256 MiB SavePlan 池。编码前预留 32 MiB 加结构，完成后按实际 Vec capacity 加结构收缩；length 或 capacity 超标拒绝。空输出也支付结构费用，额度不足不调用 codec、不变更 Dirty／revision／attempt。
- 费用跟随实际密文 buffer，取消／lock／shutdown／成功提交及 host drop 都不提前归还调用方仍保留的计划费用；暂停编码也保留最大预留直至实际退出。字段释放顺序保证先释放 Vec。既有 epoch／generation／authority 及实际工作名额仍有效。
- 通用字节池提取不改变源缓存独立额度；合成密文 writer 精确扩容避免容量倍增越界。新增三项 Core 所有权／准入／暂停编码回归及一项真实 writer 边界回归。
- 完整 Foundation 通过：默认 Rust 75（Application 43／KDBX 31／Native 1），开发 KDBX 35、存储 18、vendor 定向 6、独立桥 2；fmt／Clippy／release、上游指纹、生产隔离、32 点 SIGKILL、Swift ABI v5 及 36 点联合取消／恢复。日志 target/f2-plan-ownership-foundation.log，证据 docs/f2-plan-ownership-evidence.json。
- 24 组独立客户端实际编辑矩阵和实际候选 32 点 SIGKILL 再通过，证据 docs/f2-plan-edited-preservation-evidence.json。本轮未重跑系统面板／实际沙盒；无产品测试／调试或真实覆盖入口，无用户库／窗口操作。编码／解析中间峰值、最坏样本、OS 权限变化及产品恢复交互继续推进，F2 未完成。

## F2 保存序列化阶段限制（2026-10-22 / ADR 030）

- 固定 codec 新增 opt-in 保存限额，合成 adapter 直接向受限 sink 序列化 24 MiB XML，完整 payload 和 compressed 各 32 MiB；按长度／capacity 拒绝，gzip finish 同样受限，避免完整 XML String 再复制 Vec。旧 save API 不增加限制，密码学算法未变。
- XML DTO／附件临时 owner、payload 和 compressed 在阶段完成后及时释放。超过上限不会截断后当成功；Core 不交付 SavePlan、不进入磁盘提交、保留 dirty／revision。正常 reader 的节点／深度／结构复核继续保留。
- 新三项 vendor 边界回归与一项真实 Core 大历史回归通过：512 KiB 合成字段／48 次历史超过 XML 上限，保持 Dirty／revision48／attemptNone，随后仍能编辑到 revision49。
- 完整 Foundation 通过：默认 Rust75（Application43／KDBX31／Native1），开发 KDBX36、存储18、vendor定向9、独立桥2；fmt／Clippy／release、上游反向指纹、产品隔离、32点 SIGKILL、Swift ABI v5 与36点联合取消恢复。日志 target/f2-bounded-encode-foundation.log，证据 docs/f2-bounded-encode-evidence.json。24组独立客户端编辑矩阵和实际候选32点 SIGKILL 重验通过。
- release 大历史拒绝完整工作负载另运行三次，RSS约160–161 MiB、wall0.53／0.15／0.07秒；编译排除、显式合成 AES10、不是最大 KDF／并发／设备资格。DTO、稀疏附件重排、头部子缓冲区、HMAC及解析临时峰值与共享 scratch 仍待推进；本轮未重跑 OS 沙盒，无用户库／窗口操作，无产品测试／调试或真实覆盖入口。F2 未完成。

## F2 HMAC 封装副本移除（2026-10-22 / ADR 031）

- limited save 借用现有密文直接向 staging writer 封装 HMAC，不再构建完整 payload_hmac Vec。保留相同单 data block／authenticated terminator及小端布局，未修改密码学／KDF。每次密文写入最多64 KiB，旧 API保留旧Vec实现。
- 两项新 vendor 回归覆盖空／块长边界／2 MiB以上输入的旧新逐字节一致和reader认证、无输出保留的4 MiB sink、7字节短写／Interrupted／多位置PermissionDenied／WriteZero。失败不误报成功或继续提交；候选缓冲区改为不越32 MiB的摊销扩容，避免分段写入反复复制全量内容。
- 最终完整 Foundation 通过：默认 Rust75（Application43／KDBX31／Native1），开发 KDBX36、存储18、vendor定向11、独立桥2；fmt／Clippy／release、上游指纹、生产隔离、32点SIGKILL、Swift ABI及36点联合取消恢复。日志 target/f2-streamed-hmac-foundation.log；第一次运行仅Clippy要求使用clamp，修正后完整重验通过，失败日志单独保留。
- 最终24组独立客户端实际编辑／重开及32点实际候选SIGKILL重验通过。证据 docs/f2-streamed-hmac-evidence.json 和 docs/f2-streamed-hmac-edited-preservation-evidence.json。本轮未作RSS降低结论；ADR030的大历史拒绝样本尚未进入HMAC阶段，不能用于证明本改动性能。DTO／稀疏附件重排／解析等临时资源继续待推进，产品不新增测试／调试或真实覆盖入口；无用户库／窗口操作，F2未完成。

## F2 保存附件借用与稀疏编号映射（2026-10-22 / ADR 032）

- limited save 直接借用源附件 Value，仅按源ID排序元数据，在输出DTO中映射当前／历史binary引用。移除稀疏编号的整库clone和待写附件数据clone；源ID／保护标记／共享身份不变，悬空引用拒绝。Rust生命周期使列表不能活过原模型；旧save保留owned合同，payload完成后及时释放owner。
- 新综合vendor回归（共12项定向）覆盖0号删除后的1／2／3池、历史专属／当前／共享附件、新旧XML逐字节一致、源池指针与费用不变、受限拒绝不改模型、实际保存重开及悬空引用。真实Core／Native保存回归继续通过。
- 最终完整Foundation通过：默认Rust75（Application43／KDBX31／Native1），开发KDBX36、存储18、vendor12、独立桥2；fmt／Clippy／release、上游指纹、生产隔离、32点SIGKILL、Swift静态／动态ABI v5与36点联合取消恢复。日志target/f2-borrowed-attachment-foundation.log，证据docs/f2-borrowed-attachment-evidence.json。
- 修改后24组KeePass／KeePassXC实际编辑往返和32点实际候选SIGKILL重验通过。未作新的RSS减少结论、未重跑OS沙盒；其余DTO／图标／头部及解析scratch仍待推进。无用户库／窗口操作、产品测试／调试或真实覆盖入口，F2未完成。

## F2 XML转换前费用准入（2026-10-22 / ADR 033）

- 新固定codec API只扫描capacity／长度／布局，不复制或记录内容。逐类计入当前／历史DTO、容器增长、普通／保护字段与base64、tags／autotype、custom data、图标／reverse clone和meta；直接借用的附件数据不重复收费，溢出／过深历史拒绝。此为容量费用规则，不是allocator/RSS。
- limited save在header／KDF／DTO前检查conversion_bytes；合成adapter另按单工作128 MiB、同image256 MiB独立池预留，vendor所有者实际退出才归还。shutdown不能提前归还在途费用；归还后再进入正常reader候选复核，不能宣称reader解析也已被此池覆盖。产品C ABI v5、开发桥v2不变。
- 新分类vendor回归（共13项）与真实Core两项预算／在途关闭回归通过。fee-1失败时destination为空，精确fee成功；Core额度不足保持Dirty／revision1／attemptNone，释放后可重试；shutdown后暂停工作仍占额度，旧结果拒绝、真正退出才归还。
- 完整Foundation通过：默认Rust75（Application43／KDBX31／Native1），开发KDBX38、存储18、vendor13、独立桥2；fmt／Clippy／release、上游反向指纹、产品隔离、32点SIGKILL、Swift静态／动态ABI及36点联合取消恢复。日志target/f2-conversion-budget-foundation.log，证据docs/f2-conversion-budget-evidence.json。24组独立客户端实际编辑往返及32点实际候选SIGKILL重验通过。
- reviewed additions新增allocation_charge.rs，反向patch必须删除两个新增源文件并还原原始manifest指纹。本轮无用户库／窗口操作、产品测试／调试或真实覆盖入口；解析／KDF／阶段buffer临时owner、最坏设备RSS与OS权限／产品恢复交互继续推进，F2未完成。

## F2 认证后解析前费用准入（2026-10-22 / ADR 034）

- 同codec image新增独立768 MiB解析费用池，在认证／有界解压后、inner-header／DTO前预留，identity／写入结构评估也在费用内。费用按固定node布局、XML长度与binary扩展计入复制／容器余量，不复制字段，不是allocator/RSS。
- legacy XML binary按整个16 MiB累计解码上限预留，支持嵌套未知容器及local-name前缀识别，空池和普通Entry/Binary Ref不误收这份费用。原binary解码上限仍强制；当前最大既有XML／节点／binary组合费用在768 MiB内。
- 外层已验证密文Vec在decrypt后释放、compressed Vec在decompress后释放，再进入回调。模型及索引取得常驻费用后才归还parse lease；失败也按实际owner析构归还。真实Core两项回归证明超额未进模型工作、释放后重试／分页、常驻准入拒绝回收，以及lock_all／shutdown不提前归还暂停工作、拒绝迟到结果。
- 完整Foundation通过：默认Rust78（Application43／KDBX34／Native1），开发KDBX41、存储18、vendor定向14、独立桥2；fmt／Clippy／release、上游反向指纹、产品隔离、32点SIGKILL、Swift静态／动态ABI及36点联合取消恢复。日志target/f2-parse-budget-foundation.log，证据docs/f2-parse-budget-evidence.json。24组独立客户端实际编辑往返及32点实际候选SIGKILL重验通过。
- 本轮未作RSS降低数值结论或重跑实际OS沙盒，没有用户库／窗口操作、产品测试／调试或真实覆盖入口。前置KDF／头部／解密解压buffer费用、最坏设备测量与OS权限／产品恢复交互继续待验收；产品ABI v5／开发桥v2保持，F2未完成。

## F2 KDF／前置缓冲区费用与资源实测（2026-10-22 / ADR 035）

- 严格preflight返回已验证M／P工作描述，原check合同保留；读取和合成编码在codec gate内、vendor KDF前预留独立512 MiB/image工作费用。当前max-KDF费用388 MiB、max-read-buffer196 MiB、encode-buffer100 MiB，保守容量政策不是allocator/RSS。KDF算法／参数上限不变。
- 读取先取得parse lease再归还已结束前置工作费用；编码vendor实际返回后才归还转换／工作费用，再候选重开。错误凭据／准入失败／lock_all／shutdown均按实际owner归还，旧结果继续撤销。新增四项适配器回归含真实Core编辑失败保留及重试；暂停点是KDF前，未实现mid-KDF取消。
- 完整Foundation通过：默认Rust81（Application43／KDBX37／Native1），开发KDBX45、存储18、vendor14、独立桥2；fmt／Clippy／release、上游指纹、产品隔离、32点SIGKILL、Swift ABI及36点联合取消恢复。日志target/f2-work-budget-foundation.log，证据docs/f2-work-budget-evidence.json。24组独立客户端编辑往返及32点实际候选SIGKILL重验通过。
- 新内部dev-fixtures生成器／macOS资源脚本仅新建临时合成库，不打包进产品。Apple M3／16 GiB／macOS26.6.2下七类release CLI样本每类三次、共21次全部通过且源SHA不变：小库、3000条目、约22 MiB文本、约16 MiB附件、AES1000万轮、Argon256 MiB、Argon8 GiB总工作量。最大Argon RSS约263 MiB，work样本wall1.33–1.35秒，细节docs/f2-resource-profile-evidence.json。小库首样本0.37秒、后两次低于0.01秒输出精度，保留原始波动不当作零耗时。
- 编译／生成不计入读库测量，样本自动清理。结果不等于所有参数组合、并发／长期同进程、签名GUI／扩展或安全资格；当前仍需OS权限实际拒绝／撤销与生产恢复交互审查。无用户库／用户窗口操作、产品测试／调试或真实覆盖入口，本轮未重跑实际OS沙盒，F2未完成。

## 实际验证入口

```sh
KEEPLUNE_CARGO_ARGS='--config config/cargo-china.toml --offline' python3 scripts/verify_foundation.py
```

F1 首次完整输出为 `target/foundation-verification.log`；后续 F2 输出见各切片记录（构建输出不进入 Git）。验证平台为 Apple Silicon macOS，Swift 6.3.3 / Xcode 26.6。合成 KDBX/keyfile 在临时目录创建并自动清理。KeePassXC 窄互操作/keyfile 验证已执行；KeePass/KeePassXC 已完成上述合成保真及编辑矩阵；生产保存总关卡仍未放行。

## Flutter 工具链

- FVM stable 列表与官方 tag 均确认版本 3.47.7，项目 `.fvmrc` 已固定该版本及官方仓库。
- 本机全局 FVM 指向 OpenHarmony fork；项目配置单独覆盖，安装命令同时以进程环境指定官方源。
- SDK 已安装并由 FVM 绑定本项目：Flutter 3.47.7 / Dart 3.13.5 / DevTools 2.60.0；官方 tag 的完整 revision 为 `abaf9c523780a608bd46686fd5e53740a07077f8`。
- 使用官方 tag 的浅克隆减少下载历史，再由 FVM 初始化。SDK 本地分支设为 stable，清除一次生成的版本缓存后重新核实版本；没有修改 Flutter 源码。
- 工具和资源使用用户提供的进程级代理及本机已配置的 Flutter 中国镜像下载。旧的全局默认版本不作为 Keeplune 的开发版本。
- `fvm flutter --no-version-check doctor` 已通过 Flutter stable、Android toolchain、Xcode、代理和网络检查。保留一个可选无线设备发现提示，不影响 macOS 开发；没有进行真机部署。关闭重复版本检查用于避免对已核实 tag 再次下载完整标签历史。
- 版本证据见 `docs/foundation-evidence.json`，环境检查完整输出为 `target/flutter-doctor.log`。

## 下一步

1. F2：真实 Core／Native 沙盒保存与冷启动恢复已通过上述合成范围。共享源缓存／待发布密文字节预算已通过 ADR 026；Core 源解锁密文副本已由 ADR 027 移除；常驻模型／历史计费已通过 ADR 028；SavePlan 所有权额度已通过 ADR 029；XML／载荷／压缩阶段上限已通过 ADR 030；HMAC 完整副本已由 ADR 031 移除；附件内容／稀疏重排副本已由 ADR 032 移除；XML转换费用及实际生命周期已由 ADR 033 限制；认证后解析前费用及实际生命周期已由 ADR 034 限制；KDF／前置工作费用及七类release样本已由 ADR 035 验证；继续OS权限实际拒绝／撤销、资源最大组合与生产恢复交互；保留只读与写权限的明确区分。
2. F2：每 host 及同一库映像的共享解锁名额已限制，继续跨 image／常驻模型／历史／编码中间缓冲区字节预算及设备测量，补 OS 权限变化、物理故障证据，再推进产品 dirty／冲突／恢复交互。
3. 在完整独立客户端保真及故障恢复关卡通过前，保持产品 Native 无文件写入入口。
4. F3：实际 Apple Credential Provider target、签名、App Group/Keychain、主应用关闭后的取凭据验证。
5. F4：FRB/Native Assets + Riverpod 最小 Flutter 界面、有界事件、两个真实 Engine 的单一 CoreHost。

## 尚未通过的关卡

当前同步 ABI 仍供合成数据 Foundation 验证；头部/KDF/解压/XML/附件限额已验证，同 native image 的 KDF 串行执行，每 host 解锁及开发编码的实际工作准入已限制；同一库映像跨 host 工作数已限制；同 image 的源密文／模型／SavePlan 各有独立字节池；跨 image、实际 KDF 中途取消、DTO／解析等临时峰值和完整 RSS 预算未完成。合成本地事务/进程恢复、原生只读授权/协调及实际沙盒 bookmark 恢复已验证，Rust 只读 StorageProvider 接线已通过上述合成验证，生产覆盖保存仍未提供。已有单 Engine Foundation 只读界面；尚无完整产品 UI、OS 生物识别/自动填充、Credential Provider 签名扩展、Core 异步推送订阅或多 Engine 接线；现有 host 事件为有界轮询。显式 Native 文件 capability 撤销已绑定 Core source/会话；OS 外部权限变化尚未自动侦测。单进程撤销不等于跨进程产品锁定；释放数据库不等于保证所有秘密副本清零。默认 Rust panic hook 输出尚未经过产品级脱敏审计。

## F2 已观察 Native 权限拒绝与同步撤销（2026-10-22 / ADR 036）

- 读取和目录访问在明确 permissionDenied 后撤销精确 capability，同步通知 Core；通知发生在 IO／scope／lease／publication mutex 退出之后，发起操作保留拒绝类别，后续旧 grant 返回 revoked。协调 NSError 仅识别已知 Cocoa／POSIX 权限类别，underlying 链最多八层，不输出 userInfo。
- 两项读取拒绝覆盖注入 scope 与真实 chmod000，先成功缓存／解锁再拒绝，旧 Core source／会话不能继续使用。三项目录实际权限拒绝覆盖 open、stage openat 和 fence 内 renameat；回调恰好一次，scope 已平衡，新／其他 grant 恢复访问，旧 grant 不复活。
- 四项实际 Core 保存覆盖 scope／目录打开拒绝 × Dirty／Prepared；分别服从既有 ReopenRequired／Uncertain 合同。原密文不变，新 grant 核对原始身份后保留修改，能继续准备／保存／备份／重开。内部 harness 失败仅报告源码行号，不输出模型／内容。
- 最终完整 Foundation 通过：默认81（Application43／KDBX37／Native1）、开发KDBX45、存储18、vendor14、独立桥2；fmt／Clippy／release、上游指纹／产品图和符号隔离、32点 SIGKILL、Swift静态／动态 ABI v5、36点联合取消／恢复。日志 target/f2-permission-revocation-foundation-verified.log，证据 docs/f2-permission-revocation-evidence.json。先前新增 harness 的 ctime／状态断言问题已修正，失败日志保留。
- Rust／codec／ABI 未改变，未重跑独立客户端矩阵、资源样本或实际沙盒／TCC；无用户库／窗口操作，无产品测试／调试或真实覆盖入口。后续需处理 Native lease 取得后 Rust syscall 权限失败的精确分类与栅栏外撤销、主动 OS 权限观察和生产恢复交互，F2 未放行。

## F2 Rust FD 保存权限拒绝的精确观察（2026-10-22 / ADR 037）

- FD adapter 在实际 IO 错误转为 StorageError／不确定结果前观察 EACCES／EPERM／EROFS，保留独立通知。共享事务实际 write_all／sync_all 经内部 Directory::failed_io，路径 adapter 行为不变；未知IO和hook自身失败不推断权限撤销。Application业务状态和产品 ABI v5 未变。
- 独立开发桥 ABI 升为3，callback结构追加 io_denied，header／Swift／版本测试／harness同步维护，调用方须重编译。通知可在 Core→Native namespace fence 内发生，只允许 latch 当前lease布尔值；Native accessor／lease／scope 全退出后才同步 revoke，避免反向重入。status9继续优先于随后权限／撤销错误。
- 六项真实 Rust IO 拒绝在 Native 已获 lease、Core 已 Prepared 后，只chmod新临时合成目录，实际 lock／backup创建／backup rename／target rename／发布后读取／cleanup unlink 失败；前四项验证Core返回时尚未通知，后两项用完整perform验证status9保留。全部在新授权下完成独立存储恢复、Core候选身份核对、保留Dirty重试或确认Clean、原始备份及普通Core重开。新增分类单测覆盖三种权限与五种非权限错误、禁止inline revoked。
- 最终完整 Foundation 通过：默认81（Application43／KDBX37／Native1）、开发KDBX45、存储18、vendor14、独立桥3；fmt／Clippy／release、上游指纹、产品依赖／符号隔离、32点SIGKILL、Swift静态／动态产品ABI v5、36点联合取消及ADR036拒绝回归全部通过。日志 target/f2-storage-denial-foundation-verified.log，证据 docs/f2-storage-denial-evidence.json。先前Clippy折叠if问题已修正，日志保留。
- 本轮无用户库／窗口操作、产品测试／调试或真实覆盖入口。未重跑独立格式／资源／实际沙盒；旧沙盒证据仅属于旧构建。未挂载真实只读卷，EROFS仅分类回归；主动TCC／File Provider／网络卷、物理故障和生产恢复交互／写入资格继续待验收。未带fence的内部provider及legacy构造本身不提供通知，不能声称所有IO均主动观察。

## macOS 完整个人试用目标：正式详情／搜索及浏览接线（ADR 038）

- 用户已明确批准完整本地试用计划：个人Mac、单库单窗口、保持当前桥接；Touch ID／自动填充／云同步／多Engine／公开分发后续单列。4.0首次编辑保存另存4.1副本，保留原文件。里程碑前置已按用户选择调整；十项验收实际状态见docs/macos-trial-plan.md，整体目标未完成。
- Domain／Application新增正式字段目录、明确单字段读取、全库搜索接口。目录无值，保护值不搜索，查询前后检查epoch／revision；值DTO与序列化临时缓冲best-effort零化。产品ABI6保持旧入口／错误映射，header／Swift／静动态harness一起更新。选中字段上限8 KiB，详情／字段JSON64 KiB，搜索2 MiB；大备注／附件及分组搜索仍待正式接口。
- 产品接入密钥文件／组合／仅keyfile认证，三栏只读浏览、全库标题／用户名／URL搜索、按需显示／隐藏和原生复制。复制值不回Dart；各字段独立30秒隐藏，剪贴板按复制UUID与changeCount清理，锁定／正常退出清理；五分钟空闲和OS锁屏／睡眠／session通知已接线，实际OS行为未验收。无产品编辑／保存，未来开放编辑之前必须完成加密恢复。
- 最终Foundation通过：默认82（Application43／KDBX38／Native1），开发KDBX46、存储18、vendor14、独立桥3；fmt／Clippy／release、产品隔离、32点SIGKILL、36点联合取消及静动态ABI6通过。新真实Core回归包含205条目跨页搜索／保护值隔离／明确读取／锁后拒绝；Swift覆盖目录无值和秘密短buffer不部分写。日志target/macos-product-browsing-foundation-release.log。
- Flutter分析无问题、七项widget通过：保留两个生命周期用例，新增锁后迟到字段、乱序搜索、复制只传身份、逐字段30秒和仅keyfile不传空密码。Mac arm64 release构建通过，ad-hoc deep/strict签名验证及无fixture标记／开发桥符号检查通过。新.app在apps/desktop/build/macos/Build/Products/Release/Keeplune.app，未启动／替换用户手测窗口。证据docs/macos-trial-browsing-evidence.json。
- 本轮未读取用户库／操作用户窗口或真实剪贴板，未重跑实际OS沙盒／锁屏／睡眠／真实GUIkeyfile流程，也未把构建当作这些验收。完整目标仍待正式编辑／会话密钥／授权保存和加密恢复、建库与分组回收站、历史附件、密码生成／最近打开／菜单设置，以及产品往返与安装包。没有fixture／调试入口或生产覆盖开放。

本切片产物检查另外发现Flutter增量构建修改App.framework后旧嵌套签名失效；已在scripts/run_macos.py新增按内层framework→外层app顺序的本地ad-hoc封装，保留Release.entitlements并强制deep／strict验证。初次验证失败后修复重验exit0，证据记录修复和最终产物新SHA；未启动应用，不等同公证／分发资格。

## 完整商业软件完成度目标／正式会话密钥编码（ADR 039）

- 用户明确要求代理制定并实施整个功能开发，最终Mac可试用且有标准商业软件完成度。总计划已分A正式编辑保存、B日常功能、C菜单／快捷键／布局／设置／辅助功能、D图标／版本／本地DMG与安装验收；由代理自主推进，不要求用户逐项指定任务，完整十项验收未完成不宣布交付。
- 新local-write特性与dev-fixtures分开：EditableKdbxCodec只保留标准SHA256密码元素／规范化keyfile的固定32-byte Zeroizing材料，不保留主密码String或原keyfile；非Debug／Clone／Serialize。vendor新增标准password digest输入、DatabaseKey Debug脱敏与替换清理，未改KDF／cipher／composite算法；原manifest与crate SHA不变，完整patch反向还原指纹通过。
- Core save_prepare_session无凭据参数，复用既有额度／真实encoder许可／attempted identity／epoch／authority状态机；共有编辑和bounded序列化从fixture模块抽出。普通KdbxCodec同编译仍不能编码；4.0须后续明确另存升级。密钥随实际模型工作owner释放，不宣称中途取消KDF或锁返回时全副本擦除。
- 两项新增Core回归：普通合成密码、四认证模式各三次连续保存／普通reader重开与锁后拒绝；普通codec拒绝编码及4.0 header-only派发。24组正式session encoder→合成FD保存→官方KeePass exact字段／保护／有序历史／全部附件／独立再保存与Core重开、KeePassXC语义及当前附件字节全部通过，源未变；实际候选32点SIGKILL通过。证据docs/macos-formal-session-edited-preservation-evidence.json。
- 最终完整Foundation通过：默认82（Application43／KDBX38／Native1）、开发KDBX46、单独local-write KDBX40、存储18、vendor15、独立桥3；fmt／Clippy／release、默认Native无EditableKdbxCodec／开发桥符号、32点存储SIGKILL／36点联合取消及静动态ABI6通过。全特性KDBX48项另通过。日志target/macos-formal-session-foundation-final.log，证据docs/macos-formal-session-evidence.json。
- 未操作用户库／窗口或真实剪贴板；本轮未启用产品编辑／覆盖保存或重跑实际沙盒／GUI／资源矩阵。阶段A仍待正式授权源目录适配器、标准字段事务／加密恢复和保存冲突UI；随后继续B／C／D。不能把本切片当作完整试用版或商业发布资格。

## 标准字段修改与加密候选共同发布（ADR 040）

- 正式local-write新增FieldEdit及edit_prepare：一次替换标准／自定义字段，预付整库私有模型与历史增长，编码并用正常reader认证后共同发布模型、revision和Prepared计划。失败保留原Clean／Dirty及内容，不把半份修改留在会话。SessionKey仅内部定向复制固定Zeroizing材料，非通用Clone。
- 六类字段一次追加一份修改前历史，保留附件与现有保护状态；新标准字段遵守数据库MemoryProtection，密码始终保护，其他字段允许明确设置。重复字段、字段数／长度／总量超限及共享resident不足明确失败。字段删除及条目／分组操作继续待实现。
- 修复模型替换后的并发查询：等待旧Arc的分页、字段／搜索、状态查询不能用新revision标注旧内容；身份失配返回Conflict。新增默认Application回归及五项正式KDBX回归覆盖四凭据、保护策略、一次历史、失败保留、预算不足、实际编码后lock／revoke／shutdown迟到发布被拒绝。
- 完整Foundation通过：默认83（Application44／KDBX38／Native1）、开发KDBX46、单独local-write45、存储18、vendor15、独立桥3；fmt／Clippy／release、默认产品隔离、32点存储SIGKILL、36点联合取消及静动态ABI6通过。组合特性53项通过。首次Clippy提示多余drop已修复；最终日志target/macos-staged-edit-foundation-verified.log。
- 六字段真实Core编辑→合成FD事务→官方KeePass exact保护／字段／有序历史／全部附件与独立再保存→Core重开、KeePassXC语义与当前附件字节：三KDF×两cipher×四凭据24组通过，源不变；实际编辑候选32点SIGKILL通过。新样本开启用户名／URL／备注保护默认配置。owned headless harness新增命令分支初次遗漏已修复，最终独立矩阵exit0；上游引擎未改。证据docs/macos-staged-edit-evidence.json与docs/macos-staged-edit-preservation-evidence.json。
- 内存中持有加密候选不是持久恢复。产品仍只读、NativeABI6不变，无生产覆盖／测试入口，没有读取用户库或操作窗口／剪贴板。本轮不宣称新实际沙盒／GUI／OS／RSS验收。阶段A继续正式授权目录、磁盘加密恢复及Native／UI保存冲突流程，再推进B／C／D；完整目标保持active。

## 正式单文件授权目录存储（ADR 041）

- 新增独立authorized-storage，不依赖合成marker或固定凭据；每个state绑定确切basename和目录dev/inode，只保留有界版本观察，不持路径／FD。构造、bind及IO要求同步授权栅栏；namespace仍只在Core→Native的短发布栅栏中执行，错误观察不得重入撤销。没有改变产品ABI6或默认Native依赖图。
- 共享原FD IO与事务引擎，fixture的marker／0700／ASCII限制保留。正式目录允许普通目录权限、中文／空格basename，输出0600；最多255 UTF8 bytes，不支持点开头名称、斜杠或NUL。正式目录一套lock／事务sidecar，137-byte KLSTORE2包含basename摘要和checksum，另一文件／拼写别名不能恢复该intent；原KLSTORE1仍105字节。外部未知内容／坏journal／坏备份保留现场，不静默覆盖。
- 新增11项正式存储回归覆盖单目标、重绑／不同state版本、权限拒绝／撤销、symlink／保留名、8阶段失败、最后复查外部修改、缺失目标与备份校验、scope／checksum／旧journal拒绝、孤立hardlink清理。组合存储29项通过；create-only期间目标与new共享inode是正常状态，不能据此拒绝恢复或删除目标。早期过宽alias检查已撤回；失败测试的lock预置假设已修正。
- 正式特性单独Clippy发现既有payload.validate／xml只供test／dev-fixtures使用，已按现有调用者限定编译，不改变运行时解析检查。完整Foundation通过：默认83、开发KDBX46、local-write45、fixture存储18、正式存储11、vendor15、独立桥3；fmt／Clippy／release、默认Native隔离、静动态ABI6与36点Core／Native取消通过。存储强制退出扩展到三个适配器×创建／替换×8阶段，共48点，验证排他、完整旧／新加密数据、备份与有界重开。
- 正式会话六字段→Core fence→授权目录保存：两轮各24组合官方KeePass exact字段／保护／历史／全部附件与独立再保存、KeePassXC语义及当前附件字节、Core重开通过，原文件不变；每轮实际候选48点SIGKILL通过。早期一次KeePass再保存比较失败时尚无安全结构分类，原因未确定；后来两轮通过不视为已定位修复，已增加仅允许XML元素名路径的诊断，继续记录。详见docs/macos-authorized-storage-evidence.json与独立矩阵证据。
- 未读取用户库／操作用户窗口／剪贴板，未启用生产Native保存入口／编辑UI，没有新实际沙盒／GUI／OS／资源矩阵验收。持久加密恢复、正式Native授权桥、产品保存／冲突界面仍待完成；完整产品及十项验收保持实施中。

## 接受修改前持久加密恢复（ADR 042）

- Core新增RecoveryStore可信端口、Encoding期间的短发布栅栏与edit_prepare_recoverable：私有加密候选先同步／完整核对恢复文件，再检查epoch／source／authority并接受模型和revision。失败不改原内容或已接受的上一份草稿，lock／revoke／shutdown不等待批量IO，已落盘但未被接受的候选保留供明确恢复。启用恢复的绑定不能通过旧编辑／无草稿保存路径绕过。
- 正式recovery-store只借用私有目录FD／授权，KLDRAFT1固定152-byte header＋完整KDBX密文，不持久化密码／key／字段。总长32 MiB，候选最大32 MiB减152 bytes；同image128 MiB独立实际owner额度，读／编码前预付，提交前先付核对读取额度。checksum仅损坏检测，仍须新凭据和KDBX认证。来源使用Native稳定随机opaque ID，不持路径或进程句柄。
- 新unlock_recovery_source在新观察原文件与base一致时恢复Dirty并按来源epoch／generation拒绝迟到解密。原文件等于候选识别AlreadySaved，未知版本／错误来源冲突，普通只读codec拒绝恢复写入。save_prepare_recovery检查确切来源／base／候选／revision并保存已接受密文，避免重新编码后草稿身份与文件不符。下一次草稿匹配父候选，新未恢复会话不能盲目覆盖pending草稿。
- 七项真实恢复回归覆盖四凭据落盘／锁定／新host新state／重新认证／继续编辑／手动精确保存／普通reader重开，以及权限失败保留并重试、损坏envelope、旧草稿与绕过拒绝、发布和解密阶段的lock／source revoke／shutdown。并行流程测试曾争抢共享额度导致ResourceLimit，现隔离完整流程并新增独立额度预留／拒绝／归还测试；未扩大生产额度掩盖拒绝。
- 最终完整Foundation通过：默认84（Application45／KDBX38／Native1）、开发KDBX46、local-write45、fixture存储18、正式存储11、正式存储＋恢复18、vendor15、独立桥3；fmt／Clippy／release、默认Native隔离、48点存储SIGKILL、36点联合取消及静动态ABI6通过。组合存储36项通过。日志target/macos-durable-recovery-foundation-complete.log，证据docs/macos-durable-recovery-evidence.json。
- --recoverable矩阵实际写草稿、锁定、换host／state后重新认证并精确保存：24组合官方KeePass字段／保护／历史／全部附件与独立再保存、KeePassXC语义／附件、Core重开通过，原文件不变。实际编辑候选48点SIGKILL、恢复envelope另48点通过；旧envelope为原KDBX载荷的显式wire fixture，新为Core真实草稿，逐点检查完整旧／新文件及重开，不宣称所有Core业务点退出或真实掉电。ADR041早期一次独立再保存失败仍未定位，本轮通过不视为根因修复。
- 产品NativeABI6不变、默认仍只读，无用户库／窗口／剪贴板操作或产品调试入口。本轮未重跑实际沙盒／GUI／OS／RSS矩阵。Native持久来源映射、草稿发现／恢复选择／放弃清理、正式保存授权与编辑／冲突界面是下一项；阶段A和B／C／D全产品交付继续推进。

## 正式Native本地扩展与Swift接线（2026-10-23／ADR043）

- 新local-product正式构建链接合格codec／授权目录／加密恢复，不含开发bridge、fixture marker或固定凭据。主ABI6兼容，可选本地扩展ABI1；默认构建报告扩展0且无写入符号。C header同步维护scope、错误、逐个失败输出清零、同线程callback及生命周期合同。context归属确切host，只保留Core和平台无关身份／观察，无FD／路径／callback留存。
- 扩展接通正式解锁、绑定、JSON字段编辑、精确候选手动保存、状态、精确cookie撤销／关闭、草稿探测／重新认证恢复、原库／草稿事务核对及重授权。Native字段数组反序列化时限256项，拒绝未知属性、best-effort清理值。关闭撤销后可遗忘Core尝试，但保留磁盘恢复义务。Core只对正式codec及有效源授权报告can_save=true，普通reader或撤销后仍不可写。
- 新生产Swift绑定只管理capability与observer，不镜像dirty模型。Core错误在完整Native accessor返回后处理；保存已发布但外层授权随后失败保留status15。重新授权先撤销旧cookie，在新grant下核对／恢复已知旧新字节，再重绑仍未锁定模型，保留dirty。当前没有把此文件加入主应用target或开放GUI写入。
- 原生panic hook只在ABI内抑制payload并保留边界外原宿主hook，已在unwind的调用拒绝执行；子进程验证内外sentinel隔离，不输出内容。它要求宿主不在初始化后替换hook，不宣称覆盖abort／OOM／非法指针或全进程审计。默认Native新增该回归，正式Native另两项覆盖逐个输出清零、无效借用／凭据、JSON计数和未知属性拒绝。
- 完整Foundation通过：默认85（Application45／KDBX38／Native2）、开发KDBX46、local-write45、fixture存储18、正式存储11、正式存储＋恢复18、正式Native4、vendor15、独立桥3；fmt／Clippy／release、默认符号隔离、存储48点SIGKILL、旧联合取消36点及静动态主ABI6通过。正式Swift6 warnings-as-errors构建、四凭据落盘／锁定／销毁host／重新认证恢复／继续编辑／保存／普通重开通过。
- 生产Swift绑定实际覆盖Native scope拒绝、恢复目录真实POSIX拒绝、原库真实Rust写入拒绝及新授权恢复／重试；零次／两次发布callback被拒绝，未接受修改，显式草稿事务清理成功；Rust已保存后外层授权撤销报告不确定。另六项实际Encoding／Saving在途lock_all／context close／host destroy确认不等待阻塞IO，原库不变，迟到操作失败，已接受草稿保留。暂停和故障只存在内部harness，无产品入口。
- 正式Native CABI＋生产Swift六字段→锁定／新host／磁盘恢复→精确保存，24组合官方KeePass字段／保护／有序历史／全部附件与独立再保存、KeePassXC语义／附件及Core重开通过，源不变；实际候选和envelope分别48点SIGKILL通过。证据docs/macos-native-local-evidence.json与独立矩阵记录。ADR041旧的一次再保存比较失败未定位，当前通过不宣称根因修复。
- 新验证使用真实NSFileCoordinator／POSIX权限及可注入scope backend，未执行新实际App Sandbox／NSOpenPanel／冷启动bookmark、GUI／OS通知或RSS验收。无用户库／窗口／剪贴板操作，默认应用仍只读。下一项应用私有恢复目录与稳定来源映射、恢复／放弃清理、编辑保存／关闭确认／冲突界面、新实际沙盒，再继续4.0另存升级及B／C／D完整交付。

## 2026-10-23：应用私有恢复与真实沙盒保存（ADR044）

- Native新增应用私有恢复目录启动、持久随机来源ID及只读／读写书签位置记录；Rust继续持有业务状态。既有异常权限、损坏／超限记录、符号／硬链接及陈旧元数据写入拒绝，不自动丢草稿。
- 四凭据实际Native编辑／锁定／销毁host／重新启动workspace／重新认证恢复／保存全部通过；新进程来源／书签持久化及原目录撤销回归通过，完整Foundation通过。
- 新独立实际App Sandbox应用完成NSOpenPanel合成目录选择、持久草稿退出、新进程书签恢复／重新认证／手动保存、独立reader重开与显式撤销／新scope重授权。首次验证错误地refresh同writer来源后复用旧binding，已改用独立host并在新合成目录通过；旧结果保留。没有操作用户主应用／密码库／剪贴板。
- 证据：macos-private-recovery-evidence.json。未重跑24组独立客户端／SIGKILL矩阵，仍引用ADR043既有证据。主应用编辑／保存／恢复选择尚未接入，默认产品仍只读；4.0另存、B/C/D及十项完整验收继续未完成。

## 2026-10-23：确切草稿放弃与保留加密副本（ADR045）

- 正式Native增加有界恢复观察／确切放弃，C header和Swift同步维护；主ABI6、本地扩展1兼容。先撤销编辑会话，校验完整envelope指纹，再把加密副本持久保留后撤下活动草稿；原密码库不在此命名空间。损坏／未清理事务／新修改／未知归档均拒绝，陈旧确认不能清除新草稿。
- 正式存储／恢复23项、四认证方式的Swift放弃／重开原库／继续编辑保存、外层授权晚到撤销保留不确定，以及link/unlink前后四点真实SIGKILL与新provider锁释放／核对重试通过。新独立实际沙盒再次完成选择与冷启动恢复保存，并验证保存后另一次编辑的明确放弃保持原保存文件。
- 完整Foundation通过；证据macos-draft-retirement-evidence.json。没有重复24组独立客户端矩阵；归档保留／空间管理及主应用编辑／恢复／关闭确认UI仍未实现，默认主应用继续只读。下一项直接接入这些产品界面及错误流程，再推进4.0另存、B/C/D；完整目标没有完成。

## 2026-10-23：主应用首个4.1编辑保存界面闭环（ADR046）

- Runner正式链接合格local-product Native，主ABI6／本地扩展1不变；默认Cargo reader仍隔离，开发bridge不进产品。4.1标准／自定义字段编辑、应用前持久加密恢复、手动保存、恢复／放弃选择、切库和关闭确认接入界面；4.0仍只读，另存升级待实现。
- 原生文件菜单与⌘O／⌘S／⌘L／⌘W接通；不替换Flutter窗口delegate。14项widget、分析、独立Release／严格签名与正式四凭据Swift回归通过。补充精确源nonce和session handle／epoch匹配，拒绝旧UI消息操作新库；旧投影／表单在撤销时清空，路由动画结束后才释放controller。
- 独立合成实际GUI通过编辑→保留未保存→保存→退出重开、⌘W取消／⌘S／⌘L、锁定后草稿重新认证恢复、关闭明确放弃保持原保存文件；KeePassXC独立只读重开确认修改。无用户库／窗口／剪贴板操作。上述完整GUI轮次先于最终nonce硬化；最新guard另经widget／Swift及独立隔离构建，未重复声称完整GUI。
- 用户旧主应用产物未替换；新构建可通过verify_desktop.py --build-only --isolation命名实现独立bundle／目录，避免覆盖已打开测试版。证据macos-desktop-editing-evidence.json。
- 阶段A仍差4.0另存、完整冲突保留修改另存／重载、大字段及部分失败恢复UI；B/C/D和十项完整验收仍未完成。下一项优先4.0副本升级与建库，再补日常管理和产品交付。

## 2026-10-23：4.0显式副本准备与独立转换保真（ADR047）

- 新copy-upgrade为独立未启用产品特性，UpgradeCopyCodec只接受认证4.0，保守资格检查后转换输出4.1；不授予原库编辑／保存／恢复资格，默认reader和现有Native无此入口。新模型不复制整库、不改变时间／历史；编码仍有界且重新认证读取。
- Core在编码前预付最大输出，成功计划仅持密文、元数据与实际capacity额度，不固定解密模型。每次取得候选检查session／generation／revision／source；五项回归覆盖额度、跨host、刷新与实际在途lock／revoke／shutdown，Application50项通过。候选借用不构成跨IO发布授权。
- 官方未改KeePass源码生成真实认证4.0输入，24组算法／凭据转换经KeePass字段／保护／历史／附件字节比较、独立再保存和XC语义／附件通过；Core正确／错误凭据、普通覆盖保存拒绝、锁定撤销及原文件完整不变通过。完整Foundation与Clippy通过；详见macos-copy-upgrade-evidence.json。
- 用户新启动的独立试用窗口没有被操作／替换。产品另存授权、create-only目标事务／Core发布联合栅栏、恢复与GUI仍待实现；当前产品4.0保持只读，第3项及完整A/B/C/D仍未完成。

## 2026-10-23：创建副本与明确故障核对（ADR048）

2026-10-23 ADR048：正式create-only副本目标与Core／平台联合namespace栅栏接通，创建后完整密文核对才Created；失败／accessor晚到撤销保留不确定，原target明确核对后才能重试。正式存储18、Application53（最终三项另跑）、完整Foundation／Clippy通过；24组真正创建副本的独立往返与实际4.0源／4.1候选的48点存储SIGKILL通过。仍未接入Native／Swift／产品另存界面；第3项及完整目标未完成，下一项直接补正式平台与UI集成。

- 新copy destination不保留FD／授权／原库locator，固定目录身份、文件名和唯一target，只调用正式事务create-no-replace；原文件及冲突文件不覆盖。Core计划预付验证snapshot，接收并释放实际snapshot后才归还额度，单个namespace动作在Core→平台顺序的短栅栏执行。
- 七项新联合存储回归覆盖成功／同名冲突／权限拒绝与核对重试／逐个发布后失败／锁定／实际暂停IO取消／外层失败不确定；三项新Core回归覆盖状态与原target、发布后锁定、验证预留与归还。最终正式存储18、Application53，Foundation及最终Clippy通过。
- 新24组矩阵实际调用正式副本创建并由独立KeePass／XC确认；48点SIGKILL只覆盖字节存储事务，不冒充Native／Core跨进程业务恢复。证据macos-copy-create-evidence.json。当前用户试用窗口没有被操作或替换；下一项Native ABI／Swift scope、另存位置与明确升级UI及实际沙盒／GUI。

## 2026-10-23：正式副本Native与Swift绑定（ADR049）

2026-10-23 ADR049：独立copy-product／副本ABI1与生产Swift授权绑定完成，专用4.0重新认证／候选／确切目标／创建／核对／关闭接通，默认reader与local-only为copy版本0且无写入符号。四凭据scope拒绝重授权、升级后4.1编辑恢复保存重开、Prepared锁定拒绝创建及Native5项、完整Foundation通过；正式Native24组独立保真与48点存储退出通过。未接入主应用UI／实际沙盒，当前用户窗口不变；下一项直接做Mac另存选择、升级确认和新库切换。

- Core补齐写accessor尚未开始就拒绝时的确切target核对状态；Swift完整accessor结束后才处理inner结果，外层失败不误报Created。Nativecontext最多16，只持Core／密文计划和目标身份，无FD／路径／callback。close不等IO gate，锁定等遵从Core生命周期。
- 首次内部假书签缺少既有envelope，生产规则正确拒绝；仅修正harness。Clippy首次新增函数位置不合规则已调整，完整Foundation最终通过。证据macos-native-copy-evidence.json；实际沙盒／GUI和Native在途close／hostdestroy联合矩阵仍如实待验收。完整目标未完成。

## 2026-10-23：本阶段收敛为仅KDBX4.1

用户范围更新（2026-10-23）：本次个人试用版仅支持 KDBX 4.1。KDBX 3.x／4.0 的兼容、转换和升级均不在本阶段范围；此前相关计划和ADR作为历史记录保留，不再作为当前任务或验收前置。继续完成4.1建库、日常管理、安全体验与安装交付，完整产品目标仍未完成。

下一功能优先建库与条目／分组管理；不继续接入4.0升级界面。已有独立copy-product代码保留为未启用实现，不接入当前主应用。4.1常规另存、备份与冲突恢复仍属完整产品需求。

2026-10-23 ADR050：仅4.1主线新增条目创建、分组创建／重命名、分组分页及按组浏览；复用接受前持久加密恢复和手动保存。local-write49项、Flutter19项、正式Native／Swift24组独立往返通过；新增UI真实沙盒／GUI仍待验收。建库及删除／移动／回收站等继续待做，不再推进旧格式升级。

## 2026-10-23：私有GitHub与提交工作流

- 用户授权迁入其GitHub私有仓库：https://github.com/iamdennisme/keeplune 。本地main此前没有任何提交，首次建立当前开发基线；后续按单个可验证功能／修复提交并推送，约定写入AGENTS.md。
- .gitignore排除真实密码库、密钥文件、环境秘密、签名材料和生成产物；首次候选清单无密码库／密钥／证书文件。基线仍是开发中产品，不代表A/B/C/D完整完成。

## 2026-10-23：再次清理产品测试残留

- 按用户要求重新检查产品界面、菜单、平台消息及资源引用：当前源码未发现示例库、测试密码、测试入口或内部诊断面板；保持只展示用户任务与必要错误，不把正常保存／权限／恢复提示误删。
- 删除空白 RunnerTests 示例及其 Xcode target／scheme 测试配置，移除应用元数据中的 read-only Foundation 开发描述；内部合成验证继续与产品隔离，不进入应用资源或菜单。
- 删除5个未运行的生成测试应用；1个仍运行的旧应用为避免丢失用户未保存内容予以保留。后续交付只使用 Keeplune Release 应用，不交付 KeepluneIntegration。
- 本次清理与进行中的新建库功能分别提交；不将新建库未完成的互操作验收标为通过。

- 本次验证：Xcode 工程及scheme可解析，Release构建成功，严格签名校验通过；包内未发现密码库／密钥文件／测试资源目录，应用代码未发现固定合成凭据／示例入口／开发保存桥标记。新产物为 apps/desktop/build/macos/Build/Products/Release/Keeplune.app，未启动或操作现有窗口。


2026-10-23 ADR051：正式4.1建库接通Core一次性票据、生产Argon2id、create-no-replace授权事务及主密码／密钥文件组合表单与⌘N，创建后正常打开解锁。四凭据独立KeePass／KeePassXC继续管理保存及再保存、48点字节事务中断、完整Foundation、Flutter24项及Release构建通过；新界面实际GUI／沙盒尚待验收。完整A/B/C/D未完成，下一项为实际建库日常闭环与移动／删除／回收站。


2026-10-23 ADR052：条目／分组移动接入正式可恢复mutation与产品目标选择器，保留身份／字段／历史／附件，更新前父组和位置时间，拒绝根组／循环／同父级。24组Native／Swift独立KeePass／XC往返及再保存、local-write52项、Flutter28项、完整Foundation及Release签名通过；新增实际GUI／沙盒仍待验收，删除／回收站下一项，完整A/B/C/D未完成。


2026-10-23 ADR053：回收站／恢复、永久删除及清空确认接入正式持久加密修改，普通列表／搜索排除回收站。批量删除清理引用并记录tombstone，按真实当前／历史引用保留共享附件；六项新KDBX、两项vendor及五项Flutter回归通过。24组合／192保存阶段经独立KeePass完整比较／再保存和XC结构／配置／附件核对，完整Foundation、Flutter33项及Release签名通过。新界面实际GUI／沙盒仍待验收；历史附件操作、生成密码、凭据变更、另存与安装继续待做，完整A/B/C/D未完成。


2026-10-23 ADR054：Rust会话绑定密码生成接入系统安全熵，支持长度／类别／排除易混淆字符，以有界拒绝采样生成；新建和修改密码可直接生成填入，默认隐藏，取消／锁定拒绝迟到值。四项Core安全属性、Native输出合同、静／动态Swift各30例、Flutter40项（含最小窗口）与完整Foundation／Release签名通过。复用既有字段写入资格，未冒充新增独立保存矩阵或真实GUI；历史附件、凭据／最近打开、另存冲突及安装继续待做，完整A/B/C/D未完成。


2026-10-23 ADR055：历史目录／按需显示及完整恢复接入正式可恢复修改，保留位置、追加恢复前快照并精确绑定revision。24组合／48保存快照经KeePass完整比较与再保存、XC历史和全部当前附件字节核对，四项新KDBX、完整Foundation、Flutter47项／分析通过；真实历史GUI／沙盒仍待验收。附件管理、凭据／最近打开、另存冲突及完整安装继续待做，A/B/C/D目标未完成。


2026-10-23 ADR056：最近打开接入十项私有有界索引、已有只读书签恢复和正常解锁，清除不删除位置／密码库／草稿，过期或位置不符明确重新选择。Swift持久化／权限／损坏／链接／上限与新进程、正式Native四凭据和六项取消、Flutter51项／分析、完整Foundation及Release签名资源隔离通过。新增真实最近GUI／沙盒仍待验收；附件、凭据、另存冲突、设置与DMG继续待做，完整目标未完成。


2026-10-23 ADR057：全库搜索补齐当前／祖先分组名及跨页匹配，整支排除回收站；索引／遍历／Unicode转换预付预算，⌘F聚焦并全选已有查询。新增205条深层场景、Flutter52项／分析、完整Foundation和Release签名资源隔离通过。两次初始既有解析暂停回归失败，之后单独／完整及三次组合通过，原因未确定，保留安全枚举诊断及稳定性记录；不宣称已定位修复。真实GUI、附件、凭据、另存冲突、设置与安装仍待完成，完整目标active。


2026-10-23 ADR058：附件目录／添加／两步删除及显式导出接入产品；增删在完整历史与持久加密草稿接受后生效，精确revision拒绝陈旧操作。导出借用Rust字节，以Core→Native联合栅栏发布新0600文件，既有文件／链接不覆盖，普通失败清理临时明文，发布后失败保留不确定。24组合／72快照经KeePass完整比较与再保存、XC历史／全部当前附件字节核对；两项Application、三项KDBX、三项FD输出、Flutter58项／分析、完整Foundation及Release签名／符号资源隔离通过。真实附件GUI／沙盒及强制退出pending行为待验收；凭据修改、另存冲突、设置和安装继续待做，完整目标未完成。


2026-10-24：Foundation驱动默认串行运行独立Rust用例，保留每项内部显式并发和锁定／撤销／时序断言，显式RUST_TEST_THREADS仍可覆盖。凭据切片初次整套并行验证有持久化钩子等待失败，单独／组合重跑通过；全局预算使独立用例存在资源竞争，驱动调整后完整Foundation通过，未放宽任何生产限额或安全断言。ADR057旧失败未保留具体返回原因，不追溯宣称已定位修复。凭据功能与其互操作／界面证据仍分开收尾提交。


2026-10-24 ADR059：主密码／密钥文件变更接通正式可恢复修改及产品对话框；保存前原文件仍用旧凭据，草稿和后续编辑用新凭据，锁定后可直接以新凭据恢复。16种旧新认证切换×六算法96组合／288快照经独立KeePass完整比较／再保存和XC附件字节核对；四项新Core/KDBX、严格Swift文件防锁库策略、Flutter66项／分析、完整Foundation及Release通过。拒绝当前库身份和保留的应用文件作为密钥文件，漏事件snapshot失效也清空并关闭编辑器。真实凭据GUI／沙盒未验收；普通另存／冲突、Mac设置菜单、安装与全场景验收继续推进，目标未完成。


2026-10-24 ADR060：常规4.1当前会话另存接口完成，无需再次传主密码，采用新文件创建与完整密文核对，取消保持原会话及修改，错误／授权晚到失败必须在同一目的地明确核对。九项Core、七项存储、一项Native、完整Foundation及严格Swift通过；24组合／48副本与继续编辑快照经独立KeePass比较再保存及XC附件字节核对。菜单／目标选择、原草稿确切归档后切换、外部冲突及真实GUI／沙盒尚待接入；不把底层切片标成产品另存已完成，完整目标继续active。


2026-10-24：另存界面接线前审查发现取消检查未覆盖已开始publication的共同栅栏。补齐Core短发布／结果接受路径的取消检查；新增实际在途publication取消后namespace闭包不得执行、不得Created且原会话继续可用的回归，同时补强取消后begin拒绝。两项定向用例及完整Foundation通过；取消仍保留原会话、原文件及其已接受修改。


2026-10-25 ADR061：另存接入文件／密码库菜单及⇧⌘S，选择目的文件和目录授权、完整核对后确切归档已复制草稿并关闭旧会话，正常打开锁定副本，认证后继续编辑；原文件不写入。不确定结果可检查同一目的地或取消，取消不删已存在副本。11项Core、七项存储、Native合同、完整Foundation、Flutter72项／分析及Release签名隔离通过；24组合48快照独立往返再次通过，并逐组验证幂等finish、旧grant替换及较新草稿全部字节保留。实际GUI／沙盒仍待验收；明确保存冲突对话框、锁定恢复冲突另存、设置菜单和安装继续推进，完整目标未完成。


2026-10-25 ADR062：解锁中保存冲突提供取消／保留修改另存／确切归档后重新载入，离开保存遇冲突也能另存并取消原切换。放弃确认新增只读出私有记录摘要的正式观察接口，不再为确认重读原文件。24组合72快照验证真实前置保存冲突、修改副本完整保真及外部文件字节不变；逐组验证旧确认不能归档较新记录、最新确认及幂等归档、NotFound。79项Flutter／分析、完整Foundation及Release签名资源隔离通过。新矩阵的phase期望按已有Dirty前置拒绝合同更正，未改生产状态机。独立GUI尝试被Mac锁屏阻挡，未操作用户窗口／库／剪贴板；锁定恢复冲突另存、便捷错误恢复、Mac设置菜单和完整安装验收继续推进，目标未完成。


2026-10-25 ADR063：锁定恢复提示新增保留修改另存，冲突时也可用；先新凭据验证确切私有记录，释放解密模型／密钥后选择新目标，只创建副本而不产生原库编辑会话／覆盖授权。取消保留、旧确认／错误凭据／锁定迟到绑定拒绝。另修正恢复放弃后旧来源已撤销，改为重开文件再要求凭据。三项新Core、11项既有另存、Native输出、Foundation、Flutter86项／分析及Release签名资源符号隔离通过；24组合96快照独立字段／保护／历史／附件及再保存通过。新增fixture复用已锁定来源的错误按既有合同修正，无撤销放宽。GUI／沙盒尚待；缺失原文件恢复、归档失败便捷打开、Mac设置菜单和完整安装验收继续推进，目标未完成。


2026-10-25 ADR064：副本已完整保存核对但恢复归档／切换失败时，提供直接打开已保存副本；保留原库修改，不重试删除，不把不确定创建标成功。位置只在Native当前请求内保存，锁定／取消／切换清除；打开失败结束旧请求而不循环。Flutter89项／分析及Release签名资源检查通过，复用既有24组合96快照，不新增Core／writer／ABI。真实GUI、原文件不可用恢复／私有元数据只读降级、Mac设置菜单和安装继续推进，完整目标未完成。


2026-10-25 ADR065：设置入口／系统浅深外观、默认五分钟空闲锁定与三十秒条目复制偏好接入；原生事件＋单调时钟取代页面级闲置判定，Rust仍持有并撤销真实会话。中文原生菜单、中文Material组件、⌘F／⌘,和使用说明接通，移除不适用模板菜单；复制补查会话并限制系统跨设备接力。54组合偏好、冷进程和纯策略、96项Flutter／分析、Foundation及Release签名资源检查通过。独立GUI再次受Mac锁屏阻挡，无实际UI／剪贴板／用户偏好操作；OS事件／视觉／辅助功能、编辑框复制／输入隐私、缺失原文件和只读降级、图标与安装继续推进，完整目标未完成。

2026-10-25 ADR066：自有月亮锁孔图标／欢迎标记、可滚动解锁页、文件名标题／代理与未保存指示、窗口几何保存及禁用系统恢复快照接入。97项Flutter／分析、Release签名资源检查通过。独立唯一名称应用实际完成设置快捷键／深色与冷启动保留、合成库编辑⌘S、另存后重新认证，KeePassXC CLI重开确认修改；完整GUI矩阵／OS事件／剪贴板和几何恢复仍未完成。原生全选菜单正常，自动化按键不可靠不作为产品故障。继续原文件不可用恢复、元数据只读降级、输入／复制复核与安装交付，完整目标未完成。

2026-10-25 ADR067：私有恢复元数据不可用时，明确选文件可只读打开／认证浏览，无writer解锁或编辑token；原文件错误和最近身份校验不降级。99项Flutter／分析、Release与独立沙盒实际Recovery目录0000权限故障通过；恢复0700后旧会话仍只读，明确重开重新认证才恢复正常编辑入口，两个既有加密恢复文件字节不变。无Core／SDK／ABI变化，未重复Foundation／格式矩阵；继续原文件缺失恢复、输入复制完整复核、GUI与安装交付，完整目标未完成。

2026-10-25 ADR068：原文件不可用时的独立私有恢复Core／Native／Swift接口完成，不创建source／session／原文件写授权，重新认证后只保留密文并create-only另存。四项新Core、Native输出合同、完整Foundation／Clippy、Release签名与24组合120快照独立KeePass／XC往返通过；新增样本实际删除原文件，取消／锁定／陈旧确认／错误凭据拒绝。默认reader无新增writer入口。产品恢复列表／凭据和另存接线及实际GUI尚未完成，下一步直接接入；复制输入安全、OS事件与安装交付继续，完整目标未完成。

2026-10-25 ADR069：欢迎页／文件菜单接入独立恢复列表，清空最近后仍能发现记录；不读原文件／书签，选择后重新认证并只创建新副本。名称元数据缺失不隐藏活动候选，分页、错误重试及迟到撤销接通。104项Flutter／分析、严格Swift定位测试、Foundation和Release通过；独立实际沙盒完成原文件删除／最近清空→发现→错误凭据拒绝→另存→重开确认，XC CLI独立重开及处理后列表消失通过。复用ADR068的24组合120快照，未重跑格式矩阵；复制输入安全、OS事件／其余GUI和安装交付继续，完整目标未完成。

2026-10-25 ADR070：统一Native条目／编辑复制的受控写入、隐藏／本机标记、期限及所有权清理；Dart Clipboard.setData仅走带平台context的正式入口，主窗口菜单转发编辑Intent，关闭11个输入框补全／纠错等配置。110项Flutter／分析、私有AppKit板真实期限与所有权、Foundation和Release通过。实际条目按钮／一次快捷键专属板核对通过，但右键和后续键盘未稳定复现；最新后台路由收紧构建重验被Mac锁屏阻挡，复制GUI未放行。首次原生菜单曾写入合成标题到系统剪贴板，未读取原内容，已说明。继续复制GUI定位、Mac安全键盘输入、OS事件及安装，完整目标未完成。

2026-10-25 ADR071：复现主队列内嵌套common事件循环导致Dispatch清理到期仍保留内容，改为common-mode单次Timer与弱owner代理。真实期限／所有权、owner释放和嵌套循环回归、完整Foundation及Release通过。前一同菜单路由独立构建的快捷键复制、空板后右键复制、剪切及取消不改库通过；复制15秒设置的应用内布尔记录确认到期为空。新增Timer与真实系统文件窗口组合、精确锁定／OS事件仍待，Mac再次锁屏挡住进一步GUI。110项既有组件复用，无Core／ABI变化；安全键盘输入、辅助功能、其余GUI和安装继续，完整目标未完成。


2026-10-25 ADR072：图标按钮补齐字段相关操作名称、分组／密码库菜单及附件／历史／分页辅助名称；名称只用字段名，不读取字段值。113项Flutter组件、静态分析与Release构建通过。未改Core／ABI／写入路径，未重复格式或Foundation矩阵；真实VoiceOver和完整键盘使用尚待验收。安装包制作继续，完整产品目标未完成。


2026-10-25 ADR073：正式Keeplune Release本地DMG、Applications链接、自有高清安装背景与中文使用说明完成；29项包内文件／链接一致、镜像校验、严格签名／沙盒／资源排除通过。Finder独立窗口实际布局通过，从最终镜像复制后仅改外层身份的隔离应用完成合成库打开／解锁／详情操作名称／手动锁定／退出，原合成库不变。未替换用户实例，不冒充正式标识安装全流程或Gatekeeper公证验收。仅arm64、最低构建目标12.0、ad-hoc个人本地试用；安全输入、完整日常GUI／VoiceOver／OS事件继续，完整目标未完成。


2026-10-26 ADR074：实际日常GUI完成创建分组／条目、生成密码、附件、历史恢复、移动／回收站恢复及⌘S；XC独立重开验证字段、24字符生成密码、三份历史及附件字节。发现并修复原子保存后最近只读书签仍指向旧对象：用已有目录授权刷新只读书签并CAS续存，保留陈旧拒绝与身份检查；私有元数据失败不误报已提交保存失败。独立实际沙盒保存后及退出冷启动最近重开通过，重开后GUI附件导出字节一致。Release0.1.0+3与DMG已重建／挂载逐项校验／严格签名通过。无Core／SDK／ABI变化；继续建库与认证GUI、表单辅助名称、冲突恢复／系统事件／资源边界，完整目标未完成。


2026-10-26 ADR075：11处文本输入增加任务名称并排除装饰标签重复朗读，复现修复前标题输入语义label为空；新增字段角色／名称与建库密码遮蔽回归，115项组件／分析、独立及正式Release通过。构建4及DMG挂载／字节／签名检查完成，无Core／SDK／ABI变化。原生窗口重验被Mac锁屏阻挡，已请求连续解锁时段；四认证生产成本合成库已在独立target目录备妥，未入产品。继续认证／原生辅助／错误恢复／锁定组合及资源验收，完整目标未完成。


2026-10-26 ADR076：复现后台通知在主队列嵌套common循环内延后；新平台通知桥在主线程即时执行或转主run-loop common，锁屏／会话失活／睡眠／终止仍调用原撤销逻辑。相同严格Swift回归旧实现退出2、新实现0；线程／时序／移除观察者、完整Foundation、Release构建5及DMG挂载／签名／资源排除通过。没有向系统发送测试事件；不把私有通知回归当作实际OS锁屏或睡眠证据。Dart115项复用，无C ABI变化；继续原生辅助／认证／错误恢复／系统事件GUI，完整目标未完成。


2026-10-26 ADR077：补齐此前缺失的“打开网址”，Flutter仅传条目身份，Native按需读固定URL字段并在OS交接前重新核对会话／epoch／revision；仅HTTP(S)，拒绝userinfo／控制符／超限，错误有明确说明。原生策略回归、实际Core只读URI／版本／锁后拒绝探针、119项组件／分析、Foundation与Release构建6／DMG检查通过。无Core／C ABI／writer变化；真实默认浏览器GUI仍待解锁验收，没有把模拟启动当实际浏览器通过。完整目标未完成。


2026-10-26 ADR078：补齐自定义字段删除，确切revision、克隆前完整历史预留、标准字段／回收站拒绝，接受前加密恢复及删除前完整快照；只传名称的确认／取消／失败／迟到锁定处理接入。24组合72快照官方KeePass完整比较再保存及XC历史／附件字节、实际新候选48点SIGKILL、Core回归、Foundation、123项组件／分析及构建7／DMG通过。C布局不变，新增JSON命令合同及Swiftharness／生命周期同步维护。实际GUI／沙盒仍待，完整目标未完成。


2026-10-26 ADR079：修复字段编辑／新增自定义字段可接受超出既有8KiB读取上限的问题；Native按UTF-8准入并保留错误输入，已有超长字段及历史不截断，当前／历史读取提供具体说明。新建条目沿用既有前端上限，非相关修改不收紧，列表省略只影响布局。边界Swift6、Rust超限字段保真往返、125项Flutter／分析和完整Foundation通过；Release0.1.0+8／DMG29项字节一致、严格签名与资源排除通过。C布局及版本不变，header／harness／平台合同同步。回复解锁后窗口工具仍明确报告锁屏，未操作用户库或绕过系统锁；实际认证／建库、辅助功能、冲突恢复与OS事件组合仍待验收，完整目标未完成。


2026-10-26 完整目标核对：上一轮ab9c96a为实际进展；本轮重新检查源码、用户说明、十项验收和ADR074／076／077／079证据，修正当前交付索引仍指向构建7的问题。构建8的内部隔离副本已准备并严格签名，应用框架字节一致，执行代码在明确扣除重签名数据及长度元数据后相同；尚未启动。窗口工具再次明确锁屏，已请求连续可操作时段；建库／认证、辅助功能、冲突恢复及实际OS事件仍缺窗口证据，目标未完成。没有修改系统安全设置、操作用户库或增加无关功能。


2026-10-26 ADR080：构建8实际合成GUI完成新建库／分组／五字段条目、⌘S、退出冷启动最近重开及错误主密码拒绝；四认证／产品密钥选择、保护自定义字段增删取消／保存、默认Chrome网址打开及编辑器内⌘L通过。真正XC外部修改引发冲突，取消保留修改，另存副本认证及XC核对副本本地内容／原库外部密文字节不变通过；字段删除历史值与保护独立确认。编辑器一分钟空闲95秒后欢迎且详情消失；原生文件窗口空闲124秒取消后撤销通过，窗口仍打开时的即时遮蔽未证明。首次浏览器返回授权后一段界面未刷新，缩放／取消后恢复，重做正常，原因未定；原生表单AX名称／VoiceOver、系统锁屏睡眠、余下重载／授权故障、跨页GUI与资源响应仍待。无生产源码变化，不重建或重复旧矩阵；当前Release与安装包保持构建8。内部副本已恢复默认期限并退出，未操作用户实例／真实库／系统安全设置，完整目标未完成。


2026-10-26 ADR081：当前构建8实际独立应用完成205条全库／祖先分组搜索、⌘F、末页5条及密码／备注排除。针对UUID排序与AX仅视口可见，补正式Core整页核对，选择确切不在首100条、位于末页的目标，再实际搜索返回一条；不以首屏不可见或条目名称推断页外。生产成本KDF继承正式空库、官方KeePass生成4.1、XC独立确认205条，输入不变；无产品源码／资源变化，不重建相同Release或重复旧矩阵。完整原生辅助／系统锁屏睡眠／其余错误恢复与资源响应仍待，目标未完成。


2026-10-26 ADR082：当前构建8独立实际合成GUI，已应用修改后自有目录0555令⌘S明确报权限不足，保留dirty，原库密文字节不变；恢复原0755、产品重新授权后保存成功，错误消失，XC独立重开确认新备注（自动化末尾一空格如实记录）。随后长文本GUI探针实际提交为空，不能验证超限或推断生产截断，继续待验收；不影响前一权限快照证据。独立应用锁定退出，目录模式已复原；未改产品源码／系统安全设置，不重建Release或重复旧矩阵。完整目标仍未完成，继续真实系统事件、原生辅助、其余错误恢复和资源／响应。


2026-10-26 ADR083：构建8真实系统锁屏场景通过。独立合成会话先接受dirty并显示合成密码，用户亲自Control⌘Q后解锁；57秒实际观察欢迎页、秘密／详情／编辑器消失（默认空闲5分钟）。产品重开重新认证发现未保存修改，明确恢复、目录授权后dirty／备注恢复，⌘S及XC独立重开精确确认。未注入系统通知、未改安全设置，无产品源码变化；不将此扩展为睡眠或原生模态即时遮蔽已通过。完整目标继续未完成。


2026-10-26：上一轮实际GUI与真实锁屏验收已提交至71dc656。本轮真实睡眠／原生另存场景仍等待用户唤醒确认；重新核对独立应用进程4552仍在运行，未操作该窗口，也不把进程存在或待验收记录当作已完成睡眠。另在独立target准备保留正式建库KDF的有效4.1超长字段样本：单备注8193字节，经XC确认完整值，实际Core可认证／浏览、该字段明确资源拒绝、其他字段仍可读，密文哈希dae1c7acfae535549b12dfeeca499cd489bb7501507723b14543a92195f15afb。用于补验实际显示限制提示，替代失效的大文本输入探针；GUI仍未执行，未入产品或交付。无生产源码变化，不重复旧矩阵或重建Release。


2026-10-26 ADR084：读取实际系统电源记录后，确认10:45:52准备后未有Sleep/Wake，不将看不到密码或时间流逝当睡眠通过，原睡眠场景暂缓。当前构建8原生另存窗口跨默认五分钟空闲，迟到保存拒绝、无副本创建／源密文字节不变、回欢迎清除详情；重新认证发现加密未保存修改，恢复／保存及XC精确备注通过。仅证明原生模态＋空闲＋迟到操作与恢复，不证明底层窗口即时遮蔽或真实睡眠。无产品源码变化，完整目标未完成。


2026-10-26 ADR085：当前构建8独立实际GUI打开有效4.1／生产KDF、8193字节备注合成库，显示具体上限提示而非整库损坏，详情与其他字段可用；实际读取／编辑短标题并保存，XC精确确认标题改变且原备注完整8193字节保留。样本独立生成，不依赖失败的长文本输入注入。仅完成大字段读取提示及非目标保存保真，超限输入GUI、最坏资源与完整响应／原生辅助仍待；无生产源码变化，不重复旧矩阵或重建相同Release。完整目标未完成。


2026-10-26 ADR086：独立配置／外层身份的已安装XC2.7.12实际GUI编辑保存→Keeplune构建8修改保存→XC重开看到结果通过，固定原合成样本不变，独立窗口已锁定退出。新增内部官方引擎比较与七项负向探针，通过现有字段／保护、身份父组、旧历史、当前及历史专属附件字节、头类型与保护默认；XC正常化18个空标准字段及8处附件false→true明确计数，Keeplune阶段无此例外且零正常化。官方源与自测重新验证，无生产源码变化，不重建Release。KeePass完整GUI、剩余安全／辅助与完整目标仍未完成。


2026-10-26 ADR087：实际发现旧构建8隐藏输入的原生辅助功能可读原文，已撤回该DMG；所有隐藏输入换公开AppKit安全控件，平台上下文同步清除、在途替换／编辑／回车及迟到拒绝接入，无Core／C ABI／writer变化。Foundation、132项组件、分析及构建9通过；实际安全角色／名称与AX无原文、显隐、建库、XC确切认证、最近重开／错密拒绝／回车解锁、24字符生成保存及编辑读回通过。一次显示编辑页⌘L未响应而菜单锁定正常，继续定位；完整凭据修改／辅助／睡眠仍待，新安装包暂未提供，目标未完成。


2026-10-26 ADR088：实际显示密码编辑框稳定两次拦截⌘L；Mac窗口先处理明确Command＋L并调用既有锁定，其他组合交还系统。构建10／严格签名通过；同框架独立合成窗口认证、编辑及显式显示后⌘L实际回欢迎，秘密与编辑器消失，旧场景失败／新场景通过。无Core／ABI／writer变化，不重复未改动的保存矩阵；完整目标与重打包继续。


2026-10-26 ADR089：构建10独立实际GUI完成正确密码＋错误密钥拒绝／清空密码，重新输入正确组合、仅密钥文件无密码控件及空主密码组合解锁，四个固定原库密文不变。正式Release与DMG重建／29项一致／严格签名／沙盒／资源排除通过。打包前后主执行文件不完全相同（Cargo registry配置变化），故从最终镜像另复制、去签名临时副本执行文件精确比较并实际重验安全输入／解锁／保存值显式显示／⌘L清除，通过后退出。使用说明补具体显示操作，旧8包由10替代；完整目标继续未完成，凭据修改／睡眠／辅助／其余恢复继续。


2026-10-26 ADR090：针对实际显示密码后AX缺失眼睛按钮，把四处显隐动作移到输入语义代理外并保留同宽装饰空间。新增聚焦编辑器后独立名称／切回隐藏保值回归；133项Flutter、分析及构建11／严格签名通过。无Native／Core／ABI／writer变化，不重复Foundation或格式矩阵。Mac锁屏，已请求解锁，实际按钮／键盘／布局及冲突重新载入仍待；当前DMG保持已验构建10，不交付未验11，完整目标未完成。


2026-10-26 ADR090后续：上一轮为显隐按钮实现的实际进展；本轮窗口工具仍明确Mac锁屏，未再次请求相同解锁或尝试绕过。加强现有定向回归，以聚焦编辑器后的Tab与空格代替鼠标完成隐藏并保留确切值，八项通过；只修改内部回归，不重建相同Release，不将组件键盘通过作为实际Mac／VoiceOver通过。冲突重载及原生重验继续等待已请求的解锁，完整目标未完成。


2026-10-26 ADR091：解锁后实际构建11显隐按钮仍缺AX，确认仅兄弟布局不足；加明确语义边界并保留输入名称，模拟实际外层名称的新断言旧实现失败／当前通过。完整133项／分析及构建12／严格签名通过；同框架与去签名临时主执行文件精确的独立窗口实际显示后有“隐藏内容”，AX点击切回原生安全框通过并取消编辑。实际Tab＋空格未切回，键盘／VoiceOver仍待，不以组件结果替代。另发现冲突重载旧书签失效、外部文件不变，单列修复；DMG仍为10，完整目标未完成。


2026-10-26 ADR092：实际冲突重载复现旧读书签在外部原子替换后失效；借已明确授权目录重新生成只读书签，generation发布后沿原openLocation重开，discard同步撤销原生输入。Foundation、构建13／严格签名通过，未改UI的133项复用；丰富4.1样本真实本地dirty＋XC改磁盘仍4.1＋⌘S冲突＋重新载入／重新认证，外部标题／clean／无旧恢复通过，外部密文及固定源不变。初始简单样本XC改为4.0的只读结果如实区分，不升级或扩大格式范围。当前DMG仍10，新包及剩余全场景继续，完整目标未完成。


2026-10-26 构建13交付：显隐独立语义边界及外部替换重载修复合入正式Release／arm64 DMG；29项挂载一致、严格签名／沙盒／镜像／资源隔离通过，包内框架及去签名临时主执行文件与已实际验证构建13副本完全相同，不重复未变窗口或格式矩阵。固定合成凭据标记／开发桥无命中，说明一致；旧10包归档，新镜像SHA-256为142ae0772ca6d112373942416c71f499070b907dd8dd18b98797903f46f42871。仍有实际键盘／VoiceOver、凭据修改、睡眠等验收，完整目标未完成。


2026-10-26 ADR093：用户实际报告确认密码框不能连续输入；生产适配器＋真实自有离屏AppKit控件复现旧autofocus抢焦点，消费请求并引入弱焦点所有者／实际become响应／结束编辑延后有代次检查，保留活动重挂焦点和有界插入位置；旧失败、新回归通过，构建15／严格签名通过。用户构建14确认两框可输入并应用，首次快捷键仍dirty未误报，用户点击保存后XC新凭据成功／旧拒绝、产品最近重开新凭据认证通过；建议密码不匹配实际因用户采用另一合成值，不记录值。构建15待最终包与余下验收，完整目标未完成。


2026-10-26 ADR094：用户主密码修改从实际应用到点击保存clean，XC实际新合成值通过／旧值拒绝及产品最近重开通过；建议值不匹配因用户另选合成值，未记录值。新增内部官方引擎完整canonical、当前／旧历史附件字节和保护精确比较，仅允许MasterKeyChanged改变，五项指定类别负向及官方4.1另存重开通过，原固定源与候选不变。正式构建15／DMG29项挂载一致／严格签名／镜像／沙盒／资源排除通过，最终镜像精确独立副本实际安全输入新凭据解锁、clean、⌘L清除退出通过；旧13归档。新包哈希05d1353a8b48c4fe85302741acbf109fb0a1c2a5194f4ebea980b357c8a54a7d，完整目标仍未完成。


2026-10-26 应用副本清理：按用户要求只保留一个最新正式应用。确认所有待清理应用均未运行后，将正式Release构建15移动到用户Applications/Keeplune.app，29项包内文件／链接不变且严格签名通过；24个旧版／独立验证副本（含本轮自建XC验证副本，不含官方KeePassXC）移入系统废纸篓，25个原路径的应用注册均注销，新路径重新注册。物理目录和Spotlight现存结果核对仅一个Keeplune，项目构建／target内无剩余Keeplune.app。仅操作应用包，密码库、密钥与容器不动；旧路径属于历史验收记录。AGENTS记录后续验证副本及时清理，不再累积。无生产源码变化，不重复构建／格式／Foundation测试；完整产品目标仍按既有未完成项继续。
