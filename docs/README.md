# Keelune 文档入口

先读根目录 [AGENTS.md](../AGENTS.md)，再按改动范围选择规范。

## 规范

| 文档 | 内容 |
| --- | --- |
| [产品清单](product.md) | 功能范围、实现状态与产品验收 |
| [架构边界](architecture.md) | 分层职责、平台原子能力清单与完成标准 |
| [UI 标准](ui.md)、[任务流程简化](ui.md#任务流程简化) | 视觉、控件、交互状态、保存与恢复 |
| [测试规则](testing.md) | 测试类型、准入条件与门禁 |

## 其他入口

| 文档 | 内容 |
| --- | --- |
| [仓库 README](../README.md)、[用户手册](user-guide.zh-CN.md) | 本地构建、运行与使用 |
| [解锁界面](features/unlock.md) | 打开与解锁的页面结构及状态 |
| [Dashboard 业务设计](features/dashboard.md) | 解锁后的浏览、编辑、回收站、历史与验收场景 |
| [自动填充设计](features/autofill.md) | Chrome 自动填充协议、网址匹配、状态机与分层接口 |
| [诊断日志设计](features/diagnostic-logging.md) | 本地记录、脱敏、轮转、导出和故障验证 |
| [Android 宿主设计](features/android-host.md) | Android 14+ 宿主规划、能力映射、SAF 边界与构建门禁 |
| [远端来源设计](features/remote-sources.md) | Dropbox 与 WebDAV 远端密码库架构、契约、实施切片与分层测试计划 |
| [窗口与安全区](ui.md#窗口与安全区)、[系统菜单](ui.md#macos-系统菜单)、[常驻菜单与关窗](ui.md#常驻菜单与关窗) | 桌面和手机走查、命令与快捷键状态、关窗和退出 |
| [统一 H5](../design/keelune-review.html)、[设计稿说明](design/README.md) | 跨页设计稿与走查路径 |
| [iOS 间距参考](design/ios-spacing.md) | 手机布局与间距的设计参考 |
| [Flutter 应用](../app/README.md) | 页面、共享控件、Rust 绑定与 macOS 宿主的接入位置 |

## 目录约定

| 位置 | 放置内容 |
| --- | --- |
| `docs/` 根目录 | 长期有效的跨功能规范及文档入口 |
| [docs/features/](features/) | 单个功能的业务与界面设计 |
| [docs/design/](design/) | 设计稿说明、设计参考与走查清单 |
| [docs/agents/](agents/) | 代理使用的议题、标签与领域文档约定 |
| `docs/adr/` | 架构决策记录。需要记录第一项决策时创建。 |
| 各包的 `README.md` | 本包职责、入口与接入方式。 |
| [design/](../design/) | 统一 H5 设计稿、设计令牌与品牌图 |
| `handoff/` | 用户要求交接材料时创建此目录 |
| [tools/](../tools/) | 开发、生成与检查脚本 |

新版 Rust 包包括 `keelune_core`、`keelune_facade` 和 `keelune_platform`。包文档随实际代码补充。

## 按改动范围审查

| 改动 | 审查重点 |
| --- | --- |
| 文档、工具配置 | 核对目标、内容、链接及受影响的入口。 |
| UI | 数值对照[设计令牌](../design/tokens.json)。已有页面用 `make shots` 评审截图。新界面先评审 H5 草图。使用项目 skill `flutter-cross-platform-uiux`，检查共享控件、受影响状态与正式入口。 |
| 业务与桥接 | 沿正式调用链找到 Rust 决定点。确认替换 UI 或增加平台后可复用流程。给出至少一个失败或撤销场景。 |
| 产品规则 | 先单独提交用户已批准的决定，再按 HEAD 中的决定实现。 |
