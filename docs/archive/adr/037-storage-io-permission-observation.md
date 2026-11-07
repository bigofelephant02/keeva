# ADR 037：FD 事务权限拒绝观察与栅栏外撤销

日期：2026-10-22。状态：FD 保存中实际权限拒绝及恢复验证通过，完整验证见对应证据；产品仍无保存入口。

## 问题和分层

ADR 036 能处理 Native 抛出的明确权限拒绝。但取得目录 lease 后，Rust 内部 openat／renameat／statat 等调用仍可能被拒绝。StorageError::Unavailable 及开发桥 status7 合并其他 IO 错误，发布边界还可能转换为 CommitUncertain／status9；仅检查最终错误既不能精确识别拒绝，也不能保留拒绝与不确定两项事实。

本轮不修改 Application 保存状态机、StorageError 或产品 ABI v5。FD adapter 在实际 IO 错误转换前通知 NamespaceFence::observe_io_error，默认实现为空。共享事务的实际 write_all／sync_all 通过 Directory::failed_io 转换；FD 实现记录原 io::Error 后仍返回既有粗粒度 StorageError。普通路径 adapter 的行为不变。FD 的读取、metadata、open、namespace mutation、目录 fsync 同样观察；hook 自己返回的注入错误不冒充实际 syscall。

独立开发桥只识别 ErrorKind::PermissionDenied（含 EACCES／EPERM）及原始 EROFS。不把 ENOENT／ENOSPC／EIO／EBADF 或未知 IO 解释成权限变化，不输出错误内容或路径。NamespaceFence 的记录回调同步运行于原线程，不保留错误／FD／密文。

## 开发 ABI 3 与锁顺序

开发桥 callback struct 末尾新增可空 io_denied(context)，故版本升级为3，所有调用方必须以新 header 重编译。现有函数签名名字、返回码意义不变，但旧 callback 布局不能混用。header、Rust literals／版本测试、Swift wrapper 和两个 harness 同时维护；实际沙盒 helper 下次构建自动使用同一新 header／binding，旧实际沙盒证据仍只属于旧构建。

io_denied 可能运行在 Core publication → Native grant → sealed syscall 的锁内，也可能多次调用。因此 Swift 回调只通过 lease 的短 state mutex 记一个布尔值，绝不直接撤销授权、调用 Core、执行 IO 或跨线程派发。这个标记是平台错误的传输信息，不存放 dirty／revision／候选等业务状态。

Native accessor 退出时读取 lease 标记并 finish；待完整 coordinate 调用返回，在作用域退出、pending 清理后，由 ADR 036 外层入口同步 revoke 精确 capability。这样 Core observer 的锁顺序不反向重入。原保存结果仍在 Swift binding 中，status9 必须优先于随后抛出的权限／撤销错误。其余粗粒度拒绝仍 status7，后续旧 grant 返回 revoked；不增加承诺磁盘未写入的错误码。

## 实际合成验证

六个场景均在 Native 成功打开目录、Core 已编辑并 Prepared 之后，只 chmod harness 私有临时目录，令下一次真实 Rust IO 失败；hook 返回0，不能用注入错误替代这些 syscall。

| 拒绝时机 | 实际后续失败 | 返回状态 | 目标密文 |
|---|---|---:|---|
| 进入 Core save 前 chmod0500 | transaction lock openat 创建 | 7 | 原始 |
| PartialTemp 后 chmod0500 | backup staging openat 创建 | 7 | 原始 |
| 第一次 namespace 前 chmod0500 | backup renameat | 7 | 原始 |
| 第三次 namespace 前 chmod0500 | target renameat | 9 | 原始 |
| Published 后 chmod000 | 后续目标 statat／读取 | 9 | 候选 |
| 第四次 namespace 前 chmod0500 | cleanup unlinkat | 9 | 候选 |

前四项直接借用 lease 调用 Core，检查 Core 返回后、Native accessor 尚未退出时 observer 还没执行；外层返回时通知完成，Core 进入 Uncertain。后两项使用完整 perform 包装层，验证该层的 catch 不会把 status9 改成7／10。每项失败输出为0，scope 成对释放，旧 capability 仍拒绝。恢复权限并显式建立新 grant 后，独立存储恢复、Core 身份核对／重新授权都成功；原始仍在则保留 Dirty 并重试，候选已在则确认 Clean，最终备份等于原始，新的普通 Core 能重开。

新增 Rust 分类回归验证 EACCES／EPERM／EROFS 仅通知、不在 Fence 内置 revoked，其他五类失败不通知。完整 Foundation 包括既有32点进程 SIGKILL、36点 Core／Native 取消、四类凭据实际保存、ADR 036 的两项读取／三项目录／四项 Core 拒绝测试；结果和源码指纹见 docs/f2-storage-denial-evidence.json。

## 保留边界

没有产品测试／调试入口，没有真实密码库／用户窗口操作或生产覆盖开放。codec／KDBX 格式未变，本轮不重跑独立客户端矩阵／资源样本／实际 App Sandbox，不外推 TCC 主动撤销或 File Provider 行为。EROFS 是分类回归，未挂载真实只读卷；普通磁盘上的 chmod 不代表真实满盘、物理掉电或网络卷。未注册 fence 的内部 provider、不带 callbacks 的 legacy state constructor 本身不提供权限通知；Core 已绑定的保存／读取和恢复使用 fenced provider。主动 OS 权限变化观察、生产保存／恢复交互与资格、安全和设备审计继续待验收。
