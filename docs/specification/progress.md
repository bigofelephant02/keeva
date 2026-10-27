# Keelune V1 实施记录

基线：`Keelune_V1_SPEC.md`、`AGENT_HANDOFF.md`。以下只记录本轮重新核对的事实；旧版验收记录可作线索，不能自动证明 V1 通过。

## 2026-10-26：阶段 A 开始

- 已盘点：`vault_kdbx` 使用固定 `keepass-rs 0.17.0` 的仓库补丁，Rust Core 与存储边界可复用；Swift `NSWindow`、菜单、文件授权与安全输入可复用。Flutter 当前为大型 `StatefulWidget` + `MethodChannel`，没有 Riverpod/FRB；主窗口标题使用文件名，编辑后还要求第二次整库保存，与 V1 不符。先保留已验证的安全 Core 和原生能力，分切片替换 UI/桥接，不以旧界面作为设计约束。
- 新建库只设置自身 KDBX `HistoryMaxItems=10`、`HistoryMaxSize=6 MiB`。Rust 解码定向测试通过；`verify_new_vault.py` 通过四种合成凭据模式、KeePassXC XML 元数据核对、独立引擎重开与 48 个既有存储故障点。现有库元数据没有在此切片修改。
- `verify_unknown_preservation.py` 通过：合成的未知 XML/属性/注释、歧义字典与引用共 17 类保持拒写，原密文不变。这证明当前拒写策略的一个范围，不证明所有未知 KDBX 扩展均覆盖。
- `verify_preservation.py` 首次未到达往返比较：此机 KeePassXC 100 ms AES-KDF 校准连续八次高于 Core 的 1000 万轮限额。加上公开 KDF 轮数诊断后复跑，第七次正好 1000 万轮，被 Core 接纳；该次 7 种算法/密文配置的 KeePassXC 往返语义与附件字节检查通过。之前六次校准为约 1034 万–1111 万轮，说明准入具有硬件/负载敏感性，不能视为一般 KeePassXC 文件均兼容。需测量解锁成本与资源界限，再决定兼容准入；不得无依据提高生产上限。
- `verify_foundation.py` 的 workspace、各 Rust 功能测试矩阵通过至 `vault_native/copy-product`；随后独立 vendor Cargo 测试等待 crates.io 索引而中止。离线复跑该单项缺少锁定的 `clap_derive 4.6.7`。完整 Foundation、后续 Swift harness 与产品构建未通过本轮门槛。
- macOS 标题切片：Rust 从解锁后认证的 `DatabaseName` 返回有界库名，ABI v7 经 epoch 校验暴露给 Swift；原生窗口与 Flutter 顶栏显示库名，锁定后清除。原生 Swift harness 验证合成库名与旧 epoch 拒绝；`vault_kdbx` 72 项、`vault_native` 3 项、Flutter 全套 133 项通过，Flutter analyze 无问题。隔离 Release 构建与实际界面检查通过：合成库解锁后窗口标题和顶栏均为 `Synthetic vault`，系统交通灯与菜单仍可见。隔离应用已正常退出、注销并移入废纸篓。此结果仅覆盖标题，不代表 B 阶段 Toolbar、设置窗口和自适应布局完成。
- AES-KDF 准入切片：KeePassXC CLI 的最短导入校准目标为 100 ms，实测生成 1111 万轮样本；将 Core 有界上限从 1000 万提高到 2000 万轮。`preflight` 边界测试、固定 vendor 补丁核验及 KDBX 72 项测试通过。新的 2000 万轮合成库在本机 3 次 Release 解锁均为 0.19 秒、最大 RSS 约 6.75 MiB（原始报告 `target/v1-aes20m-resource-profile.json`）。KeePassXC 独立导入本次校准 10344828 轮，一次命中；七种 Rust 加密往返配置、独立客户端重开、结构比较与附件字节检查均通过（`target/v1-aes20m-preservation.json`）。此上限仍可能拒绝更快机器生成的库，且单机测量不证明跨设备的解锁延迟。
- 使用 `KEEPLUNE_CARGO_ARGS='--config config/cargo-china.toml' python3 scripts/verify_foundation.py` 完整通过：固定 vendor 补丁与其 17 项测试、Rust 各功能矩阵及 Clippy、Release Native、独立桥、Swift 静态/动态 ABI v7、原生文件/事务 harness 均完成，日志 `target/v1-aes20m-foundation-china.log`。默认 crates.io 源运行至 vendor 索引更新时等待，已中止该次运行并用仓库已有的可选镜像重跑；镜像参数没有提交为默认值。Foundation 是合成验证，不代替真实 GUI、跨设备性能和全部 V1 P0 验收。
- 历史双上限切片：对当前库原有 `HistoryMaxItems`/`HistoryMaxSize` 按条目独立应用，`-1` 为无限制、`0` 禁用，未知负值拒绝编辑；快照容量按 KDBX XML 语义计入 UTF-8 字段/标签/自定义数据/Auto-Type、解码附件字节及 128 字节其他元数据估值，不用压缩文件大小。编辑后从最旧历史修剪，只回收因此成为孤儿的附件，原有共享或未引用的池成员保留。字段编辑、附件变更、历史恢复及既有标题编辑路径已接入；定向重开、禁用/无限制、无效值回滚及共享附件测试通过。`verify_history_compatibility.py` 使用 KeePassXC 创建带两条历史的 KDBX 4.1 合成库，Rust 编辑并加密写候选，KeePassXC 重开：数量上限 1 保留最新旧版，容量上限 1 字节清空历史，当前附件和库内参数均通过验证；原始报告 `target/v1-history-interop.json`。这不覆盖所有客户端的特殊值解释或历史参数变更 UI。
- 历史修剪的临时大小数组与受影响附件引用集合已在编辑前预留预算。最后一次 `RUST_TEST_THREADS=1 cargo test -p vault_kdbx --features local-write --locked` 为 75 项通过，vendor 专项 18 项通过；新增跨客户端脚本在资源预留修正后复跑通过（`target/v1-history-interop-final.json`）。`KEEPLUNE_CARGO_ARGS='--config config/cargo-china.toml' python3 scripts/verify_foundation.py` 完整通过，日志 `target/v1-history-foundation-final2.log`。首次 Foundation 运行曾由新增标题编辑路径的 Clippy 嵌套条件警告中止，修正后全流程成功。合成验证不能代表真实用户库覆盖写资格。

## 2026-10-27：阶段 B 原生工具栏切片

- macOS 主窗口接入真正的 `NSToolbar`，提供侧边栏、搜索、新建条目与锁定动作；命令经既有 Native/Core 通道转到当前 Flutter 会话。搜索聚焦现有搜索框，未创建第二个搜索输入。文件菜单将 ⌘N 用于新建条目，⇧⌘N 用于新建密码库；无可编辑密码库时禁用条目动作。Flutter 可响应侧边栏显示切换，新建条目仍进入原有草稿确认流程。
- `fvm flutter analyze --no-pub` 无问题，Flutter 全套 134 项通过。隔离 Release 构建成功，真实 macOS 辅助功能树显示四个原生工具栏按钮及文件菜单；启动页尚未打开密码库，按钮按预期禁用。隔离应用已正常退出、注销并移入废纸篓。本次没有完成已解锁状态的工具栏点击截图验收；三/二/一栏自适应、独立设置窗口与顶栏重复动作仍待处理，阶段 B 未完成。

## 2026-10-27：阶段 B 自适应主窗口切片

- 主内容按实际可用宽度在 ≥1120 三栏、820–1119 两栏、<820 单栏之间切换。单栏提供分组、列表、详情的返回路径；已选条目在中等窗口缩放后保持详情可见。侧边栏宽度可在 180–360 logical px 间拖动，本轮尚未持久化。原生最小内容宽度由 900 降至 700，高度由 640 降至 600。macOS 的 Flutter 顶栏不再重复显示库名，窄窗把非核心操作收进菜单；原生标题栏仍显示 Rust 认证库名。
- `fvm flutter analyze --no-pub` 无问题，Flutter 全套 136 项通过，含三种宽度、拖动分隔线、单栏导航和中等宽度保持详情。隔离 Release 构建成功；真实 macOS 窗口用合成 KDBX 解锁，缩到约 700 logical px 后单栏列表与详情可切换，原生侧边栏按钮可切换到分组，原生新建条目动作进入目录写入授权。取消授权后没有编辑合成库。最终窗口截图确认原生标题仅显示 `Synthetic vault`，Flutter 顶栏不再重复库名；验证副本已正常退出、注销并移入废纸篓。
- 阶段 B 仍未完成：两栏和三栏真实窗口截图、文本缩放边界、独立设置窗口、侧边栏宽度记忆与更完整的工具栏/菜单统一动作尚待验证或实现。当前分组展示仍限制缩进深度，未达到任意合法层级展开要求。

## 2026-10-27：深层分组兼容与树形侧边栏

- Rust 分组投影增加 `has_children`，解除投影与分组路径搜索自身的 64 层截断；仍保留最多 100000 个分组的资源界限。认证 XML 的预模型深度预算从 64 提至 256；80 层合成 KDBX 的解密重开和父子链测试通过。原生 C header 已注明新增 JSON 字段及不变的状态码/epoch 合同，Swift 管理 harness 检查该字段。
- Flutter 侧边栏按真实父子链折叠/展开，分页后也依据 Core 的 `has_children` 显示展开入口。视觉缩进受可用宽度约束，完整名称和层级可通过 Tooltip/辅助功能读取；深层分组先选中再显示操作菜单，以免窄栏名称被挤掉。深于五层的 UI 测试通过。
- `verify_deep_groups.py` 使用开发专用、低成本 KDF 的 80 层合成 KDBX：Rust 正式读取路径通过，KeePassXC 独立导出后逐层名称核对通过。`verify_foundation.py`（中国镜像参数）完整通过，含原生/Swift harness；Flutter analyze 无问题、137 项测试通过，隔离 Release 构建成功。真实 macOS 界面打开该合成库，折叠/展开树并滚动至第 80 层选中；隔离应用正常退出、注销并移入废纸篓。未修改该合成库，也未接触真实用户库。
- 这仍不是“任意深度”无条件放行：认证 XML 保留 256 层预算，更深或超资源限额文件会拒绝；需要对合法极深文件、长名称、文本缩放和分页边界继续评估安全预算与交互。

## 后续任务与放行条件

### 2026-10-27：阶段 C 新条目一次保存切片

- 新建条目对话框的“保存”现在连续提交草稿并持久化当前 KDBX；只有原生保存确认完成才关闭。保存失败时保留已提交的条目和对话框，重试只执行保存，不重复创建；保存尚在进行时锁定会撤销迟到结果。取消新建仍不写盘。其他编辑与分组操作尚未切到这一流程。
- Flutter analyze 无问题，141 项测试通过，覆盖一次保存、失败重试、取消、在途保存及锁定。隔离 Release 构建成功；实际 macOS 界面打开合成库并新建 `V1 direct-save synthetic`，只点击对话框“保存”即返回三条目列表。随后用 KeePassXC CLI 独立重开磁盘文件，确认总条目数为 3、该标题恰好出现 1 次。隔离应用已正常退出、注销并移入废纸篓；正式应用与真实用户库未触碰。
- 这只验证新建条目的单次保存。字段编辑、附件与其他变更仍存在分离的整库保存步骤；阶段 C 的完整闭环、FRB/Riverpod 迁移及故障注入后的跨客户端保存恢复尚待完成。

1. **A：兼容性门槛**。构造更完整的 KeePassXC 4.1 合成库，覆盖深层分组、Protected 字段、当前和历史附件、TOTP、标签、回收站与未知扩展；读、改、加密写、XC 重开后按结构和字节逐项比较。AES-KDF 已扩大有界准入并通过本机样本，仍需跨设备资源界限；历史双限已实现并完成定向独立验证，继续覆盖其他特殊取值和参数变更。未知数据始终拒绝危险写入，并完成适用的故障恢复验证。
2. **B：macOS 宿主与 Shell**。已完成 Rust 认证库名到原生窗口、原生工具栏基本路由及三/二/一栏布局骨架；深层分组树经 80 层独立客户端和实际窗口验证。继续两栏/三栏真实截图与文本缩放验收、独立设置窗口、侧边栏宽度记忆、资源预算内更深分组与分页边界，以及工具栏/菜单动作统一。
3. **C：单条目闭环**。新建条目已实现一次保存及失败重试；继续扩展到字段编辑、附件和其他变更。引入 Riverpod 与类型化 FRB 边界，保持 Rust 为状态源；再完成 Protected、自定义字段、历史和搜索的 V1 验收。
4. **D–G**。按交接文件完成内容组织、备份/冲突、TOTP/生成器、全 P0 矩阵与真实 macOS 操作。每项只按实际独立证据标记通过。

当前 V1 状态：**未完成**。没有对正式应用或真实用户密码库进行操作。
