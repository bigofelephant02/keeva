# ADR 023：合成 KDBX 编辑与 Core／Native 保存闭环

日期：2026-10-22。状态：合成非沙盒联合保存及独立客户端验证通过；后续实际 App Sandbox 验收已通过 ADR 025 所述范围，F2 未放行。

## 决策和隔离

Application 的开发保存状态机接入真实合成 KDBX 编辑器、借用目录 FD 事务和 macOS 原生写授权。Rust 持有 revision、dirty、候选加密身份、保存结果及恢复决策；Swift 持有 bookmark、目录授权、短生命周期 lease 和结果交付代次。Domain/Application 不依赖具体 codec 或平台类型。

`SyntheticEditCodec` 仅在显式 `dev-fixtures` 下导出，只接受固定公开合成凭据。调用方还必须验证专用合成工作目录标记。普通 `KdbxCodec` 即便与开发功能同编译，也不允许编辑。产品 Native 仍为 ABI v5，无编辑／保存入口，默认依赖图排除本地 writer，产物排除 `_kltf_` 开发符号。独立开发桥是 ABI v2，位于单独 workspace，不链接进用户应用。

产品继续遵守 AGENTS.md 的无测试、示例和工程诊断入口约定；本次不操作用户手测窗口、不读取真实密码库。

## 编辑和历史

合成编辑器只修改指定 UUID 条目的标题，保持原保护标记、其他字段、附件和引用，更新修改时间，并把修改前的无递归历史快照追加到历史末尾。固定凭据编码不得悄悄改变数据库密钥或 KDF/cipher 配置，输出密文最多 32 MiB。

固定上游 `keepass 0.17.0` 的 `History::add_entry` 前插，与官方 KeePass `PwEntry.CreateBackup` 的时间顺序不同。本次增加明确的 `append_entry`，只由合成编辑器使用，不改变现有 add_entry/track_changes 行为；补充顺序测试及完整可逆 vendor patch。UPSTREAM.json 与原始源码指纹不变，没有更改密码学算法。

编辑/编码的单项限制不等于全进程明文模型、历史、附件复制及编码中间缓冲区预算已经完成，不能据此批准生产保存。

## 联合发布和撤销

- 开发桥的 Core controller 不保留路径、FD、bookmark 或主密码；操作只同步借用授权 descriptor。固定文件名、凭据模式和粗粒度返回值不交付字段、完整模型或密文。
- 一次 controller 只接受一个普通命令；lock/revoke/shutdown 不等待其 bulk IO/KDF。Core 命令和 legacy storage 句柄从全局唯一分配器取得，不能跨种类使用；所有失败输出清零。
- 发布顺序为 Core 生命周期 mutex → Native grant mutex → 单个封闭 rename/link/unlink syscall。namespace 暂停点在两把锁之外；不在发布栅栏里做完整写入、hash、sync、Core/registry 重入或跨线程回调。C thunk 同步调用且恰好执行一次，未执行／执行两次／执行后拒绝不能变成成功。
- Native 撤销 observer 在 grant mutex 之外同步通知 Core；重叠 revoke/revokeAll/shutdown 也必须等先前通知完成才返回。最多 64 observers，移除不再接收通知；过期授权上注册立即通知并拒绝。
- Observer 携带特定 Core authority cookie。旧授权的迟到通知不得撤销已重新授权的绑定。Swift 的交付代次只阻止迟到返回，不取代 Rust 会话与候选身份判断。
- 已发布后的不确定状态必须优先于普通撤销错误。Swift 的内外两层 lease 检查均保留 status 9，不得因外围 withDirectory 在返回时抛出 revoked 而丢失该结果。

## Core 一致性补充

编码工作即便在锁定／撤销后，仍占实际 encoder permit，直到工作返回。最多四个在途 encoder，不能通过反复撤销重开绕过并发限制。ledger 在 Encoding 取消且尚无候选时释放尝试；有候选的 Prepared/Saving 则保守保留身份为 Uncertain。

同源只允许一个写绑定；尚解锁的 dirty 模型即便解绑，也禁止 source refresh 或以另一个旧模型重新绑定来清掉未保存修改。明确安全锁定可以丢弃明文模型；仍需保留必要的非明文尝试身份。

保存确认必须重新观察完整加密快照并核对候选身份及版本，不能只接收“提交成功”的布尔值。成功／候选恢复更新 source 密文缓存与 epoch，使其他旧模型失效。预算不足则撤销旧缓存并保留不确定尝试；早已复制旧密文、正在解码的 unlock 也必须拒绝交付。

恢复分两步：先在独立新授权下执行存储 sidecar 协调，再只读观察实际快照并交给原 Core 对照候选／原始身份。旧 Core ticket 不授权恢复写入；仍 live 的 Prepared/Saving/Encoding 不能被并发恢复。未知外部内容保留现场并报告冲突。重新授权仍解锁模型时保留 dirty revision；锁定／shutdown 后不复活旧 token，使用新会话／新 host。

## 实际证据

- 首轮 Foundation：默认 Rust 60 项（Application 31 / KDBX 28 / Native 1）；开发存储 18、KDBX 开发 29、vendor 补丁 4、独立开发桥 2 项。fmt、Clippy `-D warnings`、release、生产图／符号隔离、Swift ABI v5 静态／动态及原生能力 harness 全部通过。日志 `target/f2-core-native-save-foundation.log`。
- 新 Swift 联合 harness 使用真实合成加密库，四种凭据模式均完成编辑、准备、提交、备份和重开；Core lock／Native revoke／Core shutdown × 八个事务阶段及四个 namespace 边界，共 36 个取消点通过。包括同步 observer、迟到结果清零、不确定结果优先、独立存储恢复，以及原始在场保 dirty／候选在场确认 saved 的重新授权。
- 独立编辑矩阵为三种 KDF × 两种 cipher × 四种凭据，共 24 例。官方 KeePassLib 2.61.1 未改上游源码的 headless 引擎比较精确标题变化、保护状态、追加历史及全部附件字节，再独立保存并由正常有界 Core 重开；KeePassXC 2.7.12 比较 XML 语义和当前附件字节，源文件 hash 未变。另用实际编辑候选完成 32 个 SIGKILL 恢复点，恢复字节严格等于原始／候选。证据 `docs/f2-edited-preservation-evidence.json`。
- 既有 KeePass 24 例、认证异常结构 17 例重新回归通过。KeePassXC 七例回归脚本修复了按首个 Item 变异可能命中被排除保留键的问题：改为按固定合成 key 定位，失败报告只输出结构路径／阶段，不输出值。另处理最低 100ms 校准偶发超过 AES 资源上限：最多生成八个独立候选，记录超预算元数据并选择预算内样本，不降低产品上限。七例重验结果见汇总证据。
- `verify_mac_core_save.py prepare` 已构建并 ad-hoc 签名新的独立 App Sandbox helper；它仅选择脚本生成的合成目录，计划验证真实选择及第二次独立启动 bookmark 恢复。执行选择时 macOS 已锁屏，未完成系统面板，已终止自己的 helper。因此本轮不能声称新 Core 联合接线通过实际沙盒。ADR 019 的旧平台 probe 仍只证明当时的授权层，不替代此次接线。

## 后续关卡

先完成新 helper 的 select/restore/collect，补新接线实际 OS 沙盒证据。随后推进队列、常驻模型及编码中间资源预算，OS 权限变化侦测和安全／设备测量，以及 dirty／冲突／恢复产品交互设计。生产保存资格仍未开放。

存储原子条件替换仍只对遵守协议的 writer 成立，不是针对任意外部程序的原子 CAS；进程 SIGKILL 也不等于物理断电／满盘／网络卷证明。官方 headless 引擎不等于 packaged KeePass GUI 或 Windows 平台验收。F3 签名扩展与 F4 多 Engine 未在本轮验证。

后续：ADR 025 已完成新联合接线的实际 App Sandbox 选择／冷启动恢复，并补充同一库映像的共享解锁名额；以上锁屏阻塞为首轮历史记录。
