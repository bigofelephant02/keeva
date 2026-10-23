# ADR 036：已观察到的 Native 权限拒绝与同步撤销

日期：2026-10-22。状态：Native 读取／目录访问拒绝、Core 同步撤销与重新授权验证通过；F2 生产保存资格未放行。

## 行为与边界

此前 scope start 返回 false 或 POSIX 读取／目录操作报权限拒绝，只结束当前操作；已登记 grant 和此前发布给 Core 的密文源／会话可能仍存在。现在 NativeFileAccess.read 和 NativeWriteDirectoryAccess.withDirectory 对明确的 permissionDenied 执行既有精确 capability 撤销，再向发起操作保留原拒绝类别。后续使用该 capability 返回 revoked，不通过恢复文件权限复活旧授权。

撤销复用既有同步 observer，读取绑定使 Rust source 及其旧会话失效；开发保存绑定携带原 authority cookie 通知 Core。不同 capability 即便指向相同 URL 也不因此一起撤销。实际后续访问仍受 OS 权限检查，显式重新授权才能建立新身份。

NSError 协调失败只识别 Cocoa read/write-no-permission 和底层 POSIX EACCES／EPERM／EROFS；最多沿 underlying error 检查八层，不保存或打印 userInfo。其他协调错误继续 unavailable；notFound、conflict、resourceLimit 等原有失败不自动当作权限撤销。读取末尾路径复核实际出现权限拒绝也触发撤销，其余路径复核失败仍为 conflict。

## 锁顺序和结果

公开入口在私有 IO 方法完全退出后捕获拒绝。此时 scope stop、pending 移除、目录 lease finish、coordinator accessor 和 Native publication mutex 均已结束，才调用 revoke／Core observer。不能在 lease.publish 的 namespace action 内直接通知 Core：Rust 可能仍持有 Core publication mutex，反向回调会产生重入死锁。

本切片不修改产品 ABI v5／独立开发桥 v2、不修改 Rust 保存状态机或错误码。开发桥仍以粗粒度 status7 返回权限拒绝；后续旧授权返回10。已知发布后不确定 status9 在内外 lease 包装层继续优先，原有36点联合取消／恢复回归保留。

## 验证范围

所有权限修改只针对 harness 新建临时合成副本，defer 恢复权限并清理，不读取用户密码库、操作用户窗口或系统隐私设置。

- 两种读取拒绝：注入 scope start=false 和真实 chmod000 合成文件。此前普通 Core 读取／解锁成功，拒绝后同步通知恰好一次，旧会话和缓存解锁失效；恢复权限后另一 capability 和新 grant 可读，旧 grant 仍拒绝。范围包括真实文件权限，不宣称真实 TCC 撤销通知。
- 三种目录拒绝：chmod000 导致打开失败、chmod0500 导致 stage openat 失败、已有 stage 在 publication fence 内 renameat 失败。observer 执行时 scope 已平衡，未因锁重入挂起；后续新／其他 grant 可用，旧 grant 仍拒绝。
- 四种 Core 保存组合：scope 拒绝／真实目录打开拒绝 × Dirty／Prepared。拒绝发生在 Rust IO 入口之前，Core 按既有状态机分别进入 ReopenRequired／Uncertain；实际源密文未变，新授权只读核对原始身份后保留 Dirty，能够重新准备、保存、生成原始备份并重开。

完整 Foundation 的结果、日志和源码 SHA 记录于 docs/f2-permission-revocation-evidence.json。未修改 codec／KDBX 结构，本轮不重跑独立客户端24组矩阵、资源21样本或实际 App Sandbox；既有证据保持各自构建范围。

## 继续待完成

本切片只处理 Native 已明确观察并抛出的拒绝，不是 OS 权限变化的主动订阅。若 Native 已打开目录、Rust 内部后续 syscall 才被拒绝，现有 StorageError::Unavailable／ReadOnly 与开发桥 status7 会合并其他 IO 失败，不能据此一概撤销，也尚未实现该来源的精确权限传播；需独立分类并保证 Core 栅栏外通知及 status9 优先。真实 TCC／File Provider／网络卷、生产恢复交互和写入资格、安全与设备审计继续待验收。
