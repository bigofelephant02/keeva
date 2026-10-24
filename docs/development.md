# 本地开发

## 环境

仓库由 `rust-toolchain.toml` 固定 Rust 1.92.0，`Cargo.lock` 固定依赖。Flutter 由 `.fvmrc` 固定 3.47.7（2026-10-20 由 FVM stable 列表解析，官方 tag 已验证）。FVM 的项目配置明确使用 Flutter 官方仓库，避免继承本机针对 OpenHarmony fork 的全局设置。

```sh
fvm use 3.47.7 --force --skip-pub-get
python3 scripts/verify_foundation.py
```

当前根目录是 Rust workspace，还没有 Flutter package，`--force` 用于跳过 FVM 的 Flutter 项目目录检查。后续 UI 使用 `fvm flutter`，不要使用可能指向其他版本的全局 `flutter`。

验证入口执行 Rust 格式检查、workspace tests、Clippy、release 原生库构建，再在 macOS 生成临时合成 KDBX，并编译/执行 Swift 静态和动态链接 harness。临时库在退出时删除，不读真实密码库。非 macOS 仅执行 Rust 检查并明确跳过 Swift。

验证还会检查 `vendor/keepass/keeplune.patch` 能否还原固定上游指纹，并执行六个定向补丁测试。第三方本地补丁的来源、许可证和维护方式见 `vendor/keepass/README.keeplune.md`。没有改动密码学算法；原上游无界 parse 仍存在，但产品适配器使用有界入口。

本地事务适配器位于 `vault_storage`，仅 `dev-fixtures` 导出合成目录 API；默认构建没有本地 writer，常规验证检查它不进入 Native 生产依赖图。在 Unix 执行路径／借用 FD 共 18 项存储测试，macOS 验证流程还生成临时 KDBX，在 path/FD × create/replace 的 32 个阶段 SIGKILL 子进程，重开/恢复并用 codec 解锁验证。所有文件自动清理，不使用用户提供的库。

独立复查事务单测：

```sh
cargo test --config config/cargo-china.toml --offline -p vault_storage --features dev-fixtures --locked
```

能力/错误和边界见 ADR 007：参与者协调不等于外部客户端原子 CAS，sync_all/SIGKILL 不等于断电审计；StorageFull 是注入测试，权限拒绝有实际文件系统测试。真实授权路径尚未接入产品。

安装 KeePassXC CLI 后，可单独运行可重复的跨客户端窄验证（只使用临时合成库）：

```sh
KEEPLUNE_CARGO_ARGS='--config config/cargo-china.toml --offline' python3 scripts/verify_keepassxc.py
```

该脚本验证 CLI 3.1 新库被拒绝，并验证 Rust 4.1 合成库经 KeePassXC 添加组/条目并保存后可由 Core 重开；本机保存结果为 4.0，不能据此声称 4.1 完整字段保真。

## 中国网络下载

rsproxy 是可选 source replacement，不修改全局 Cargo 设置：

```sh
cargo test --config config/cargo-china.toml --workspace --locked
KEEPLUNE_CARGO_ARGS='--config config/cargo-china.toml' python3 scripts/verify_foundation.py
```

依赖缓存齐全时可再加 `--offline`。网络参数应放在 Cargo 子命令之后，保证 `cargo clippy` 的内部 Cargo 调用也收到配置。仓库中的配置不包含代理地址或凭据。

HTTP 代理通过运行下载命令的进程环境指定 `http_proxy`、`https_proxy`；SOCKS 可另用 `all_proxy`。代理配置属于机器环境，不写进 `.fvmrc`、Cargo 锁文件或代码。

## Foundation 边界

- `vault_domain`：有限 UI 投影、稳定错误，无业务秘密的通用序列化接口。
- `vault_application`：会话、epoch、撤销、Codec / StorageProvider ports 和 MemoryStorage。
- `vault_kdbx`：隔离带有界读取补丁的 `keepass = 0.17.0`，支持 KDBX 4.0/4.1 主密码/keyfile/组合只读；3.1/未知版本明确拒绝。
- `vault_native`：ABI v5（保留 v1/v2/v3/v4 入口）、非复用句柄、调用者自有缓冲区、错误码与 panic unwind 边界；凭据存在性和 keyfile 错误见 ADR 011；只读 source/ticket 与授权撤销见 ADR 014；有界事件/生命周期快照和恢复见 ADR 015。
- `foundation/harness/native_smoke.swift`：只处理已知合成数据；不构成 Credential Provider target。

生产库没有保存 API。仅 `dev-fixtures` feature / 测试构建启用第三方写入能力用于生成合成文件；测试 KDF 刻意降低成本，不得复用为产品默认参数。

同步 ABI 必须从原生后台队列调用。调用者对借用内存的合法性负责，并清理已有投影；Rust lock 不会擦除 Swift/Dart 已经持有的数据。错误码 `AuthenticationFailed` 同时覆盖错误凭据和 header 认证失败，不能承诺精确区分文件篡改。

头部/KDF、流式解压、inner header/附件和 XML 结构预算已接入 codec，具体策略见 [ADR 008](adr/008-resource-preflight.md)。同一 native image 的 codec 解锁串行执行，同一 CoreHost 直接／source 解锁已共享四个实际工作名额（ADR 024），跨 host／image、异步取消与多个常驻模型总预算仍未完成；仍只允许合成数据 Foundation 验证，不能替代设备性能和安全审计。版本与写入边界见 [ADR 009](adr/009-kdbx-read-and-write-policy.md)。

## 隔离 macOS 集成测试

先按 scripts/run_macos.py --build-only 准备合成 fixture 和 Rust 库，再运行：

```sh
KEEPLUNE_CARGO_ARGS='--config config/cargo-china.toml --offline' python3 scripts/verify_desktop.py
```

测试复制源到有标记的 target/desktop-integration-source，使用独立 bundle/container，不替换现有主应用实例。运行真实 macOS Engine、原生桥接与 Rust；输入为显式注册的测试键盘，不是 OS IME 验收。详情见 ADR 016 和 docs/macos-runtime-evidence.json。

## 内部合成编辑与联合保存

`foundation/fixture_bridge` 是独立 workspace，开发 ABI v2 保留旧 v1 接口，仅内部 harness 使用，不进入产品 Native 或 Flutter target。`verify_foundation.py` 同时验证其 C／Swift 输出清零、单次封闭发布回调、Core→Native 锁顺序、36 个真实合成库取消／恢复点和产品符号隔离。

```sh
KEEPLUNE_CARGO_ARGS='--config config/cargo-china.toml --offline' python3 scripts/verify_edited_preservation.py
```

上述入口只生成临时合成库，执行 24 组实际标题编辑、历史追加、条件提交、完整备份与 KeePass/KeePassXC 独立重开，并用实际候选完成 32 点进程恢复。不会输出字段／模型／XML。依赖官方 headless 引擎的来源校验和已安装 KeePassXC CLI，详见 ADR 023；不代替 packaged GUI、实际沙盒、设备性能或安全审计。

新的真实沙盒联合保存入口是 `verify_mac_core_save.py prepare/select/restore/collect`，必须在桌面解锁时使用，系统面板只能选择脚本新建的合成目录。prepare 仅构建、签名、生成样本，不意味着选择／冷启动已通过；状态见进度记录。内部 helper 不打包进用户应用。

2026-10-22 更新：ADR 025 的真实沙盒 select/restore/collect 已在合成目录完整通过；同一 Application 库映像新增 16 个跨 host 共享实际解锁名额，保留每 host 四个上限。全局字节预算仍未完成。

ADR 026 为 ReadOnlySource 缓存和复制前的源发布 reservation 提供同映像 256 MiB 共享字节预算；每 host 64 MiB 和每文件 32 MiB 保留。按 capacity 及实际 buffer／provider owner 归还，替换同时收费；这不是完整 RSS／明文模型／解码副本／编码中间内存保证。

ADR 027 将产品 Core 的 source 解锁改为共享不可变且持有缓存 reservation 的快照视图，避免重复分配整份密文；codec 期间不持 source／host mutex，旧快照继续预算并服从 epoch 撤销。通用 owned StorageProvider 副本合同保持原样；不宣称整个 codec/RSS 已完成预算。

ADR 028 增加固定模型容量计费、同 image 模型额度及编辑前重叠预留；合成 encode 还必须通过正常有界 reader 认证／解析及写入结构准入，才能交付 SavePlan。这是 retained-model 计费与候选一致性保护，不是全部 parse/encode 峰值或 RSS 证明；验证与额外 KDF 成本见 ADR。

ADR 029 为开发 SavePlan 增加独立共享 256 MiB 字节池，编码前预留、实际 Vec capacity 加结构计费，取消／锁定／关闭／提交不提前归还仍持有计划的费用。额度不足不开始编码，保留 dirty；外层密文 writer 精确扩容。vendor 中间分配及完整 RSS 仍需后续验收。

ADR 030 的 opt-in codec 保存入口限制序列化 XML（24 MiB）、完整 payload（32 MiB）和 compressed（32 MiB）的长度／capacity；gzip finish 同样受限。阶段失败映射 ResourceLimit，Core 不交付计划、不清 dirty。普通 save API 不强加这些限制；产品仍无 writer。DTO／稀疏附件重排／解析和 HMAC 临时 owner 的预算仍未完成，测量见 ADR 与证据。

ADR 031 使 opt-in limited save 直接写入相同 HMAC data block／terminator，去掉完整 framing Vec，单次写入最多64 KiB；旧 save 保留旧实现供差异比较。短写／Interrupted／WriteZero／PermissionDenied均按Write合同传播，外层候选使用32 MiB内的摊销扩容。默认产品仍只读。

ADR 032 的 limited save 用带Database借用生命周期的附件引用列表，按源ID排序并只映射输出DTO中的当前／历史binary引用；不复制附件内容或为稀疏编号克隆整库。旧API保持owned合同，悬空引用拒绝，源模型不变。其余DTO／头部及解析scratch仍待验收。

ADR 033 的xml_write_allocation_charge仅扫描固定模型容量／布局，为limited save的conversion_bytes前置检查及合成adapter独立128 MiB/工作、256 MiB/image转换池提供费用。vendor返回、实际转换owner析构后才归还，再做候选reader复核；关闭Core不提前归还在途费用。它不覆盖reader解析、KDF、阶段buffer或全进程RSS，详见ADR费用规则与分类回归。

ADR 034 在认证和有界解压后、inner-header／DTO前按XML长度／节点／binary扩展预算预留独立768 MiB/image解析费用。模型真实返回并付常驻费用后才归还，lock_all／shutdown不提前归还在途工作；旧结果继续撤销。外层密文与压缩Vec提早drop。此池不覆盖前置KDF／解密解压或全进程RSS，费用规则与legacy binary层级／namespace识别见ADR。

ADR 035 从严格preflight返回公开KDF工作描述，在gate内、vendor KDF前预留独立512 MiB/image工作费用；读取取得解析费用后才归还前置费用，编码实际返回后才归还再进入候选reader。规则及容量/RSS区别见ADR。

内部合成资源实测（macOS，无产品UI）：

```sh
KEEPLUNE_CARGO_ARGS='--config config/cargo-china.toml --offline' python3 scripts/verify_resource_profile.py --output target/resource-profile-new.json
```

报告路径必须不存在；每次只生成并读取新临时合成库，七类／每类三次，自动清理样本，报告仅保留公开KDF参数、字节数、SHA、RSS／耗时与环境元数据。工具构建和生成不计入读库测量，无真实库输入或产品开关。最新实测见docs/f2-resource-profile-evidence.json；不外推并发／长期同进程／GUI或扩展资格。

ADR 036 在 Native 明确观察 permissionDenied 后撤销原 capability 并同步通知 Core。通知必须在协调 accessor、lease、scope 和 publication 锁全部退出后，禁止从 namespace callback 重入 Core。原错误保留，旧授权不因恢复文件权限复活；未知 IO 不推断权限撤销。Rust 内部 syscall 的 status7 当前仍合并不同失败，该精确传播尚待实现。验证仅 chmod 临时合成副本，不操作用户库／窗口或系统隐私设置。

ADR 037 将已绑定FD provider的真实IO权限拒绝与最终粗粒度错误分开传递。独立开发桥当前ABI3：kltf_callbacks末尾增加可空io_denied(context)，旧ABI2布局不能混用，所有开发harness须用当前header重新构建。回调可能在Core／Native发布锁内，仅允许当前lease记录布尔值，不调用Core／registry／IO；完整Native accessor退出后再撤销，保留已有status9。产品ABI v5与只读能力不变。真实沙盒历史记录不因此自动升级为新构建验收，细节与六项真实chmod拒绝／恢复证据见ADR037。

个人完整试用目标与逐项状态见docs/macos-trial-plan.md，当前产品ABI6提供明确的字段目录／按需字段读取和全库非保护标题／用户名／URL搜索。详情及字段JSON64 KiB、搜索2 MiB，调用方清理输出并按epoch／UI请求代次拒绝迟到值。复制仅经原生剪贴板，不向Dart传复制值。App仍只读；完整编辑保存和加密恢复待实施，系统通知接线不等于真实OS验收。最新构建／回归及源码指纹见docs/macos-trial-browsing-evidence.json。

本地构建脚本会先重签当前构建的App.framework，再用Release.entitlements对外层.app做ad-hoc签名，最后deep／strict验证，以避免Flutter增量AOT更新后嵌套签名失效。此为个人本地试用封装，不是Developer ID或公证流程。

正式会话编码开发验证（不启用默认Native写入）：`cargo test -p vault_kdbx --features local-write --locked`；组合特性回归 `cargo test -p vault_kdbx --all-features --lib --locked`。合成独立客户端矩阵 `python3 scripts/verify_edited_preservation.py --session-key`，仍只生成marker保护的合成输入并create_new输出，不能用于用户库。当前仅Core candidate与合成FD链路通过，正式目录／Native保存／加密恢复及UI未完成；商业完成度阶段门槛见macos-trial-plan.md。

ADR040 的正式 `edit_prepare` 将一批 FieldEdit 与已认证的加密候选共同发布。新标准字段保护默认读取数据库配置；密码始终保护。内部矩阵可用 `python3 scripts/verify_edited_preservation.py --staged-fields`，只生成合成输入，检查六类字段、单次历史、附件、保护策略与24组独立客户端往返。查询额外核对模型Arc身份，旧模型不能附带新revision返回。持有SavePlan不是磁盘加密草稿；产品编辑须等正式授权目录及持久恢复接通，默认Native仍无写入。

ADR041 的 `vault_storage/authorized-storage` 是不依赖marker的正式单文件目录适配器，必须提供同步NamespaceFence，每次重新借用授权FD；不可把OS路径／scope推断当授权。默认Native没有启用。单独回归 `cargo test -p vault_storage --features authorized-storage --locked`，组合回归 `cargo test -p vault_storage --all-features --locked`。内部 `python3 scripts/verify_edited_preservation.py --authorized-directory` 仍只创建marker合成输入，走正式会话编辑与授权目录适配器，验证24组合及48点进程中断；不是用户库工具。正式journal使用目录级隐藏sidecar与basename scope，原fixture协议保持不变。当前拒绝点开头basename；pending journal需按原确切选择名恢复，不猜测另一个拼写。持久加密草稿／Native桥／UI与实际沙盒保存继续待验收。

ADR042 的 `vault_storage/recovery-store` 在私有授权目录保存有界envelope，只含来源ID／密文身份／revision和KDBX密文，checksum不等于抗恶意篡改认证。`edit_prepare_recoverable` 成功之前须完成真实恢复端口同步和核对；取消Prepared内存计划后用 `save_prepare_recovery` 精确保存，不重新编码。`unlock_recovery_source` 要求新凭据、当前原文件和来源epoch，并由正式codec提供恢复写入资格。内部矩阵 `python3 scripts/verify_edited_preservation.py --recoverable` 实际落盘、锁定、换host／state、认证恢复再保存，另执行候选及envelope各48点退出。常规Foundation包含恢复特性与额度回归；产品Native／草稿发现恢复放弃／UI尚未接通，不可直接拿开发CLI操作用户库。

ADR043 正式Native构建使用 `cargo build -p vault_native --features local-product --release --target-dir target/local-product --locked`；主ABI6不变，可选扩展ABI1及错误／scope／callback／生命周期合同见C header。默认reader的kl_local_abi_version返回0，不链接其他扩展函数。`python3 scripts/verify_local_product.py` 仅用合成私有目录验证生产Swift绑定与正式CABI；`python3 scripts/verify_edited_preservation.py --local-product` 实际走该绑定产生24组独立客户端输出。标准Foundation包含单独正式构建验证，默认archive与开发符号持续隔离。新验证不是实际App Sandbox或主应用编辑界面验收。Native ABI边界安装panic输出保护，宿主不得随后替换hook；不覆盖abort／OOM／无效C指针。

ADR044 平台私有workspace／来源与bookmark验证已包含在 `verify_local_product.py`／标准Foundation。实际沙盒另执行 `python3 scripts/verify_mac_local_product.py prepare`、`select`（仅选择其输出的新合成目录）、`restore`、`collect`；脚本使用独立bundle `dev.keeplune.acceptance.localproduct`，不操作主应用。实际输出与源码指纹单独记录，不由headless测试代替。未开放主应用写入；移动库的来源重新关联与明确草稿放弃仍待实现。

ADR046 产品源码现在显式链接target/local-product；默认Cargo Native仍只读。`scripts/run_macos.py` 会构建新的正式编辑源码，4.0仍只读。验证优先 `python3 scripts/verify_desktop.py --build-only --isolation <唯一小写名称>`：生成同层独立workspace／bundle、离线Flutter构建、重新签封framework与app并严格检查，不启动用户app。实际GUI仅选择本轮marker合成目录，不能用产品包的隐藏开关／测试入口代替；最新guard构建的GUI复核与先前实际轮次分开记录。


常规Foundation驱动默认以一个Rust测试线程运行独立用例，避免不相干场景争用同一进程的全局编码／候选预算；单个用例内显式启动的并发、锁定、撤销和非阻塞检查不受影响。需要有意压力运行时可显式设置RUST_TEST_THREADS覆盖，预算拒绝仍属正常生产行为，不能据此放宽生产限额或功能断言。
