# 私有日志文件适配与 macOS namespace

2026-11-02，F-04b 的文件系统能力切片，日志只含非秘密元数据，不涉及原 KDBX 覆盖。

`vault_storage::quick_unlock::FileEnrollmentJournal` 使用当次借用目录 FD 与既有 NamespaceFence；目录须为当前用户的 0700 私有目录，记录与锁文件须为 0600、单链接常规文件。拒绝软硬链接、未知名称、不安全权限、损坏/超长记录与身份冲突；扫描有数量与字节上限，不静默移除未知文件。

按随机 record 定位最终日志；候选名携带完整非秘密 intent，因此候选写到一半仍可重建清理责任。完整候选必须与文件名身份匹配。已有最终记录优先：最终 Committed 与同 intent 残留 staging 共存时，不得降级为待清理；候选 Committed 不能替代仍为 Intent 的最终记录。Retired 清理精确候选/最终条目并同步目录，避免墓碑无限累积。

创建使用原子 NOREPLACE，更新/退休使用原子交换保留旧字节；门外核对 displaced 内容/inode，异常保留可检测竞争证据。syscall success latch 区分“namespace 已变更、租约尾检失败”，不能因此回报未发布。写、回读、hash、sync 在 Core 门外，仅 sealed namespace 操作进入 Core gate。

rustix 1.1.5 没有 macOS 原子选项，不能假装支持或使用覆盖回退。Storage 保持 `forbid(unsafe_code)`，新增窄 EnrollmentAtomicNamespace port；Native 的 MacEnrollmentNamespace 使用栈内路径校验及单次 `renameatx_np(RENAME_EXCL/RENAME_SWAP)`。实际 mac 接线必须调用 with_namespace；没有平台实现的默认构造如实拒绝。

验证范围：

- macOS 实际临时目录五组测试通过：Intent/Committed/Retired、namespace 后回执错误与重试、EXCL 不覆盖/交换保留、冷读优先级与 foreign 身份、未知文件/软硬链接/权限/损坏/超长拒绝且字节/inode 不变。
- 其中一组父测试实际启动三个子进程，分别在 durable Intent、stage 同步后 namespace 前、Committed 交换后 `process::exit(0)` 绕过 Drop；父进程用新 FD 读取并恢复。Pending 只清理，Committed 只提供元数据，旧 stage 不引发合法记录删除。
- 一个 ignored 子测试仅由父测试以 exact/ignored 方式启动；父测试核对实际文件数量、phase、完整 intent 与字节，不能因子用例未运行而误过。
- Linux 专用八组文件测试源码保留，当前 mac 运行未执行，不计为已通过；mac 实际路径由上述 Native port 测试验证。Storage 默认 unsupported 构造的拒绝测试另行通过，不冒充 mac 能力验收。

这是实际进程终止恢复，未模拟断电或证明最低系统真机兼容。private 目录与 flock 是合作 writer 范围，不提供恶意同 UID 写入者的 inode-CAS unlink 保证；异常只保留可检测证据，不夸大锁的能力。未执行真实 Keychain/biometrics，也未接产品启动逻辑。

命令及最终 Foundation 结果见 progress.md 和 `evidence/quick-unlock-persistent-2026-11-02/`。正式应用未覆盖；F-04b/G 关卡开放，30/37 完成、7 未完成。
