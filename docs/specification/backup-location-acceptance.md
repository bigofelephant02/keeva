# 自动备份位置与目录授权验收

2026-10-31，PRD §6/§12、F-03 原有范围。此切片通过；F-03顶层仍缺完整设置/当前库与辅助功能验收。固定 **28/37完成、9/37未完成**。

## 产品与职责

设置的备份区显示默认或所选目录，提供“更改…”和外部位置时的“使用默认位置”。位置改变不移动或删除旧备份。文件夹选择取消不改位置；取消后重新读取同一位置的可用性和操作资格，失败保留路径并禁用过期操作。损坏的外部配置仍保持外部不可用，不伪装默认。

Flutter拥有内容与交互。Swift仅负责NSOpenPanel、安全范围书签、应用偏好持久化和同步目录能力租约；不把FD/书签交给Dart。Rust仍决定自动备份、轮换、高风险保护、校验和恢复。普通typed保存的mask3不打开备份目录，mask7使用本次选择。旧Swift备份浏览/校验/恢复入口改用既有scoped Rust ABI；业务FRB全迁移仍归A-05，不宣称Swift业务债务已清空。

选择以系统书签取得能力，展示路径不用于制造权限。每次操作持有同一位置到回调结束，活动租约拒绝切换；锁不跨IO/Rust回调，FD不保留。外部失效/过期/离线拒绝，不悄悄回退默认。状态展示读取缓存，显式探测仅在空闲时进入，避免主线程等待后台目录写入。退出先取消文件面板，再等待Flutter未完成请求。

## 实机暴露并修复的协调问题

首次原生harness运行超时，固定阶段定位到“外部备份目录恰好等于密码库目录”的第二层NSFileCoordinator。保留失败日志，不标通过。

修复使用每个外层操作独立purpose UUID，只有真正accessor同步栈内的嵌套操作继承该标识并defer恢复；不同操作/线程仍独立并互斥。未禁用合法目录、移除协调器或使用全局固定purpose。harness实际完成同目录嵌套、不同线程第二writer等待、异常清理及顶层隔离。

Apple依据：[安全范围书签](https://developer.apple.com/documentation/foundation/nsurl/urlbyresolvingbookmarkdata%3Aoptions%3Arelativetourl%3Abookmarkdataisstale%3Aerror%3A)、[NSFileCoordinator](https://developer.apple.com/documentation/foundation/nsfilecoordinator)、本机SDK NSFileCoordinator.h purposeIdentifier合同。

## 自动化证据

目录：evidence/backup-location-2026-10-31/。

- Flutter最终全量578项及analyze通过；随后仅完善备份失败恢复指引，43项现有D05/safeSave定向及analyze通过，未冒称对该纯提示修改又重跑全量。取消、在途禁用、退出等待、损坏配置、状态竞争、2x长路径均有回归。
- `verify_backup_location.py`严格Swift6编译并运行隔离capability harness：默认/外部/冷对象与隔离UserDefaults持久化、失败不覆盖、坏书签/离线不回退、100次snapshot无IO、busy探测跳过、活动时切换拒绝、错误认证不误报、晚撤销拒绝、同目录与跨线程协调全部通过。非GUI/非Sandbox证明。
- 新Swift适配器下，四凭据local ABI、scoped backup ABI及20种scoped restore正常/错误密码/腐坏/权限/锁定/撤销/外部变化/份数1/草稿恢复回归通过，适用输出经XC重开。Native归档hash与D-05合格归档相同；Rust源码/ABI未变，不重复宣称本轮重跑Rust全套或完整Foundation。

## Release28实际验证

只使用两份从独立KeePass富内容输入复制的合成库，以及专用64MB APFS sparse image。无真实库读取。均有App Sandbox签名权限配置并经真实系统选择面板授权；这不代替A-04完整运行时/故障矩阵。

- 默认显示、取消保留、外部选择、冷进程授权恢复通过。设置浅/深色、路径换行及键盘下拉已实际查看；截图位于本对话工具输出，未伪称已导出本地截图文件。原生菜单在picker开启时正常退出；明确点击Flutter内容获焦后⌘Q也正常退出。早期跨窗快捷键尝试未确认，不据此虚构产品修复。
- 库A首次保存只在外部卷创建daily点，点与操作前密文完全一致，默认目录未变。
- 卸载卷后撤销的保存拒绝，原密文/默认目录均不变；卷重挂后通过全局保存重试同一候选，独立XC确认只撤销一次。关闭错误弹窗不丢候选。
- 外部列表、错误密码认证错误、正确校验、恢复重新认证通过；恢复后文件逐字节等于所选点，恢复前强制点逐字节等于被替换文件。
- 库B使用不同namespace创建daily点，不改库A两份点。最终候选离线提示明确备份位置/磁盘连接；只有显式“使用默认位置”才切换，随后同一候选保存成功，默认点等于操作前密文。
- 重新选择外部卷并关闭自动备份，离线时普通复制可保存且无默认点；高风险撤销复制因缺保护点被拒，原密文不变。重挂卷后强制点恰等于撤销前含副本的密文，撤销成功；XC确认条目数回到基线并核对全部当前附件字节。库A点仍未改。
- 库A恢复流程在提示改进前候选执行；最终重建只改变Dart备份错误指引，Swift/Rust源及Native归档未变。最终候选重做库B隔离/离线/显式默认重试/auto-off强制保护与视觉观察。两候选身份均保留，完整最终P0仍归G。

哈希与操作结果见gui-functional-state.json，Native与Framework身份见release28-identity.json。测试偏好恢复默认位置/自动备份开启/跟随系统；helper锁定正常退出，专用卷正常卸载，所有合成密文与镜像保留在内部target。正式应用已覆盖为Release28（源码d4f0e4d），签名/hash一致；旧正式27、隔离28和构建.app均正常退出、注销并移入废纸篓。安装receipt见current-application-installation.json。

## 尚未证明

完整VoiceOver朗读、全部窗口/真实高对比与大文本、设置/当前库所有失败及冲突组合、其余FRB业务迁移、完整F2与发布门槛仍开放。普通备份位置交付不能关闭这些顶层任务。
