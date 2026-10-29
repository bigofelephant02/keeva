# 最近密码库在原子替换后的读取书签恢复（A-04o）

保存发布会替换目标文件；若在发布后、最近记录更新前退出，旧文件书签可能失效。此前 `openRecent` 只解析旧书签，导致仍有原目录授权也无法进入认证页。

现在 `NativeRecoveryWorkspace.recentReadSelection` 先尝试原只读书签；失效时只恢复此前保存的独立目录写授权，在该授权内为同名直接普通文件创建新只读书签。比较当前逻辑 sourceID 与原记录，使用 location version 做 CAS 更新。缺少目录授权、目录书签过期、路径身份不符、符号链接、子路径或其他文件类型均不自动放行；没有从只读书签升级目录权限。

`DirectoryWriteBookmark.currentReadSelection` 由实际目录 lease/FD 校验 child，比较 URL 与 FD 对应的 device/inode，创建书签后再次确认；拒绝替换竞态。`CoreBridge.openRecent` 在工作队列调用共享恢复函数，保留 selection/generation 撤销合同。没有 namespace recover、主密码保存或自动解锁；显式事务恢复仍由已有用户操作负责。

## 验证

- Native/Swift：新合成库实际 Sandbox 授权前 EPERM；在 Published 阶段由核对 PID/argv 的控制器 SIGKILL。独立冷进程调用正式 recentReadSelection，重复调用返回同一有效书签；越界文件名和实际符号链接拒绝；认证已保存库、幂等退役草稿，密文不重写。KeePassXC 独立核对通过。证据 [recent-bookmark-native-evidence.json](recent-bookmark-native-evidence.json)。
- 主窗口：再创建一个全新 stage5 中断，保留旧文件书签及待恢复事务；同隔离容器的正常 Release UI 开启“启动时打开最近的密码库”，正常退出后冷启动，进入此 UUID 合成库的主密码认证页。未输入主密码；不是自动解锁。库密文 SHA-256 和目录文件名列表与中断后完全一致，证明最近打开没有静默清理/完成事务。KeePassXC 独立读取当前已发布值通过。证据 [recent-bookmark-renewal-evidence.json](recent-bookmark-renewal-evidence.json)，实际截图见本轮对话。
- Native smoke 补充损坏只读书签且无目录授权时拒绝、位置记录版本不变，以及不安全文件名拒绝。27 项 Python 报告回归通过；Release 构建/签名/部署目标检查通过。共享 Native 修改的 Foundation 全量结果见 progress.md 本轮记录。

日志：`target/a04-recent-renew-{local,release,foundation,script-tests}.log`、`target/a04-recent-renew-final-{prepare,crash,restore}.log`、`target/a04-recent-gui-{prepare,crash}.log`。验收 app、隔离 GUI 和本轮 Release 构建均已停止、注销并移入废纸篓，合成库/密钥/容器保留；正式用户应用未修改。

## 范围

本切片修复最近打开/启动恢复到认证页的旧书签问题；完整主 GUI 的发布中断后显式恢复、其余凭据/算法、外部竞争写入、物理掉电及完整 F2/发布验收仍未据此通过。固定顶层 28/37 完成，剩余 9 项。
