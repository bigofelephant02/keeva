# 开发交接

开始前读 [AGENTS.md](../../AGENTS.md) 和 [V1 规格](Keelune_V1_SPEC.md)。按任务查 [架构边界](architecture-boundaries.md)、[交互规则](interaction-simplification.md) 或 [UI 指南](../design/KEEPLUNE_UI_GUIDE.md)。实现状态看 [逐页与平台能力清单](platform-interface-migration.md)，发布验收看 [开放任务](TASKS.md)。

当前接续重点是 Android 欢迎页到解锁的闭环。共享 Flutter 页面和 Rust 认证已在用，Android 原生遮蔽输入与恢复目录读取已接入。包含这两项的 Release APK 已在 API 37 模拟器启动，主密码输入和完整普通解锁仍待用户验证。欢迎页的仅新建目标授权待接入，恢复续存和 SAF 安全回写也是独立缺口。

Dashboard 侧栏收放、只读收藏和列表分段已按 [确认稿](../design/reference/dashboard-navigation-review.html) 实现到共享 Flutter，待用户验证。详见 [设计交接](../design/FLUTTER_DESIGN_HANDOFF.md)。

Dashboard 后续修复调整了共享排序菜单、压缩了侧栏身份区，并把标签筛选改为从当前库已有标签中选择。目录从 Rust 会话读取，待用户验证。

条目阅读和编辑已按最新 [HTML](../design/reference/dashboard-navigation-review.html?edit) 共用标题、字段卡和分组标签。添加字段使用锚定菜单或行内表单，既有字段管理回到原行。标签选取、验证码更换和五个新建模板沿用当前 Rust 能力与保存链路。实际界面待用户验证。

欢迎与解锁已迁移 [确认稿](../design/reference/vault-access-review.html)。最近库索引由 Rust 管理，Flutter 显示列表，macOS、Linux、Android 适配器交付并重开各自的文件引用。已构建并启动 macOS 本地 Release。跨平台实际重开和界面验收待验证。

最新确认稿的最近库列表、库信息浮窗和独立密码生成器已实现。Rust 保留 20 条最近记录及已知显示元数据，独立生成器复用 Rust 密码算法及受保护剪贴板。项目本地 macOS Release 已构建，实际窗口待用户验证。

后续统一 HTML 的生成器位置、最近库配色、库信息浮窗及编辑页已同步 Flutter。生成器只在解锁后出现，字段移除和撤销均在编辑行内。macOS 本地 Release 已用合成库截图验证，其他平台实机待验。

最新 [统一 HTML](../design/reference/keelune-review.html) 中的图标、解锁页最近库、共享库信息卡、编辑行操作、剪贴板反馈与回收站常用操作已同步。Rust 已提供回收站原位置投影和恢复目标校验，Flutter 接入条目与分组恢复，待用户验证。

解锁页最近密码库改为直接滚动浏览，已同步统一 HTML 并启动本地 macOS Release，待用户验证。

解锁页库选择入口已调整为居中胶囊。共享操作控件在鼠标或触摸按下后隐藏键盘焦点样式，键盘导航时恢复。已用本地 macOS Release 和合成库截图核对，统一 HTML 已同步并在 Chrome 验证。

标签筛选、继承标签和密码生成器已同步统一 HTML。生成器使用长度滑块、固定高度和等尺寸底栏操作。18 项定向测试通过，项目本地 macOS Release 已构建并启动，待用户验证。

收藏、上次浏览位置和剪贴板期限也已移入 Rust。收藏与浏览位置共用密码库根 UUID，旧数据走只读迁移。平台剪贴板只消费绝对时间窗并核对系统内容所有权。此切片待实际运行验证。

选库接管、旧宿主退役及空闲锁定的超时判定已统一到 Rust。接管前保留旧宿主，候选快照准备完成后再执行事务。Flutter 保留活动采集、唤醒和锁定入口，平台保留文件授权及系统锁定事件。macOS 本地 Release 已启动，实际切库、取消及空闲锁定待用户验证。

锁定共用 Rust 会话撤销入口。解锁共用同一 Rust 密码尝试和精确回执交接，平台提供文件授权、回执交接所需的文件观察和撤销。新建使用独立 Rust 宿主，交接后进入正常选库和解锁流程。已实现，待用户验证。

条目查询、应用设置、自动备份位置的持久化，以及模板、字段显示和复制规则已收回 Rust。Flutter 维护表单与导航，设置窗口转发到共享控制器。当前平台实现和待验证项见逐页清单与进度。

macOS 单文件保存已接入正式打开、编辑、恢复及保存链路。KDBX 4.0/4.1 在 Rust 内选择版本规则并共用编解码和保存事务，保留原版本。Flutter 根据 Rust 能力显示分组标签输入。两版已通过合成跨客户端读写矩阵、写回故障注入和签名沙盒保存恢复验证。未知扩展继续服从已有保护，3.x 未接入。完整 F2 发布矩阵仍开放。

继续沿 Flutter 交互、Rust 业务、平台原子能力的边界推进。缺失能力保留明确的错误和 TODO；不可绕过文件授权、事务和撤销门禁。平台验证以用户要求为准，构建与启动记录不替代产品验收。

逐次实现与证据见 [进度记录](progress.md)。旧交接及旧「当前实现」汇总见 [历史交接](../archive/specification-history/AGENT_HANDOFF.md) 和 [2026-11-02 快照](../archive/specification-history/current-implementation.md)。
