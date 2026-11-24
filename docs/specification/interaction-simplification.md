# 用户操作简化

现行规则见 [Trellis 共享规范](../../.trellis/spec/guides/interaction-simplification.md)。本页保留历史实施和验收证据。

## 历史实施与验收

以下记录对应当时的产品和构建。现行产品范围与验收见 [V1 规格](Keelune_V1_SPEC.md)。

旧双面板设计已停止验收，正式应用仍65。实际Sandbox已证明单文件授权可以原子创建，但不能打开父目录同步，整卷同步也被拒绝，因此没有接入未经证明的selected-item持久事务。采用一个系统目录面板，在同一窗口填写文件名并选位置，一次确认直接取得明确目录授权，复用已有Rust完整事务。Swift只提供这个系统选择器，Rust唯一业务与事务状态源，Flutter内容与交互。

完成标准：新建密码库和导出条目附件各只有一次目标选择，后续保存无重复授权；自动核对不覆盖不匹配文件，正常成功不出现工程确认；真实故障和撤销保持草稿可恢复，并做独立客户端比较。尚未实现这些完整标准，不标记完成。

参考Apple平台合同：[SavePanel](https://developer.apple.com/documentation/appkit/nssavepanel)、[Sandbox文件授权](https://developer.apple.com/documentation/security/accessing-files-from-the-macos-app-sandbox)。这些文档不等于当前Rust事务已经具备单文件能力，也不代替实际Sandbox验证。

## 2026-11-01 已验证的有限能力

真实签名Sandbox probe仅一次SavePanel，itemReplacementDirectory同卷stage+fsync+renamex_np(RENAME_EXCL)成功；0600和bytes一致，第二次同目标EEXIST且原bytes不变，相邻文件创建EPERM。证据见evidence/single-selection-probe-2026-11-01/。

父目录open返回EPERM，不能假设可以目录fsync。该证据只证明一次选址可以原子发布且不扩大目录权限，不证明完整Rust事务、冷书签、断电持久性或后续普通保存已实现。下一步需持久私有intent/加密候选与selected-item能力接入，并验证崩溃恢复、锁定和独立保真，不能照搬原目录FD事务。所有内部helper/源66应用已正常退出、注销并移Trash，合成证据与容器保留；正式65不动。

## 2026-11-01 同步路径排除与实现决策

独立真实Sandbox变体证明fsync_volume_np(FULLSYNC|WAIT)返回EPERM，O_EVTONLY父目录open亦EPERM，分别保留在evidence/single-selection-volume-2026-11-01/及evidence/single-selection-metadata-2026-11-01/。不能把单文件原子可见性声称为原目录事务的完整持久化资格。

实际采用单个NSOpenPanel系统目录选择器，文件名是该系统对话框的原生accessory控件；一次确认同时完成目标位置、文件名和真实目录授权，不再弹第二个授权窗口。该控件只做路径边界防护，不包含库状态、密码、格式或覆盖业务；产品内容表单仍Flutter。持久授权经精确同目录/同文件验证后自动恢复，缺失/确实失效才询问用户。

## B-06ax 有限产品验收

五个输出入口已接统一系统选择器并删除第二面板。Release67关联恢复副本与手动备份实际一次目标确认成功；取消保持当前库，副本精确收尾/切换、冷解锁以及两次真实编辑保存无需再次选目录。有效持久目录授权自动恢复，无法恢复才显示授权选择。4个完整独立比较/重存及附件/历史/参数通过。

实机暴露的共享完成tuple漏字段和冷编辑重复选址均已修；证据见evidence/single-destination-2026-11-01/。当前验证不覆盖新建/普通另存/附件完整单面板GUI、detached与全部失败矩阵，整体B-06/A-05bb保持开放。异常结果检查/恢复等剩余重复交互继续收敛，不据这一切片宣称产品全部简单化已完成。正式65保持，不自动覆盖。

B-06ay：三种复制/备份结果不明时，先自动核对已选目标一次；确认已写就继续完成，确认缺失才询问重试，核对失败才恢复必要权限/冲突交互。仍不自动第二次创建，不处理foreign事务。范围与证据见../archive/retired-workflows/output-auto-reconciliation.md，完整GUI故障矩阵尚待补。

## 2026-11-02：主密码入口自动完成已提交保存（实机待验收）

设置快照与主密码入口之间若Rust确认存在已提交Dirty修改，Flutter复用`saveSubmittedChangesForTask`按所见exact revision完成一次原安全保存，再typed读取并核对同session/revision的Clean与savedRevision后直接显示空主密码表单，不再请用户先退出自行保存。未提交设置输入仍禁止进入改密；Uncertain及其他非确定态不自动写，写失败/外改保留原内容并停止改密，锁定/切库使等待结果失效，保存后无法读取或revision不符也不打开表单。Rust改密必须Clean的规则不变，没有新增Swift流程或权限入口。

新增7项Widget回归，相关目标42/42、全量Flutter1316/1316（92s）、analyze无问题，均用固定fvm工具链与合成数据；无旧产品断言需要修改。一次目标调用误列不存在的`credentials_test.dart`，该命令exit1且7项新例均通过；随后以实际`credential_save_test.dart`/`master_password_bridge_test.dart`重跑42项通过，原日志保留。证据：`evidence/credentials-prerequisite-save-2026-11-02/credentials-prerequisite-flutter-target.log`、`evidence/credentials-prerequisite-save-2026-11-02/credentials-prerequisite-flutter-target-final.log`（误列目标）、`evidence/credentials-prerequisite-save-2026-11-02/credentials-prerequisite-flutter-target-verified.log`、`evidence/credentials-prerequisite-save-2026-11-02/credentials-prerequisite-flutter-analyze.log`、`evidence/credentials-prerequisite-save-2026-11-02/credentials-prerequisite-flutter-full.log`。未运行Cargo/FRB/Release、未操作真实库或覆盖正式应用，新增分支尚待实际macOS联合验收；固定30/37完成、7项未完成，不据Widget测试关闭顶层验收。
