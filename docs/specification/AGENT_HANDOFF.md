# 开发交接

开始前读 [AGENTS.md](../../AGENTS.md) 和 [V1 规格](Keelune_V1_SPEC.md)。按任务查 [架构边界](architecture-boundaries.md)、[交互规则](interaction-simplification.md) 或 [UI 指南](../design/KEEPLUNE_UI_GUIDE.md)。实现状态看 [逐页与平台能力清单](platform-interface-migration.md)，发布验收看 [开放任务](TASKS.md)。

当前接续重点是 Android 欢迎页到解锁的闭环。共享 Flutter 页面和 Rust 认证已在用，Android 原生遮蔽输入与恢复目录读取已接入。包含这两项的 Release APK 已在 API 37 模拟器启动，主密码输入和完整普通解锁仍待用户验证。欢迎页的仅新建目标授权待接入，恢复续存和 SAF 安全回写也是独立缺口。

Dashboard 侧栏收放、只读收藏和列表分段已按 [确认稿](../design/reference/dashboard-navigation-review.html) 实现到共享 Flutter，待用户验证。详见 [设计交接](../design/FLUTTER_DESIGN_HANDOFF.md)。

Dashboard 后续修复调整了共享排序菜单、压缩了侧栏身份区，并把标签筛选改为从当前库已有标签中选择。目录从 Rust 会话读取，待用户验证。

macOS 普通打开自动复用已有、仍指向所选文件的目录授权。Flutter 由 Rust 会话确认可保存后才启用编辑，并显示只读原因。已实现，待用户验证。首次仅选文件的写回仍需在合成 KDBX 上验证安全替换、外部修改冲突、故障恢复和独立客户端重开，再按 F2 放行。

普通选库已改为在发布当前来源前检查同一文件的实际读写打开能力。检查结果不跨打开保存。本地 macOS Release 已编译，单文件安全写回仍待 F2。

单文件原子替换已在签名沙盒合成探针中验证。替换后若进程在书签刷新前终止，现有严格入口会拒绝旧书签。探针验证同一路径且系统作用域仍有效时可以刷新并重新读写。正式接续需在 Rust 复用加密草稿、冲突判断和撤销门禁，校验冷启动访问与恢复后再通过 F2 放行；当前应用仍走目录保存事务。

继续沿 Flutter 交互、Rust 业务、平台原子能力的边界推进。缺失能力保留明确的错误和 TODO；不可绕过文件授权、事务和撤销门禁。平台验证以用户要求为准，构建与启动记录不替代产品验收。

逐次实现与证据见 [进度记录](progress.md)。旧交接及旧「当前实现」汇总见 [历史交接](../archive/specification-history/AGENT_HANDOFF.md) 和 [2026-11-02 快照](../archive/specification-history/current-implementation.md)。
