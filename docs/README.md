# Keelune 文档入口

开工前先读根目录 [AGENTS.md](../AGENTS.md)，再按改动范围查阅对应规范。

## 核心规范

| 文档 | 内容 |
| --- | --- |
| [产品清单](product.md) | 产品范围、支持平台、功能状态与读写不变量 |
| [架构边界](architecture.md) | 分层职责、32 项平台原子能力清单、共享传输与系统服务边界 |
| [UI 标准](ui.md)、[任务流程简化](ui.md#任务流程简化) | 设计令牌规则、共享组件入口、跨端排版与交互状态 |
| [测试规则](testing.md) | 允许的测试类型、准入条件、全部 30 个 Makefile 门禁与本地签名 |

## 功能设计与使用入口

| 文档 | 内容 |
| --- | --- |
| [仓库 README](../README.md)、[中文 README](../README.zh-CN.md)、[用户指南](user-guide.zh-CN.md) | 快速起步、日常使用、自动填充启用与安装包升级卸载 |
| [Flutter 应用说明](../app/README.md) | Flutter 目录分层、平台通道、macOS 与 Android 宿主接入位置 |
| [统一 H5](../design/keelune-review.html)、[设计稿说明](design/README.md) | 跨页交互设计基线与走查路径 |
| [解锁界面](features/unlock.md) | 打开、解锁、恢复卡片与状态流转 |
| [Dashboard 业务设计](features/dashboard.md) | 浏览、搜索、编辑、分组、回收站与条目历史 |
| [Chrome 自动填充设计](features/autofill.md) | Native Messaging 配对、加密协议、网址匹配与同源接力 |
| [Android 宿主设计](features/android-host.md) | Android 14+ 能力映射、SAF 非原子写入边界与 Keystore 封装 |
| [桌面菜单规范](features/desktop-menus.md) | macOS 顶层菜单、跨端托盘、命令可见性与快捷键 |
| [Windows 宿主设计](features/windows-host.md) | Windows 11 接入计划、文件/安全存储/IPC 边界、分阶段实现与待验收清单 |
| [桌面安装器规范](features/installer.md) | Windows Inno Setup 与 macOS PKG 的视觉、文案、交互、安装范围与系统登记 |
| [Android 自动填充设计](features/android-autofill.md) | `AutofillService`、`CredentialProviderService` 与两阶段释放契约 |
| [远端来源设计](features/remote-sources.md) | Dropbox 与 WebDAV 传输层、条件写入与离线只读缓存 |
| [诊断日志设计](features/diagnostic-logging.md) | 本机脱敏事件白名单、文件轮转、导出与清除 |

## 目录职责

| 位置 | 内容 |
| --- | --- |
| `docs/` 根目录 | 跨功能长期规范与用户指南 |
| [docs/features/](features/) | 单项功能的业务契约与详细设计 |
| [docs/design/](design/) | 统一 H5 设计稿结构与走查清单 |
| [design/](../design/) | 统一 H5 源文件、设计令牌 [tokens.json](../design/tokens.json) 与品牌图形 |
| [handoff/](../handoff/) | 人工验收步骤与跨会话交接文档 |
| [tools/](../tools/) | 令牌生成、架构检查、UI 检查与打包签名脚本 |

## 按改动范围审查

| 改动范围 | 审查重点 |
| --- | --- |
| 文档与工具配置 | 核对代码事实源、相对链接、32 项能力名与 30 个 Makefile 目标。 |
| UI 与共享组件 | 数值只从 [tokens.json](../design/tokens.json) 生成；新界面先评 H5，已有页面跑 `make shots`；按 [ui-parity.md](../.agents/skills/keelune-mode/playbooks/ui-parity.md) 检查共享组件、响应式断点与焦点返回。 |
| 业务、桥接与平台 | 沿完整调用链定位 Rust 决策点；确认换 UI 或加平台可复用同一流程；至少覆盖一个失败或撤销场景。 |
| 产品规则 | 先更新规范并经用户确认，再按确认的契约实现与测试。 |
