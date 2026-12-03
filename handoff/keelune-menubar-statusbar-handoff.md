# Keelune 系统菜单栏与状态栏设计交接

## 当前状态

用户已确认设计范围和关窗行为。下一会话先更新[统一设计稿](../design/keelune-review.html)、[界面规范](../docs/ui.md)和[产品清单](../docs/product.md)。本次交接未实施设计改动。

## 已确认的五项决定

| 决定 | 约定 |
| --- | --- |
| 交付阶段 | 先评审设计稿与规范。评审通过后再改客户端。 |
| macOS 系统菜单栏 | 在设计稿和界面规范中列出菜单项与快捷键。标明各项命令何时可用。 |
| macOS 右上角常驻图标 | 点击图标展开原生菜单。首行显示当前库和锁定状态。菜单提供「打开主窗口」「生成密码」「锁定密码库」「设置…」「退出 Keelune」。 |
| 关闭主窗口 | `⌘W` 与红色关闭按钮遵循同一流程。有草稿时先按现有规则确认。获准关窗后立即锁库，进程继续驻留。用户可从常驻菜单重开主窗口。`⌘Q` 或「退出 Keelune」结束进程。 |
| 手机状态栏与桌面窗口底部 | 手机解锁页与工作区补齐顶部状态栏。桌面窗口内部采用方案 A。计数和分页留在列表底部。短时提示仍在窗口底部居中显示。 |

## 现状核对与整理要点

- **菜单层级。** 按「Keelune、文件、编辑、显示、窗口、帮助」整理。逐项核对锁定、可写、只读和编辑草稿状态。覆盖模态弹窗、外部修改及写入结果未知。输入框内保留文本撤销。菜单与快捷键共用命令状态。参见[原生菜单](../app/macos/Runner/Base.lproj/MainMenu.xib)、[工作区规则](../docs/features/dashboard.md)和[旧版菜单](../legacy/apps/desktop/macos/Runner/Base.lproj/MainMenu.xib)。旧版只供对照。当前原生菜单含拼写、替换、转换和朗读子菜单。
- **关窗与退出。** 先在产品清单第 2.6 节记录目标。草稿取消关闭或保存失败时，保留编辑窗口。关闭设置窗口只结束该窗口。桌面预览应可演示关窗、锁定、重开和退出。当前客户端在最后一个窗口关闭后退出。参见[原生应用代理](../app/macos/Runner/AppDelegate.swift#L14-L16)。
- **桌面预览。** 在桌面模式绘制系统菜单和常驻图标。建议放在 `#access-view .window` 与 `#workspace` 外。保留纯窗口模式 `?workspace` 和恢复演示的取景范围。核对现有 `#file-menu` 的命令仍可到达。截图时分别核对桌面全景和纯窗口边界。
- **手机预览。** 在手机模式下对齐设置页的时间与信号图标。底部手势指示区可复用设置页的安全区。检查抽屉、键盘和窄屏保存按钮的可达性。
- **设计令牌。** 保留 `H5_START`、`PRESETS_START`、`SETTINGS_START` 及对应结束标记。保留主题示例、`packs`、`linearActions` 和设置图标符号。修改设计稿后运行 `make quick`。其余门禁按[测试规则](../docs/testing.md)执行。参见[令牌生成器](../tools/gen_tokens.py)。
- **平台能力。** 本阶段只更新设计稿与文档。如需登记 `NSStatusItem` 能力，在[架构规范](../docs/architecture.md)中标记「计划新增」。后续实现时再同步[平台能力](../crates/keelune_platform/src/lib.rs)与[合约测试](../crates/keelune_platform/tests/contract.rs)。

## 工作区与规范

接手时运行 `git status --short` 和 `git diff`。此前设计稿、架构规范、规范索引和产品清单已有修改。另有自动填充文档和交接目录。保留已有工作。预览只用合成数据。仓库约定见 [AGENTS.md](../AGENTS.md)。

## 建议技能

- 本阶段使用 `flutter-cross-platform-uiux`。参见[技能说明](../.agents/skills/flutter-cross-platform-uiux/SKILL.md)与[平台交互指南](../.agents/skills/flutter-cross-platform-uiux/references/platform-and-interaction.md)。
- 客户端实施阶段按需使用 `codebase-design`、`tdd` 和 `code-review`。
