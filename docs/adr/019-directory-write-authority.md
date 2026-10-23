# ADR 019：独立目录写授权与发布撤销栅栏

日期：2026-10-21。状态：接受原生能力与实际 App Sandbox 合成授权验证；Rust 保存事务接线仍待完成。

## 权限与分层

临时文件、备份和恢复记录需要目录内的多个名字，单个只读文件 grant 不能隐式升级为这类权限。新增独立 WriteDirectoryCapability / DirectoryWriteBookmark，与 FileCapability 不可互换。书签只从显式 read-write 目录选择创建，不带 securityScopeAllowOnlyReadAccess；恢复使用 withSecurityScope + withoutUI，stale 和 scope 获取失败均拒绝，不回退无 scope 路径。

保存的 write-intent envelope 只隔离应用的读取/写入用途，不是 OS 权限证明或可验证凭证。真正范围由 macOS sandbox extension 和文件系统执行。实验验证了：原始只读书签不被 write-intent parser 接受；即使人为包装成写意图，系统仍拒绝写入。因此不能仅据解析成功或 start 返回 true 就宣称文件一定可写。未来保存还必须处理实际 PermissionDenied，保持 dirty/恢复状态。

URL/bookmark/NSFileCoordinator 留在 Native。DirectoryWriteAccess 不拥有数据库、dirty、保存成功或恢复选择的业务状态，没有接入主应用 target 或生产 Native 写入 API。本轮没有改变 ABI v5 或把权限对象降为 Rust 路径字符串。后续将把同步 lease 中有效的 borrowed directory FD 接到适配器；Domain/Application 继续只依赖 ports。

## Lease 与撤销

- 每 registry 最多 32 grants、4 个正在解析的书签、4 个在途目录访问，存储书签最多 1 MiB。不是多 registry/进程总预算。
- grant 登记时在 scope 内记住目录 dev/inode，实际协调 accessor 中再次以 O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC 打开目录，并校验 descriptor 与 named path 身份。替换成同名的其他目录、非目录、symlink/FIFO 拒绝。类型预检与 Foundation 内部访问之间的 namespace 竞态仍需审计。
- descriptor 仅在同步 accessor lease 有效，结束时关闭并使 lease 失效；保留 lease 对象不能继续操作。调用者不得保存/dup 借用 FD 或重入 registry。ADR 021 对可信同步桥开放同线程 lease check/publish 的窄化例外；禁止任意业务/跨线程重入。
- 批量 staging 使用 withDescriptor，不持 grant mutex；撤销标记 grant/lease 并 cancel coordinator，不等待批量 I/O。已开始的 staging 可能继续产生临时文件，因此 revoked 不等于“没有写过任何字节”。
- 最终短原子发布使用 publish：在 grant mutex 内验证 generation/operation，再执行 rename/link 一类短操作。撤销与此栅栏串行化；撤销先完成则不能开始后续发布，已进入发布的操作先结束，再轮到撤销。禁止将批量写入、sync、Core 回调或任意耗时任务放到该栅栏内。
- 发布已经发生时不能因随后撤销而假装回滚。撤销后的结果交付会失效，但未来事务必须依 intent/实际文件协调 CommitUncertain/恢复，不能把平台 revoked 当作已安全取消的保存，也不能据原生返回替代 Rust 最终 epoch/generation 校验。

当前 SDK NSFileCoordinator.h 的 cancel 合同明确它总是立即返回，已执行的 accessor 仍要自行检查取消；实现和竞争测试均按此合同处理。目录协调仍只约束配合 Foundation 的参与者，不证明所有 KeePassXC/CLI/敌意 writer 都服从；外部修改检测与保存版本仍由后续事务验证。

## 已执行验证

常规 Foundation 新增 Swift 6 warnings-as-errors 的 write_directory_smoke：真实相对 FD staging/link/rename、作用域配对、失效 lease、stale/denied 注入、解析/访问/登记限额、解析期间撤销、staging 暂停时撤销不等待且禁止后续发布、发布栅栏串行化、目录身份替换、symlink/FIFO、另一个进程持有目录协调期间的实际等待/取消。所有文件都在新建私有合成临时目录，异常消息不包含路径/字段。

另建 ad-hoc App Sandbox app，bundle 为 dev.keeplune.foundation.writegrant，只授予 user-selected read-write 与 app-scope bookmark entitlements，使用脚本新建且 marker SHA-256 固定的空合成目录。三个独立进程阶段均在获取 scope 前验证直接创建文件被系统拒绝：

1. 系统 NSOpenPanel 选择确切合成目录；创建独立 read-only/write bookmark；scoped coordinated probe 创建、同步、create-only 发布、清理成功，capability 撤销后拒绝。
2. 冷启动仅恢复只读 bookmark，读取 marker 成功，实际创建文件被 OS 拒绝。原始书签不能充当 write intent，伪造 envelope 也不能获得写权限。
3. 冷启动恢复明确申请的 write bookmark，coordinated probe 成功，随后撤销拒绝。全部探针已清理，marker 未变。

结果见 docs/f2-write-authority-evidence.json / target/mac-write-grant/evidence.json。仅对独立测试 helper 操作，没有操作用户 Keeplune 窗口或替换其 app。ad-hoc sandbox 不是 Developer ID、公证、Credential Provider、App Group/Keychain 或 F3 验收。

## 后续

把 authority 接到 Rust 文件事务与 Core save/dirty/uncertain/recovery 状态；验证外部内容冲突、锁定/授权撤销与发布临界点、合成条目修改经独立客户端重开，以及真实目录中的故障恢复。现有主应用继续只读，can_save=false；仅具备平台写权限不能放行格式或生产覆盖写入。目标保持 active。
