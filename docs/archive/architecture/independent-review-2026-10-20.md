# KeePass/KDBX 客户端独立架构评审

评审日期：2026-10-20（Asia/Shanghai）。范围：Foundation 技术选型与验证计划。依据为本次直接检索的官方文档、包注册表、仓库和指定版本源码；未继承前一会话的选型结论。本文的“建议”“门槛”均为架构判断；“已核实”不代表已在本项目运行通过。

**决策：有条件推荐 FRB 2.13.0 + Riverpod 3.x，但完整方案应为：独立 Rust Core + Flutter FRB 适配器 + 原生 Native ABI 适配器。主应用优先验证 FRB Native Assets 后端，原生扩展由原生构建系统单独链接 Core。** 该组合目前符合独立开发的投入与维护目标；没有证据证明它在所有维度都最优。

最先验证原生扩展冷启动与 KDBX 4.1 往返保存。这两项可能推翻底层设计；状态管理库通常可以局部替换。

## 1. 版本与维护证据

以下日期按注册表原始 UTC 日期列出。最新发布与最近 push 只是维护信号，不能替代正确性或安全审计。

| 候选 | 本次核实的版本/活动 | 对决策的影响 |
|---|---|---|
| FRB | pub.dev 稳定版 2.13.0，2026-08-23；另有 2.14.0-beta.2；GitHub 主线最近提交为 2026-10-18，含 Cargo 展开与 CI 修复 | 优先稳定版，锁定 Dart 包、Rust crate、codegen 的配套版本；不按 GitHub release 的 prerelease 布尔值判断 beta 稳定性 |
| Rinf | pub.dev 8.11.0，2026-10-07；主线 2026-10-10 有文档更新；首页明确招募有 API/构建系统决定权的新维护者 | 仍有活动，但接任风险明显；不作为长期公开产品默认基础 |
| flutter_riverpod | 3.4.3，2026-09-03；主线 2026-10-19 有 CI 更新；3.4.3 最低 Dart 3.12 | 可采用；须与锁定的 Flutter/Dart SDK 联合选版 |
| flutter_bloc | 9.1.1，2025-05-02；Bloc 单仓库 2026-09 仍有工具发布提交 | 稳定备选；包发布较久不能直接等同停止维护 |
| Signals | 7.1.0，2026-05-29；7.0 有 options、异步类型等破坏性变更 | 可作为 UI 响应式方案；须计入迁移与显式资源管理成本 |
| keepass（仓库 keepass-rs） | crates.io 0.17.0，2026-10-19；主线近期修改到期时间、合并与附件；README 仍称 4.1 写入 experimental | 首选进入兼容性验证，尚不批准正式写入能力 |
| kdbx-rs | crates.io 0.5.2，2024-10-08；实际仓库位于 GitLab tonyfinn/kdbx-rs | 可比较读写模型；本次未取得足够 4.1 写入及近期维护证据 |

证据：[FRB 发布说明](https://pub.dev/packages/flutter_rust_bridge/changelog)、[FRB commits](https://github.com/fzyzcjy/flutter_rust_bridge/commits/master/)、[Rinf 首页](https://github.com/cunarist/rinf)、[Rinf 注册表 API](https://pub.dev/api/packages/rinf)、[Riverpod 版本与 SDK 要求](https://pub.dev/packages/flutter_riverpod/versions)、[Bloc 注册表 API](https://pub.dev/api/packages/flutter_bloc)、[Signals 变更记录](https://pub.dev/packages/signals/changelog)、[keepass 注册表 API](https://crates.io/api/v1/crates/keepass)、[kdbx-rs 注册表 API](https://crates.io/api/v1/crates/kdbx-rs)。提交细节以检索时仓库 API 为准；标签列表的排列不能用于推断单仓库各子包的最新版。

## 2. Rust ↔ Flutter 桥接比较

Native Assets/Code Assets 是构建和打包机制，Dart FFI/C ABI 是调用边界，FRB 是绑定生成与运行时方案，三者不在同一个层面。FRB 已提供 Native Assets 后端，生成 hook 并通过 Rust 工具链适配包构建 Cargo 库。[FRB 官方集成文档](https://cjycode.com/flutter_rust_bridge/manual/integrate/native-assets)

| 维度 | FRB 2.13 | Rinf 8.x | 自有 C ABI + Dart FFI/ffigen |
|---|---|---|---|
| 交互模型 | 强类型调用、Future、Stream；适合命令/查询加事件订阅 | 类型化双向信号；适合消息驱动核心 | 自定函数、句柄、异步完成和事件协议 |
| 异步 | 普通 Rust fn 可经线程池非阻塞返回 Dart Future；async fn 经异步运行时 | 信号收发自然异步；请求与响应关联、超时由应用协议定义 | FFI 调用本身同步；需快速 submit + worker + callback/port，或专用 isolate |
| Streams | StreamSink 生成 Dart Stream；应用仍须定义退订、背压和补快照 | 每类 Rust signal 有 Dart stream；需自行定义订阅会话与重放语义 | 自建 subscribe/unsubscribe/drain；控制强、代码最多 |
| Rust 对象生命周期 | opaque 封装和引用计数；dispose 降低引用计数，其他引用/在途调用可继续存活 | 以数据消息为中心；核心内部用 ID 注册会话，不自动提供同等对象代理模型 | 自有带 generation 的 handle registry；明确释放、并发引用和失效检查 |
| 错误 | Result/custom error 可转换 Dart 异常；panic unwind 可转换，abort 无法恢复 | 建议 Result 消息，带 request_id/error_code | 状态码 + 结构化错误；任何 unwind 不得越过 C 边界 |
| 平台 | 覆盖目标五平台；现有生成器和构建后端减少接线量 | 仓库声明目标平台有测试支持；仍须本项目验证 | 各平台构建/符号/签名/JNI 接线由项目承担 |
| 原生扩展 | FRB 不是独立 Swift/Kotlin 的公共绑定合同；加薄 Native ABI | 信号 runtime 同样不是扩展公共 ABI；加适配器 | 原生侧直接复用公共 C ABI；Android 通常再包一层 JNI |
| 性能 | 类型转换和调用调度有成本；支持二进制等优化，不能推定所有 DTO 零拷贝 | 信号编码与队列成本；不能据宣传推定无复制/比 FRB 快 | 可精确控制布局与复制；不保证端到端更快 |
| 维护 | codegen、codec、SDK 适配依赖；可将使用面限制在 adapter | 当前接任维护风险 + 自建请求协议成本 | 外部框架依赖少，但内存、线程、ABI 和打包责任集中在独立开发者 |
| 本项目判断 | **主应用默认** | 暂不选 | **原生扩展必需的窄边界；主应用后备** |

能力依据：[FRB 并发语义](https://cjycode.com/flutter_rust_bridge/guides/concurrency/overview)、[StreamSink](https://cjycode.com/flutter_rust_bridge/guides/types/translatable/stream)、[Result 与 panic](https://cjycode.com/flutter_rust_bridge/guides/types/translatable/return)、[opaque 所有权](https://cjycode.com/flutter_rust_bridge/guides/types/arbitrary/rust-auto-opaque/ownership)、[dispose](https://cjycode.com/flutter_rust_bridge/guides/types/arbitrary/rust-auto-opaque/dispose)。Rinf 的信号和平台声明见其 [README](https://github.com/cunarist/rinf)，8.0 从 Protobuf 改为 Serde，见 [changelog](https://github.com/cunarist/rinf/blob/main/CHANGELOG.md)。它的 signal 与 Dart Signals 状态管理库没有依赖关系。

手写 FFI 可以使用 `NativeCallable.listener` 接收来自任意原生线程的通知，但通知异步投递、仅支持 void 返回，内存必须活到回调完成；关闭后再调用会发生未定义行为。这意味着 unsubscribe 必须先获得原生停止回调的确认，再释放回调资源。[Dart 官方合同](https://api.dart.dev/dart-ffi/NativeCallable/NativeCallable.listener.html)

构建默认：锁定 SDK 和 FRB 2.13.0，先用其 Native Assets 后端。Flutter 官方从 3.38 起推荐 package_ffi/build hooks；Dart build hooks 从 3.10 提供。Rust 的 target、交叉编译器与工具链仍需配置；这些机制也不会自动创建 Credential Provider target、entitlements 或签名。Cargokit 保留为构建后端备选，**仅切换构建后端无需重写桥接 API**。[Flutter FFI](https://docs.flutter.dev/platform-integration/bind-native-code)、[Dart hooks](https://dart.dev/tools/hooks)、[FRB 迁移说明](https://cjycode.com/flutter_rust_bridge/manual/integrate/migrate-cargokit-to-native-assets)

切换条件：若目标平台 release 构建存在可重复且无法在限定修复周期解决的问题，先切构建后端；若 FRB 无法安全完成多 Engine 初始化、取消/退订或版本升级，且自有 C ABI 对照切片通过相同验收，则 Flutter 改接该 ABI。性能切换仅依据真实 DTO/批量查询基准：桥接和解码已成为交互预算的主要瓶颈，且批量化仍无法解决。Rinf 仅在维护接任落实、版本兼容通过且团队愿意承担消息协议时重新考虑。

## 3. Flutter 状态方案比较

Rust 持有 Vault 会话、解密模型、业务校验、dirty 状态和持久化版本。Flutter 允许持有受限只读投影及尚未提交的编辑草稿；选中项、导航、布局、加载和表单提示属于 UI 状态。密码显示、编辑和主密码输入不可避免会短暂进入 UI 内存，因此“Rust 单一状态源”不等于“Dart 永不出现秘密”。

| 维度 | Riverpod 3 | Cubit / Bloc | Dart Signals 7 |
|---|---|---|---|
| 最合适职责 | 注入 CoreClient、查询投影、页面派生状态 | Cubit 封装页面动作/投影；Bloc 显式组织复杂 UI 事件流 | 细粒度可观察 UI 值、computed 和局部交互 |
| 对当前架构的复杂度 | 中低；避免重复建 Dart 业务仓库 | Cubit 中低；全量 Bloc 会增加与 Rust 命令对应的事件/状态样板 | 局部低；全应用依赖注入、作用域、异步资源治理需另设计 |
| 生命周期 | scope/container、autoDispose、onDispose；默认行为需显式处理 | Provider 创建与关闭，订阅自行取消；异步完成须检查是否关闭 | dispose/effect cleanup；依赖自动追踪，需要明确所有者 |
| 异步竞争 | 用 epoch/query token 过滤旧响应，不能只依靠 Provider 重建 | Bloc transformer 可 sequential/restartable；取消 handler 不等于取消 Rust 任务；Cubit 自行治理 | effect 链不能承担业务执行顺序；需显式任务取消与版本过滤 |
| 可测试性 | 独立 container + overrides 注入 fake CoreClient | 纯 Dart Cubit/Bloc + bloc_test 检查状态序列 | 纯 Dart 值和 computed 易测；副作用/销毁需额外覆盖 |
| 多窗口 | 每 Engine 独立 container；不会同步 Rust 会话 | 每 Engine 独立实例；不会自动跨窗口广播 | 每 isolate 的 signal 图独立；同样没有跨 Engine 同步 |
| 本项目判断 | **默认，限 UI 和依赖注入** | **Cubit 为首要备选**；复杂交互再用 Bloc | 合理备选；Foundation 不默认叠加第二套状态库 |

依据：[Riverpod 测试与 overrides](https://riverpod.dev/docs/how_to/testing)、[生命周期](https://riverpod.dev/docs/concepts2/auto_dispose)、[Bloc/Cubit](https://bloclibrary.dev/bloc-concepts/)、[BlocProvider](https://bloclibrary.dev/flutter-bloc-concepts/)、[事件 transformer](https://pub.dev/packages/bloc_concurrency)、[Signals effect cleanup](https://pub.dev/documentation/signals/latest/signals/effect.html)、[Signals 7 迁移](https://pub.dev/packages/signals/changelog)。复杂度排序与本项目适配性是评审判断，不是库作者结论。

Riverpod 默认配置建议：

- Foundation 先用手写 Provider，减少第二套生成链；以后可单独评估 codegen。
- 启动时创建一个应用级 CoreClient，并主动维持控制事件订阅；不要让安全相关事件仅由页面 watch 驱动。keepAlive 只控制销毁，不能当作“永不暂停监听”的保证。
- 全局关闭自动重试；只对幂等查询显式配置重试。解锁、授权提示和写入通过动作接口调用，不放在可重算的 Provider build 中。
- 锁定时清除所有窗口的投影、已显露字段和草稿，移除 AsyncValue 旧 data；不能保留上一次成功数据显示在 loading/error 视图。
- 使用不可变 DTO，比较包含 revision/epoch，避免 Riverpod 3 的 `==` 过滤吞掉有语义的新状态。
- 禁用业务 DTO/秘密的离线持久化、状态回放及 Observer 内容记录；非敏感偏好单独保存。

这些要求来自 Riverpod 3 的默认自动重试、不可见监听暂停、相等比较和 disposed Ref 检查变化；离线持久化与 mutations 仍标记 experimental。[迁移指南](https://riverpod.dev/docs/3.0_migration)、[新特性](https://riverpod.dev/docs/whats_new)

切换默认值：若一个真实页面切片中，Riverpod 的暂停/作用域/销毁治理持续比显式 Cubit 更复杂，且 Cubit 在同一场景通过验收，可在大规模 UI 开发前改用 Cubit。Signals 只有在实际 UI 派生依赖明显受益且资源所有者规范成熟时替代；不凭计数器样板代码多少决策。三者均不解决跨进程一致性。

## 4. 原生扩展与多窗口的会话模型

**共享 Core 表示共享业务实现，每个进程有自己的 Engine/runtime/会话和密钥驻留。** Apple 扩展与 containing app 是不同执行上下文，不能使用对方容器中的任意数据；App Group 用于共享文件，Keychain 访问组用于规定可读取的密钥项，具体 entitlement 和平台差异需要签名实测。[Apple 扩展共享与并发访问](https://developer.apple.com/library/archive/documentation/General/Conceptual/ExtensibilityPG/ExtensionScenarios.html)、[Keychain sharing](https://developer.apple.com/documentation/security/sharing-access-to-keychain-items-among-a-collection-of-apps)

默认设计：

1. 主应用启动一个进程内 CoreHost，多个 Flutter Engine 连接同一逻辑 host。每个 Engine 持有自己的 client/subscription ID；Rust 对同一 vault 串行修改。原生宿主通过受控连接 token 或宿主路由绑定同一 CoreHost，禁止第二个 Engine 默认 new 出另一个可写会话。
2. 原生 Credential Provider 独立链接 `core_native` 的扩展安全静态产物/XCFramework。它不依赖 Flutter、Dart、FRB 初始化或主应用进程运行。Swift 原生界面直接调用 Native ABI；Android AutofillService/未来 Credential Provider 通过 Kotlin/JNI 调同一 Core application API。
3. 扩展默认只读短会话。取得有效文件能力后读取加密 KDBX，按用户授权从 Keychain/Keystore 取得快速解锁材料，独立解锁、检索并仅返回选定凭据；完成、取消或超时即撤销会话并释放可控秘密缓冲区。
4. 系统无 UI 请求遇到需生物识别、无授权或锁定时，返回需要交互/无法提供；不能假定后台可弹出生物识别窗口。Apple 的 Credential Provider 支持交互及无交互入口，须遵守各入口要求。[Apple API](https://developer.apple.com/documentation/authenticationservices/ascredentialproviderviewcontroller)
5. Identity Store 仅写入用户允许的身份元数据；Apple 明确该 store 不存密码，但用户名仍敏感。[Apple shared store](https://developer.apple.com/documentation/authenticationservices/ascredentialidentitystore/shared)
6. 外部文件的 bookmark/URI 不等于扩展已获得访问权。默认优先验证 app 管理的 App Group 内加密数据库；外部文件需验证扩展自身权限。若采用共享加密快照，必须记录源版本和更新时机，写入/撤销后使旧快照失效。不可静默把过期快照当成最新数据库。

跨进程写入默认仅主应用允许，扩展不写。保存时在 provider 的协调区域内读取当前版本、核对 expected version、提交加密新文件；版本改变即 Conflict。POSIX 锁只能协调遵守同一协议的参与者，原子 rename 只解决替换可见性，二者都不等于与其他 KeePass 客户端自动无冲突。保存前重读版本、备份和冲突处理仍是必要边界。

安全锁定分两层：主进程 lock 使同进程所有 client 的 epoch 失效；“锁定整个产品并阻止扩展快速解锁”需要跨进程撤销策略。建议共享持久化的锁定 generation，扩展在取材料和返回凭据前重查；实时通知只作为提示。若要求在任意竞态下全局撤销与返回严格线性化，必须增加短时跨进程协调/平台授权操作，普通文件标志和二次检查不足以证明这一性质。此项须写入 ADR 和 PoC。

主进程里的 Rust 全局变量也不能自动证明跨 Engine 共享：如果宿主和 Dart 分别静态/动态链接两份 Core，可能出现两份注册表。推荐进程内只有一个承载状态的 native image：Flutter 和原生宿主入口进入同一 CoreHost；扩展进程单独链接另一份是预期行为。通过 host_id/session_id 和加载产物清单验证，不能只看类型名称相同。

Android 官方 AutofillService 要求原生服务、manifest 权限和相应回调，其组件生命周期应独立于 Flutter 页面；系统 Credential Manager provider 的覆盖范围和最低版本另做平台 ADR。[Android Autofill 服务](https://developer.android.com/identity/autofill/autofill-services)

## 5. 类型、存储、异步与依赖方向

建议把独立 Rust application API 当作稳定语义边界，FRB/C ABI 是两种薄传输适配。不要让 FRB 宏、StreamSink、Dart 类型或 Flutter 插件进入 domain/application；不要把第三方 KDBX 类型直接暴露给 UI。

| 边界 | 建议合同 |
|---|---|
| 标识 | VaultId、EntryId、ClientId、SessionHandle；稳定 ID 与会话句柄分开；带 generation 的句柄不可跨进程重用 |
| 查询 | 分页 EntrySummary、单项 EntryDetail；密码/OTP seed/附件内容不进入列表投影；搜索索引和完整数据库保留在 Rust |
| 秘密 | 按需 reveal、copy、autofill；优先由 Rust→原生剪贴板/系统填充执行，减少经过 Dart 的次数。主密码/编辑输入应短时缓冲，禁止 Debug/Serialize 泄漏；无法承诺 Dart/Swift String 可可靠清零 |
| 命令 | request_id、session_epoch、expected_revision；保存等非幂等动作有去重/明确重试语义。编辑草稿经命令提交后由 Rust 重新校验 |
| 事件 | client/subscription_id、session_epoch、revision、sequence、event kind；事件仅携带需要的投影或失效标识，不携带完整数据库/秘密 |
| 错误 | 稳定枚举码，如 Locked、InvalidCredentials、PermissionDenied、Conflict、UnsupportedFormat、Cancelled、Internal；传输层映射一致，底层路径和诊断信息脱敏 |
| 序列化 | UUID、UTC 时间单位、枚举扩展、缺省值、u64 到 Dart 映射明确；C ABI 使用固定宽度类型、长度和 UTF-8 字节，禁用 Rust enum/Vec/String 内存布局作为合同 |

事件协议默认采用“订阅时原子建立 cursor 并取得快照，随后发送增量”。若先查快照再独立订阅，中间会漏变更。Rust 队列有界，允许合并普通 invalidation；发生溢出则要求 resync。lock/revoke 为控制事件，UI 立即失效本地缓存；即使 UI 漏通知，后续 Core 调用仍必须拒绝旧 epoch。恢复窗口时先核实 epoch 再渲染，旧搜索响应按 query token + epoch + revision 丢弃。

Native ABI 建议只暴露少量版本化操作：`abi_version`、`host_create/destroy`、`session_open/lock/close`、`query`、`submit/cancel`、`subscribe/unsubscribe`、`buffer_free`。入口可以是类型化 C structs 或带版本的紧凑消息，PoC 决定；别为每个实体生成庞大公共 C API。缓冲区由分配方释放，传入内存是否复制、回调线程、取消确认、在途任务结束和销毁顺序均形成书面合同。销毁先撤销授权，再等在途任务/回调完成；finalizer 是补救，不能承担安全锁定。

ABI 使用 `extern "C"`、显式状态码、边界 panic containment；catch_unwind 无法处理 abort/OOM/UB，也不能保证 panic 后的业务对象安全继续使用，内部失败后应使相关会话失效。原生 Swift/Kotlin 桥接不能传一个 bool“生物识别成功”就构成安全保护；快速解锁须实际依赖 OS 保护的材料，Rust 仍执行会话/策略检查。

StorageProvider 定义在 Rust application ports，默认至少具备：`read_snapshot(locator)` → 加密字节/流 + opaque version；`commit(locator, encrypted_data, expected_version)` → 新 version；`capabilities` → 条件提交、原子替换、watch 等能力。watch 是失效提示，不是唯一真实来源。第一版 LocalProvider 负责备份、同目录临时文件、刷盘/协调替换和冲突检查；故障后保留可恢复旧文件。

平台层负责 sandbox bookmark、Android content URI、文件协调、系统安全存储等能力；Rust 负责何时读、写、冲突和重试。普通本地路径由 Rust IO adapter 执行；平台限定资源通过 native adapter 提供文件描述符/能力句柄或窄 host API。不得统一强转为路径，也不得把整个数据库读取保存放回 Dart。未来 WebDAV/S3 等实现相同 ports，明确各 provider 的 CAS/事务保证，不能假定 rename 普遍存在。

异步默认采用一个受控 Tokio runtime/进程（由 CoreHost 所有）。Vault actor 序列化变更，密钥派生和同步 KDBX 解析/加密放到有并发上限的 blocking executor；不要阻塞 Tokio 工作线程或 UI 线程，不要锁住 Vault 等生物识别/文件选择。FRB 的执行器只负责适配，Core 内部逻辑显式投递到自身 host，避免环境依赖某个全局 Tokio context 或重复创建 runtime。

取消是 Core 协议的一部分：释放 Flutter Future/退订/Bloc restartable 不代表原生工作终止。KDF 等不可抢占工作允许完成后丢弃结果并清理；lock 优先撤销 epoch，阻止在途结果再次发布。未完成保存的 dirty 变更如何保留需明确：推荐编辑提交有明确持久化状态，自动锁定前按策略尝试加密保存；失败则保留待恢复的加密材料或按已说明的产品策略处理，不能悄悄丢失数据，也不能为等待磁盘无限延迟撤销访问。

## 6. 分层依赖图与目录

下图箭头表示编译依赖/接口使用；平台 ports 由宿主装配注入，实现可在运行时被 Core 回调。扩展和主应用共享源码与 API，分别拥有会话。

```mermaid
flowchart TD
  UI[Flutter UI / per-window Riverpod] --> CLIENT[Dart CoreClient interface]
  CLIENT --> FRBD[FRB Dart adapter]
  FRBD --> FRBR[Rust FRB adapter]
  EXT[Swift Credential Provider / Kotlin Autofill] --> ABI[Native C ABI / JNI adapter]
  HOST[Native app host] --> ABI
  FRBR --> APP[Rust application / CoreHost / Vault actor]
  ABI --> APP
  APP --> DOMAIN[Rust domain / sessions / policies]
  APP --> PORTS[Storage / Codec / Platform ports]
  KDBX[KDBX adapter] --> PORTS
  KDBX --> LIB[Third-party KDBX library]
  LOCAL[Local Storage adapter] --> PORTS
  PLATFORM[Swift / Kotlin capability adapter] --> PORTS
  PLATFORM --> OS[Keychain / Keystore / sandbox / file coordination]
  UI --> PC[Platform UI client]
  PC --> HOST
```

```text
apps/flutter_app/lib/
  app/                       # 启动、window/client 装配
  features/                  # UI、表单草稿、展示控制器
  state/                     # Riverpod scopes/selectors
packages/core_client/lib/
  core_client.dart           # transport-independent Dart interface
  models/                    # public projection contract
  src/frb/                   # generated bindings + mapping
packages/platform_client/    # 仅 UI/宿主平台交互
crates/
  vault_domain/              # 业务实体、策略、错误
  vault_application/         # CoreHost、用例、actor、ports、DTO
  vault_kdbx/                # Codec port 实现和兼容性封装
  vault_storage/             # LocalProvider，未来 provider
  vault_platform/            # 平台能力接口适配
  vault_frb/                 # FRB entrypoints，非扩展依赖
  vault_native/              # C ABI + header，扩展入口
platform/
  apple/host/                # Swift capabilities、装配
  apple/credential_provider/ # 独立 target
  android/host/              # Kotlin/JNI + AutofillService
docs/adr/
foundation/fixtures/         # 合成数据库，禁止真实凭据
foundation/harness/          # 原生无 Flutter harness、故障注入
```

这是逻辑边界建议；初期小团队可以合并 workspace 内部分 crate，但保持依赖方向和适配器隔离。主应用链接图必须审查状态是否只在一个 image 中；目录拆分本身不能保证这一点。

## 7. KDBX 库：架构核实

| 候选 | 已核实 | 未得到保证 | 处理 |
|---|---|---|---|
| sseemayer/keepass-rs，crate `keepass` | README 明确 experimental KDBX4.1 writing；v0.17.0 有 `save_kdbx4` feature 和 4.1 字段 round-trip 测试；写出函数检查 `DatabaseVersion::KDB4(1)` | KeePass/KeePassXC 独立互操作、所有未知字段无损、任意插件自定义数据、内存秘密全覆盖、外部审计 | 首选隔离于 Codec adapter；锁版后用独立客户端验证 |
| tonyfinn/kdbx-rs，crate `kdbx-rs` | 文档有 read/from_reader/write API，0.5.2 | 本次未证实完整 4.1 元数据往返及近期发布维护 | 备选研究，不能标注已通过 4.1 |
| 其他同名 fork/新库 | 名称相近不等于同一实现；例如 docs.rs 上 `keepass-rs` 与 `keepass` 是不同 crate 名 | 仅凭 README 声明不能推定能力/安全 | 必须以 crate→repository→release 源码对应关系重新审查 |

源码证据：[v0.17.0 写入实现](https://github.com/sseemayer/keepass-rs/blob/v0.17.0/src/format/kdbx4/dump.rs)、[4.1 测试](https://github.com/sseemayer/keepass-rs/blob/v0.17.0/tests/kdbx41_features.rs)、[feature](https://github.com/sseemayer/keepass-rs/blob/v0.17.0/Cargo.toml)、[kdbx-rs 文档](https://docs.rs/kdbx-rs/0.5.2/kdbx_rs/)。本次仅阅读测试，未执行。

4.1 必须覆盖组标签、QualityCheck、PreviousParentGroup、自定义图标名称与修改/删除时间、自定义数据修改时间；此外还要保留历史、附件及引用、protected 字段和删除记录。[KeePass 4.1 官方说明](https://keepass.info/help/kb/kdbx_4.1.html)

默认允许读取明确支持的旧格式，但正式写入先聚焦验证过的 4.1。若打开 3.1/4.0 后保存涉及升级，须显式说明并备份；不能把写入实现只接受 4.1 当作透明保持原格式。对不支持/未知且无法保真的内容，拒绝覆盖原文件或进入只读，另存导出需明确说明；不可静默丢字段。

若 4.1 验收失败，优先修复/上游贡献并锁定补丁版本；仍无法保证数据保真时阻止可写产品发布。更换桥接、状态库或自行重写密码算法均不能解决格式正确性。

## 8. 必须记录的 ADR

| ADR | 推荐默认值 | 需要留档的替代/触发条件 |
|---|---|---|
| 001 Core 与两种适配入口 | 共享 Rust application；FRB 主应用、C ABI 原生扩展 | 全应用统一 C ABI 的维护收益及迁移门槛 |
| 002 构建和版本 | FRB 2.13.0；Native Assets；锁 SDK、Rust、codegen/包及依赖锁文件 | Cargokit 回退；签名/架构/发布产物矩阵 |
| 003 UI 状态 | Riverpod 3，关闭默认重试；CoreClient 接口隔离 | Cubit/Signals 同场景比较与切换记录 |
| 004 会话与多窗口 | 每进程一个 CoreHost；每窗口 client；扩展独立只读短会话 | Engine 宿主方式、重复链接、跨进程 broker 的引入条件 |
| 005 锁定和秘密 | epoch 撤销、短时 reveal、原生直接 copy/fill、显式 close | 全局锁/快速解锁撤销、dirty 保存、内存清理可保证范围 |
| 006 ABI/事件合同 | 版本化、带 generation 句柄、有界队列、快照 cursor | callback 与 polling；订阅终止确认与兼容政策 |
| 007 StorageProvider | encrypted snapshots + expected version commit | 外部 URI/bookmark、共享快照、CAS 能力与冲突恢复 |
| 008 async | CoreHost runtime、Vault actor、bounded blocking | 扩展时限、KDF 内存预算、取消不可抢占部分 |
| 009 KDBX | Codec adapter；keepass 锁版候选、4.1 独立互操作关卡 | 升级旧格式、未知字段、支持算法和 fork 策略 |
| 010 平台能力 | 原生安全存储/生物识别/授权；Core 执行业务策略 | OS 最低版本、entitlements、扩展资源预算与数据位置 |

## 9. 最小 Foundation PoC：建议 8–10 个工程日时间盒

此处是待执行计划，无完整产品开发。时间盒用于控制研究投入，不代表已确认平台审批、签名或兼容性问题可在该时间内解决。

| 切片 / 顺序 | 最小工作 | 必须提供的验收证据 |
|---|---|---|
| A：第 1–2 日，无 Flutter 原生核心 | Core application、内存 StorageProvider、Native ABI；Swift 命令行/原生 harness；受控锁定/查询 | 无 Dart/Flutter/FRB 依赖也能创建、解锁、查询、锁定；错误凭据、失效句柄及 close 后查询有稳定错误；构建链接图证明 |
| B：第 2–3 日，扩展冷启动 | 实际签名的 Apple Credential Provider target，最少原生界面，App Group/Keychain/文件授权 | 杀死主应用、无 Flutter Engine 后仍能取选定凭据；拒绝授权、取消、生物识别需交互、文件权限缺失均有预期结果；保存日志/录屏及资源测量 |
| C：第 3–4 日，KDBX 保真 | 锁定 keepass 候选；合成 4.1 数据集；KeePass/KeePassXC 独立往返 | 每项语义比对无丢失，含 4.1 特性、历史、附件、自定义数据、protected 字段；篡改文件拒绝；读取成功不算写入通过 |
| D：第 4–6 日，FRB + Riverpod 页面 | 解锁、分页查询、搜索、编辑一项、保存、锁定；同一个查询接自有 C ABI 做小对照 | 使用相同 CoreClient 合同和业务用例；无全量解密 DB DTO；FRB/ABI 得到相同错误与数据语义；重建页面不会重执行解锁或保存 |
| E：第 6–7 日，多 Engine/事件 | 两个真实 Flutter Engine/window，关闭重开、隐藏恢复、乱序/丢事件注入 | 两窗口 host_id 相同、client_id 不同；写入同步、锁定同步；旧 epoch 响应不再进入 UI；同进程只有一个状态宿主；漏事件后可恢复快照 |
| F：第 7–8 日，保存与生命周期故障 | 外部修改、并发提交、退订、销毁时在途任务、写入中断 | expected version 冲突不覆盖；中断后至少一个可恢复有效旧/新文件；重复 close/cancel 按合同处理，无 UAF、迟到回调或悬挂订阅 |
| G：第 8–10 日，打包与决策 | macOS release/签名；其余四平台最小构建与原生调用 smoke；总结 ADR | macOS arm64/x86_64 产物或明确首发架构决策；iOS device/simulator、Android arm64、Windows x64、Linux x64 可构建并调用最小用例；未执行项明确标红，不能写成全平台通过 |

性能和资源门槛应先指定基准机器、数据规模、KDF 参数、OS/SDK 与 release 模式，再记录 p50/p95、峰值 RSS 和重复次数。建议初始产品目标如下，均为待验证预算：

- 10,000 条合成条目、每页 100 条，已解锁查询从提交到投影可用 p95 ≤100 ms；桥接+解码 p95 ≤10 ms，分离 Core 计算时间记录。
- KDF 运行时仍能滚动和响应取消；60 Hz 下 UI frame p95 ≤16.7 ms，p99 与慢帧单列，不能用平均帧率掩盖阻塞。
- 双窗口普通变更和锁定通知在正常前台条件下 p95 ≤100 ms；Core 锁定 epoch 确认后，旧会话操作成功次数必须为 0。UI 挂起期间由 Core 强制拒绝，恢复时先遮盖旧内容。
- 1,000 次会话开关/订阅退订后，Core 句柄、任务、订阅计数回基线；RSS 热身后无随次数持续增长趋势。最终 RSS 数值不能单独证明无泄漏。
- ABI 取消与退订压力覆盖“回调正在执行/已排队/尚未开始”三种时序；用内存诊断工具验证，不能只检查没有崩溃。
- 扩展冷启动建议先以选定设备上 p95 ≤2 秒为体验目标；记录 KDF、文件 IO、Keychain 等分项及峰值内存。该数值不是 OS 官方上限。若原数据库 KDF 参数超出扩展预算，不静默降级 KDF：评估 OS 保护的派生解锁材料或经用户选择的加密索引，并单独做威胁模型 ADR。
- 兼容性硬门槛：经独立客户端读取和再次保存后，支持字段的语义差异为 0；加密随机盐/密文变化不算差异。未知内容无法保真时禁止覆盖。

Go：A/B/C/E/F 的正确性硬门槛全部通过，macOS release 可发布链路成立；性能问题有可重复测量和明确解决路径。移动端/其他桌面 smoke 未通过则仅允许记录为尚未验证平台，不允许宣称跨平台 Foundation 完成。No-go：扩展需要 Flutter 才能解锁、锁后旧响应重现秘密、4.1 静默丢数据、重复 Core 状态或回调释放后仍可调用。

## 10. 尚未验证的风险与结论边界

1. 本次没有运行 PoC、编译目标应用、执行库测试或安全审计；所有性能预算和平台打包结论均待实测。
2. Apple 文档存在归档与现行 API 两种来源。App Group、Keychain accessibility、biometric policy、外部文件授权及 macOS/iOS 差异必须在实际签名扩展中验证；桌面 harness 不足以替代。
3. FRB 的 Native Assets 支持已核实存在；本项目的多 Engine、符号可见性、单 image 状态归属、宿主入口、Android 页面大小与 ABI、Apple 签名尚未验证。
4. keepass 最新版本发布很近，源码含 4.1 测试是正面信号，README 的 experimental 和近期保存/合并修复也说明不能直接批准产品写入。新鲜版本不等于经过长期使用验证。
5. 本次没有确认 kdbx-rs 完整 4.1 写入，也没有把其他同名 crate 逐一审计。备用库尚未具备可直接替换的证据。
6. 明文驻留、第三方库内部复制、崩溃转储、日志、剪贴板、UI 文本控制器和系统填充生命周期需要专门安全评审。Rust/opaque/zeroize 任一单项都不构成“秘密已彻底清零”的证明。
7. 事件推送和跨进程撤销都有竞态；严格全局锁语义须明确线性化点，不能把 UI 清空视为 Core 已撤销，也不能把持久化 generation 视为跨进程原子操作。
8. 后续云存储需要单独定义同步和合并算法，StorageProvider 可扩展只保证接入点；它不自动解决离线分叉、冲突与多设备加密密钥管理。

**可交给开发方的默认决策：先以 FRB 2.13.0 / Native Assets + Riverpod 3.x 搭最小切片；从第一天保持 Core 独立和 Native ABI 可用；扩展、4.1 保真、锁定与多 Engine 是 Foundation 的必过关卡。先通过这些关卡，再扩大产品开发。**
