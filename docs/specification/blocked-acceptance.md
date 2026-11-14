> 历史验收记录。当前未完成项以 [TASKS](TASKS.md) 为准；下文的系统阻断、命令和待办只对应记录日期。

> 2026-11-02 用户明确移除旁白功能：VoiceOver专用支持及朗读验收不再属于V1，不再阻断发布。下方VoiceOver章节仅保留历史，不再继续执行；原生控件基础语义、键盘、焦点、对比度与文字缩放仍需验证。

# 需要人工/系统授权的验收项

更新：2026-11-01。A-04有限写入/故障恢复关卡已通过，当前状态以[A04-write-recovery-acceptance.md](A04-write-recovery-acceptance.md)为准；下方单次记录保留历史范围，后续增量已解决的限制不再作为当前阻断。当时列有实际VoiceOver、完整P0/安全性能、签名公证，不用单元测试替代平台验收。

## 1. 真实 App Sandbox 保存授权

2026-10-30 更正：内部 CoreSave harness 的选择授权与冷启动书签恢复已通过，见 [sandbox-core-grant-evidence.json](sandbox-core-grant-evidence.json)。两次独立进程授权前的写入均实际返回 EPERM，随后受控目录内的提交/备份、撤销、保留 dirty 的重新授权、重开与锁定均通过；KeePassXC 独立重开最终合成库与加密备份成功。

旧报告把 outside_write_denied_before_grant 直接设为整轮 passed，所以 false 不能证明授权前可写；旧的“缺 Developer ID/profile 导致不能强制 Sandbox”推断撤销。签名脚本现在只报告解析后的 entitlement、签名验证和证书/profile 元数据，运行时结论为 not_tested，不能凭证书类别断言可强制或不可强制。新 harness 分别记录负向 errno、阶段和失败位置，收集器拒绝旧版、错 run/phase、未观测或部分通过的报告。

复现：

```bash
python3 scripts/verify_mac_core_save.py prepare
python3 scripts/verify_mac_core_save.py select
# 在系统面板中只选择脚本输出的本轮合成目录
python3 scripts/verify_mac_core_save.py restore
python3 scripts/verify_mac_core_save.py collect
python3 -m unittest discover -s scripts/tests
```

报告经 LaunchServices 连接的 stdout 写到 target/mac-core-save/reports；收集器不再读取应用私有容器。书签继续由验证 app 在自身容器中存取。验证 app 用完正常退出、注销并移入废纸篓，不作为用户软件交付。

正式 Native/Swift 路径也已新增实机证据，见 [sandbox-formal-native-evidence.json](sandbox-formal-native-evidence.json)：第一进程受控目录内写加密草稿、锁定退出后原文件哈希不变；第二进程授权前仍 EPERM，恢复书签后拒绝错误密码，再正确认证恢复/保存；独立 Native host 重开、撤销重授、幂等退役草稿通过，KeePassXC 核对最终持久化值且没有写入已放弃草稿。

```bash
python3 scripts/verify_mac_local_product.py prepare
python3 scripts/verify_mac_local_product.py select
# 只授权脚本本轮新建的合成目录
python3 scripts/verify_mac_local_product.py restore
python3 scripts/verify_mac_local_product.py collect
```

四凭据矩阵增量已通过，见 [sandbox-credential-matrix-evidence.json](sandbox-credential-matrix-evidence.json)：密码、密码+XML 密钥文件、仅 XML 密钥文件、空密码+XML 密钥文件均完成独立 select/restore 进程、授权前 EPERM、错误凭据拒绝、草稿恢复保存、重开/撤销重授及退役；KeePassXC 分别重开核对保存值与放弃值未持久化。报告 schema 3 绑定凭据模式，旧结果不能混入。

```bash
# 对 password / combo / keyfile-only / empty-combo 分别执行以下四步
python3 scripts/verify_mac_local_product.py prepare --credential-mode combo
python3 scripts/verify_mac_local_product.py select
python3 scripts/verify_mac_local_product.py restore
python3 scripts/verify_mac_local_product.py collect
# 四种组合完成后，独立客户端验证全部输出
python3 scripts/verify_mac_local_product.py collect-matrix
```

正式 harness 仍是隔离验证应用，不是主 Flutter 界面，也不是全面发布准入。**仍缺**：此 Sandbox 矩阵仅一个显式开发 AES KDF 的 KDBX 4.1 fixture，完整格式/未知元数据、真实 Sandbox 保存中途精确中断与完整 F2 放行仍需验证；Sandbox ENOSPC 增量已通过，见第 3 节。不增加真实用户库覆盖写入路径，不将 A-04/G-02 标为通过。

持久草稿的真实 SIGKILL 四凭据增量也已通过，见 [sandbox-draft-crash-evidence.json](sandbox-draft-crash-evidence.json)。控制器只在校验本轮 checkpoint、PID 和完整命令行后发送 SIGKILL，并观察进程消失、原库密文不变；不存在提前 orderly lock/shutdown。新进程从私有恢复存储恢复并保存，KeePassXC 独立核对四组结果。测试断点在草稿已持久化后，**不覆盖**保存临时写入、fsync、重命名中途或物理掉电。

```bash
# 对 password / combo / keyfile-only / empty-combo 分别执行
python3 scripts/verify_mac_local_crash.py prepare --credential-mode combo
python3 scripts/verify_mac_local_crash.py crash
# 仅授权本轮合成目录；控制器只终止该验证应用
python3 scripts/verify_mac_local_crash.py restore
python3 scripts/verify_mac_local_crash.py collect
# 四组完成后重新独立校验所有输出
python3 scripts/verify_mac_local_crash.py collect-matrix
```

## 2. VoiceOver 实机

此前记录中 VoiceOver 停在 Quickstart，AppleScript 查询阻塞；该历史记录不证明当前仍需要新增系统授权。后续通过 cua_repl 或人工操作 VoiceOver，实际核对朗读与焦点链，不使用 AppleScript 查询替代实机验收，也不把启用成功或 AX 树存在当作朗读通过。

2026-10-30 实机复核：系统设置开关实际由关闭变为开启后，独立 VoiceOver Quickstart 窗口点击“使用旁白”，随后通过进程路径确认真正的 `/System/Library/CoreServices/VoiceOver.app/Contents/MacOS/VoiceOver` 已运行。不是仍卡在 Quickstart，也没有新增系统隐私授权或开启 AppleScript 控制。当前工具无法取得可读字幕窗口或记录朗读输出；字幕面板原本开启，关闭/再开启后仍未取得可验证输出。因此限制是朗读取证，不是启动能力。已恢复旁白关闭、字幕面板开启、AppleScript 控制关闭，正常退出设置/实用工具和隔离应用，确认 reader 进程已消失；隔离应用注销并移入废纸篓。此轮没有打开密码库。见 [voiceover-observation-evidence.json](voiceover-observation-evidence.json)，完整 VoiceOver 验收仍未通过。

2026-11-01复核：先记录原状态（旁白关闭、字幕面板开启、欢迎开启、AppleScript控制关闭），系统设置实际开启后点击Quickstart“使用旁白”，确认reader PID路径。电脑工具选择reader应用返回procNotFound且inventory仍标未运行，未获取字幕窗口，Utility截图未含字幕输出；这不是产品朗读失败的证明，也不能称已通过。通过系统开关恢复off并确认reader进程消失；未改字幕/欢迎/AppleScript设置，退出本轮设置工具。原状态及恢复布尔见evidence/accessibility-2026-11-01/。Apple官方说明字幕面板用于显示旁白所朗读内容：[字幕面板说明](https://support.apple.com/en-in/guide/voiceover/unac078/10/mac/27)。没有借额外AX技术或打开AppleScript控制绕过工具边界。

B-06ai 已通过真实 NSSearchField 的 AX 名称“搜索条目”、键盘与锁定撤销；这关闭了原生搜索无名称缺口，但以下 VoiceOver 范围仍未通过：

- 登录/解锁；
- 条目列表与详情；
- 编辑工作区错误 live region；
- 设置窗口；
- 键盘焦点链。

## 3. 真实 ENOSPC 与外部写入时序

本地 APFS 空间耗尽已由修正后的 `scripts/verify_enospc.py` 覆盖：16 MB 附件库填满 40 MB 卷后，正式 authorized-directory 事务在该卷内观测 errno 28，源库不变；释放空间并显式恢复后候选清理、源库仍不变。旧脚本曾把正式保存放在卷外，只测到验证输出文件的失败，不能作为旧版证据。空间耗尽的 Sandbox 增量见下；观察/提交间精确竞态与崩溃矩阵仍缺。

2026-10-30 增量：正式 Native/Swift 的真实 Sandbox APFS 卷满恢复已通过，见 [sandbox-enospc-evidence.json](sandbox-enospc-evidence.json)。64 MiB 独立镜像内有约 16 MiB 附件库；授权前 EPERM，授权目录填充时直接 ENOSPC，Native save 返回 RecoveryRequired，原密文与 dirty 保留；释放空间、reconcile 后同一绑定保存并重开成功，KeePassXC 独立核对保存值与附件完整字节。填充 errno 与 Native 稳定状态分别记录，不声称直接取得保存 syscall 的 errno。

```bash
python3 scripts/verify_mac_native_enospc.py prepare
python3 scripts/verify_mac_native_enospc.py run
# 仅授权脚本新建的 64 MiB 合成测试卷
python3 scripts/verify_mac_native_enospc.py collect
python3 scripts/verify_mac_native_enospc.py cleanup
```

容量上限在实际目录 FD 上检查；工具拒绝普通系统卷、限制最大填充量，cleanup 只正常卸载并保留镜像。此切片是单密码开发 AES KDF fixture，真实 Sandbox 保存中途精确中断及完整 F2 仍缺。

## 4. KeePassXC 来源的 4.1 KDF/凭据矩阵

已验证 KeePassXC CLI 的 `db-create` 默认生成 KDBX 3.1；**富 XML `import` 可生成 4.1**。`verify_keepassxc_credentials.py` 已覆盖 KeePassXC 导入的 4.1 四种凭据，并由产品 staged edit 后让 KeePassXC 重开。另有 18 组 SDK 生成的 KDF/cipher/凭据组合经 KeePassXC `db-edit` 重存再由产品编辑验证。CLI没有直接选择全部KDF/cipher入口，已明确区分SDK生成→XC独立重存与XC原生import两类来源；规格不要求24组全部XC原生生成，不把这一额外要求继续当阻断。A-04结合真实Sandbox与其它证据的有限放行见当前总表。

## 5. 签名、公证与正式安装

当前 ad-hoc，未 Developer ID，未公证。正式交付前需要：
- 签名证书与公证；
- Gatekeeper 首次启动验证；
- 只保留一个 `~/Applications/Keelune.app`；
- 发布说明与 SHA-256。


## 真实 Sandbox 保存中途八阶段增量（A-04n）

单密码开发 AES KDF KDBX 4.1 的八保存 checkpoint 均已实际 SIGKILL、独立冷启动恢复并由 KeePassXC 重开核对，见 [sandbox-save-stage-evidence.json](sandbox-save-stage-evidence.json)。0–4 保留旧库后认证恢复草稿保存；5–7 认证已发布库，识别 AlreadySaved 并退役草稿，密文不重写。该证据补齐本文此前笼统列出的“没有真实保存中途精确中断”缺口，但不代表全凭据/算法矩阵、物理掉电或 F2 全量通过。

stage5 首轮验证暴露替换前文件书签失效。本 harness 使用仍有效的原目录授权，显式 namespace recovery 后重建当前文件书签；主 GUI `CoreBridge.openRecent` 仍先解析旧 readBookmark，未实现这一冷启动恢复流程。必须完成产品路径修复和合成实机验收，不能把 harness 通过当作用户流程已修好。A-04/G-01/G-02 仍未通过。


## 产品最近打开的书签修复（A-04o）

上述 A-04n 暴露的 `CoreBridge.openRecent` 旧只读书签问题现已修复：已有目录授权内重建当前直接普通文件的只读书签，验证原 sourceID/CAS，不清理事务或自动解锁。正式 Native 函数 Sandbox 复验，以及隔离 Release 对全新 Published 中断后的旧记录实际冷启动到正确认证页通过；库哈希和待恢复事务目录列表不变。见 [recent-bookmark-renewal.md](recent-bookmark-renewal.md)。完整主 GUI 显式恢复、其余凭据/算法及 F2 仍未通过；不能再把最近打开的旧书签修复列为缺失。


## 主界面发布后已保存记录清理（A-04p）

新鲜 Published SIGKILL 案例经隔离正常 Release 的最近记录冷启动后，明确显示“上次修改已保存”；取消保留事务和密文，确认后在哈希/指纹检查与锁定合同下清理事务、退役精确记录，返回认证页。错误密码拒绝、正确认证打开已发布条目、再次冷启动不再提示通过；事务意图消失、密码库密文不变、KeePassXC 独立核对通过。见 [saved-recovery-gui-evidence.json](saved-recovery-gui-evidence.json)。此增量补齐发布后单密码主界面路径，尚不能替代发布前未保存草稿 GUI、其余凭据/算法、物理掉电或完整 F2 验收。


## 发布前主界面恢复与事务协调（A-04q）

实际 stage4 中断复现“恢复修改”在认证前被残留事务拒绝，仅提示重新打开。正式 Swift restore 现于明确恢复操作及有效目录授权内先调用已有 file_recover，再执行强制认证的 kl_local_restore；普通打开/取消不执行恢复。验收 helper 的发布前路径不再预先清理 namespace，以证明正式函数负责协调。错误凭据后原库不变、正确恢复为 dirty、明确保存及 KeePassXC 重开已通过，见 [prepublish-recovery-gui-evidence.json](prepublish-recovery-gui-evidence.json)。只覆盖单密码 stage4 主界面路径，不代替其余阶段/凭据/算法与全部 F2。

## 2026-10-31：A-04有限关关闭

其余三凭据24例已补，原8例重新独立验证，总32/32；当前ABI10资格/外改及正确feature未知/只读回归通过，pre/post GUI与旧书签后续证据组合完成。见A04-write-recovery-acceptance.md，旧单次receipt不改写。A-04不再是当前未通过项，完整V1/G与辅助功能依然开放。

## 2026-11-02：旁白取证复核与设置键盘修复

旁白reader可实际启动；工具按bundle ID及确认路径选取均超时。视觉平铺未取得可读字幕，按Apple最后短语导出命令亦未观测到Desktop新归档，未获得真实音频，不据此判断产品朗读成功或失败。已恢复旁白off并确认reader消失；字幕on/欢迎on/AppleScript控制off均保持。人工朗读请求待答；设置自动保存后焦点缺陷另已修复，相关76/全量1274与89纯键盘有限实机通过。详见[设置焦点与取证范围](settings-keyboard-focus.md)。
