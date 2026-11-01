# 用户操作简化（2026-11-01 产品纠正）

用户要求尽量简单：能由应用安全确定和执行的步骤自动完成，不交给用户控制。优先级高于旧实现的按钮和流程安排；不增加V1顶层需求。

## 保存目标

用户只选择一次文件名和位置。不得选择文件后再次要求选择相同目录授权。新建、另存、恢复副本、手动备份和附件导出共用单目标能力。成功后直接完成并反馈，下次编辑保存不得为同一授权再次选目录。

系统授权、原子写入、同步、结果核对和精确恢复记录收尾由内部完成；只在真实冲突、权限确实失效或无法确定结果时询问用户。先自动检查同一目标，不把Created/ReadyToCreate/检查授权/归档等内部状态变成常规用户步骤。任何自动重试仍须服从Rust原候选、同目标、原revision、撤销及不覆盖门禁，不能自行覆盖冲突文件。

## 恢复与异常

能证明上次修改已保存的冗余记录由Rust自动清理，不把清理内部记录做成常规确认任务。保留的修改和外部冲突要用用户能理解的内容说明；只在会改变用户选择或可能丢失内容时给必要决策。不自动猜测凭据，不静默丢弃草稿，不静默覆盖外部修改。

## 当前实施与验收

旧双面板设计已停止验收，正式应用仍65。当前目录FD事务不能伪装成文件授权；先在真正Sandbox中验证一次SavePanel选中文件授权、同卷临时目录和原子不覆盖发布，再实现Rust selected-item适配器。Swift只平台能力，Rust唯一事务状态源，Flutter内容与交互。

完成标准：实际新建/另存/恢复副本/备份/附件输出各只有一次目标选择，后续保存无重复授权；自动核对不覆盖不匹配文件，正常成功不出现工程确认；真实故障和撤销保持草稿可恢复，并做独立客户端比较。尚未实现这些完整标准，不标记完成。

参考Apple平台合同：[SavePanel](https://developer.apple.com/documentation/appkit/nssavepanel)、[Sandbox文件授权](https://developer.apple.com/documentation/security/accessing-files-from-the-macos-app-sandbox)。这些文档不等于当前Rust事务已经具备单文件能力，也不代替实际Sandbox验证。

## 2026-11-01 已验证的有限能力

真实签名Sandbox probe仅一次SavePanel，itemReplacementDirectory同卷stage+fsync+renamex_np(RENAME_EXCL)成功；0600和bytes一致，第二次同目标EEXIST且原bytes不变，相邻文件创建EPERM。证据见evidence/single-selection-probe-2026-11-01/。

父目录open返回EPERM，不能假设可以目录fsync。该证据只证明一次选址可以原子发布且不扩大目录权限，不证明完整Rust事务、冷书签、断电持久性或后续普通保存已实现。下一步需持久私有intent/加密候选与selected-item能力接入，并验证崩溃恢复、锁定和独立保真，不能照搬原目录FD事务。所有内部helper/源66应用已正常退出、注销并移Trash，合成证据与容器保留；正式65不动。
