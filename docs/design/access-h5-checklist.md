# 欢迎页与解锁页 H5 对照清单

对照源：[H5 access-view](../../design/keelune-review.html#access)。
证据：交互测试 [access_interaction_test.dart](../../app/test/access_interaction_test.dart)（下称 T），评审截图 [access_shots_test.dart](../../app/test_shots/access_shots_test.dart)（下称 S，`make shots` 生成 `target/shots/access-<名>-<主题>.png`，主题为 light / dark / hc-light / harmony-light）。

状态：✅ 已覆盖；≠ 有意差异（写明原因）；— 不适用。标「待验收」的行不沿用旧设计的验收结果。

## 1. 界面与状态

| H5 | Flutter | 证据 | 状态 |
|---|---|---|---|
| 欢迎（无最近库）：实色「打开密码库」，主题容器色「新建密码库」 | 使用 Material 3 实色和主题容器色按钮 | T「首次打开没有库」；S `welcome-empty` | 待验收 |
| 启动时选中最近使用的库，保持锁定 | Rust 保留上次使用的库，启动时检查文件 | 验证选择 A、换到 B 后重启选择 B、原文件失效时保留 B | 待验收 |
| 启动恢复 loading「正在打开上次使用的密码库…」（纯文字，无转圈） | 同 | T「启动恢复：读文件期间显示加载」「读完进入解锁」「启动加载无转圈」；S `startup-loading` | ✅ |
| 解锁（lock）：实色「解锁」，主题容器色「使用 Touch ID 解锁」 | Rust 提供快速解锁动作。按钮、选择器和输入框不使用阴影 | T「从菜单选库后，解锁提交所选库」；S `unlock`、`unlock-quick` | 待验收 |
| 解锁（readonly）：当前库只读，菜单收起 | 同 | S `unlock-current-read-only`（对照 H5 `readonly`） | ✅ |
| 选库、锁定、空提交或恢复成功后聚焦主密码框 | 进入可解锁的页面时聚焦主密码框。H5 直接切换部分预览场景不移动焦点 | T「从菜单选库后，解锁提交所选库，焦点回到密码框」「空密码：Rust 返回字段错误，焦点留在密码框」「权限恢复页允许切换库，随后恢复主密码输入」；S `unlock-wrong-password`、`open-rejected` | ≠ 部分截图入口的焦点不同 |
| 解锁中（busy）：按钮内转圈「正在解锁」，禁用输入与切换 | 同。只有恢复状态才用恢复卡片替换表单 | T「解锁中：显示进度，禁用密码框和库切换」；S `unlock-busy` | ✅ |
| 已解锁（opened）：H5 仅示意「锁定密码库」按钮 | 进入 Dashboard，锁定在侧栏底部 | Dashboard 测试 | ≠ H5 预览只演示状态切换 |
| 新建（create）：在确认主密码下显示「主密码无法找回，忘记后将无法打开这个密码库。」不设勾选 | 实色「选择位置并创建」，中性「取消」。长提示可换行 | T「新建：…」「手机窄屏放大文字时无法找回提示可换行，仍可取消新建」；S `create`、`create-phone-text130` | 待验收 |
| 缺少权限（`permission-denied`）：橙色恢复卡片，完整文件名可换行，实色「选择原文件…」 | 隐藏解锁表单。保留库选择器以切换库。Rust 提供重新授权动作 | T「权限恢复页允许切换库，随后恢复主密码输入」；S `unlock-unavailable-permission` | 待验收 |
| 文件找不到或无法读取（`not-found`、`lost`）：错误容器色恢复卡片。按钮纵排：实色「重试」，主题容器色「重新选择…」 | 隐藏解锁表单。Rust 用记录的路径重试。不提供重试时，「重新选择…」为实色主按钮 | T「当前库失效：Rust 给出重试时可重试，提交重试意图」「当前库失效且没有重试动作：重新选择是主按钮」「找不到文件：显示重试，顺序与 Rust 一致」「文件无法读取：显示原因和恢复操作，不显示解锁表单」；S `unlock-unavailable` | 待验收 |

## 2. 提示与报错（原位 / 浮动）

| H5 文案 | 位置 | 证据 | 状态 |
|---|---|---|---|
| 请输入主密码。 | 原位 | T「空密码：不提交解锁」；S `unlock-empty-password` | ✅ |
| 请检查主密码和密钥文件。密码库文件也可能已更改。 | 原位。错误边框和聚焦描边用错误色 | T「提交解锁即清空密码框（H5 submit 清空 value），错误提示保留」；S `unlock-wrong-password` | 待验收 |
| 当前库找不到、无法读取或需要重新授权。具体文案见恢复场景 | 恢复卡片。解锁请求失败另用浮动提示 | T「解锁时文件失效：浮动提示，不报成密码错误」；S `unlock-lost`、`unlock-unavailable`、`unlock-unavailable-permission` | 待验收 |
| 没有权限读取所选密码库。 | 浮动 | S `open-rejected` | ✅ |
| 所选文件不是可读取的密码库。 | 浮动 | 文案已对齐（字符串核对） | ✅ |
| 所选密码库超过可处理的大小。 | 浮动 | 文案已对齐（字符串核对） | ✅ |
| 快速解锁失效 / 不可用（取消不提示） | 浮动 | T「快速解锁：已配置显示按钮…点击提交快速解锁意图」；S `unlock-quick`；Rust 流程测试 quick_unlock.rs | ✅ 见 §7 |

## 3. 最近菜单

| H5 | 证据 | 状态 |
|---|---|---|
| 选择器收起用中性填充，展开用主题容器色，左侧库图标随恢复状态配色。键盘焦点用描边 | T「选库按钮收起和展开使用配对颜色」；S `unlock`、`unlock-menu`、`unlock-unavailable-permission` | 待验收 |
| 收在触发按钮下的浮层，头部「最近打开」+ 个数 | T「最近列表收在菜单里」「最近列表头部显示个数」；S `unlock-menu` | ✅ |
| 行只显示库名（`identity` 仅 strong） | S `unlock-menu`、`unlock-menu-same-name` | ✅ |
| 同名库：行内不区分，靠 ⓘ 区分 | S `unlock-menu-same-name` | ✅ |
| 悬停提示目录/文件名 | Flutter 额外提供 Tooltip | ≠ 便于区分同名库，H5 无 |
| row-status：只读 apricot 色块、不可用 rose 色块；可编辑不标 | T「最近列表状态为色块」「只读库：最近列表标「只读」」；S `unlock-menu-status`、`unlock-menu-read-only` | ✅ |
| 当前库：状态在前、勾选在后，同时显示 | T「当前库只读：状态与勾选同时显示」「当前库失效：…同时标」；S `unlock-menu-current-read-only` | ✅ |
| 失效库名 muted | T「最近列表状态为色块，失效库名置灰」 | ✅ |
| 行底色 `--row-fill`：按 id 散列取 rose / mint / apricot，与 surface 65% 混合；当前库 `--selection`；行间距 4 | T「最近行按 id 散列着色，当前库用选中色」 | ✅ |
| 行悬停底色 88% 混合；当前库悬停仍为选中色 | T「最近行悬停加深为 88% 混合，当前库保持选中色」 | ✅ |
| 长路径截断 | S `unlock-menu-long-path` | ✅ |
| 移除（圆圈减号），不改变当前库，焦点落到相邻行 | T「菜单里移除库」 | ✅ |
| 「打开其他密码库…」「新建密码库」 | T「首次打开没有库」等；S `unlock-menu` | ✅ |
| 限高 350，放不下在菜单内滚动 | 实现 `_menuMax`；S `unlock-menu` | ✅ |
| 键盘：焦点落当前库，↑↓ Home End，Esc 关闭并还焦点 | T「最近菜单键盘…」 | ✅ |
| 点外部关闭 | T「最近菜单：点外部关闭」 | ✅ |
| aria-label「最近打开的密码库」 | T「最近菜单有无障碍标签」 | ✅ |

## 4. 浮层与对话框

| H5 | 证据 | 状态 |
|---|---|---|
| ⓘ 库信息浮层：文件、目录、KDBX 版本，Esc / 外部点击关闭 | T「ⓘ 打开库信息浮层」；S `unlock-info-panel` | ✅ |
| 版本未知标「未知」 | T「ⓘ 版本未知时标为未知」 | ✅ |
| `#picker`「模拟系统选文件」对话框（含 ≤560 时 48 行高） | Flutter 用系统打开面板 | — H5 页脚注明仅用于演示系统返回结果 |

## 5. 响应式断点

| H5 | 证据 | 状态 |
|---|---|---|
| 桌面：`.window` padding 48/24，输入框 42 | T「宽屏：密码框为 H5 桌面高度 42」 | ✅ |
| ≤560：padding 32/16 | T「窄屏 ≤560：表单左右留 16」 | ✅ |
| ≤560：输入框、按钮、选库触发、最近行、ⓘ/× 触控 44 | T「窄屏 ≤560：控件与最近行为 44 触控高度」；S `unlock-narrow`、`unlock-menu-narrow`、`unlock-menu-narrow-full`；T「窄屏矮窗口：最近菜单按 44 高操作行限高…」 | ✅ |
| 窗口较矮：可滚动不溢出（Flutter 补充） | T「矮窗口：内容可滚动，不溢出」 | ✅ |
| prefers-reduced-motion：转圈静止 | T「减少动态效果：解锁转圈静止」（H5 转圈仅在解锁按钮内） | ✅ |

## 6. 主题

| 主题 | 依据 | 状态 |
|---|---|---|
| light | H5 `:scope` | ✅ 每个 S 均出 light |
| dark | H5 `[data-theme=dark]` | ✅ 每个 S 均出 dark |
| hc-light | H5 访问页只有浅色和深色。按 [ui.md](../ui.md) 色彩角色表的 WCAG AA（≥4.5:1）核对 Flutter 的前景和背景 | ≠ H5 不提供增强对比度。原状态色块的对比度：只读 6.59、不可用 6.65。新配色待验收 |

## 7. 平台能力

| 能力 | 界面 | [产品清单](../product.md#25-快速解锁) |
|---|---|---|
| 快速解锁（Keychain / Touch ID） | 仅「已配置」时显示「使用 Touch ID 解锁」，点击由 Rust 读 Keychain（系统弹出 Touch ID）后解锁；主密码入口保留；开启/关闭在应用设置窗口（⌘,） | §2.5「已接入，本机 Touch ID 已验收（2026-11-28）」 |

## 8. 待办

- ~~hc-light 是否需要强于 light 的专用色值~~：2026-11-28 用户确认保持与 light 同值，按 WCAG AA 验收。
- ~~旧版截图与 H5 逐张并排目视对照~~：旧版核对 26 组（宽屏 12 场景与窄屏 `many`，各浅色和深色）。本轮改动的场景见上表「待验收」。
