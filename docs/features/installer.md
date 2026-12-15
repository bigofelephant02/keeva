# 桌面安装器设计

[交互设计稿](../../design/keeva-review.html#installer)负责画面与流程。本页记录目标与现行实现边界；产品展示名为 Keeva，无中文副名。共享事实源与生成器位于 [spec.json](../../installer/spec.json) 与 `tools/installer/`，双端打包与自动化契约校验已接入（`make package-macos`、`make test-package-macos`、`make package-windows`、`make test-package-windows`），真实系统安装、升级、签名公证与 Windows 实机编包保留人工验收（见 [安装器实机验收清单](../../handoff/installer-manual-acceptance.md)）。全仓迁移见[改名交接](../../handoff/rename-keelune-to-keeva.md)。

## 1. 设计准则

- 用品牌图形、留白与状态表达，不用说明书填满页面。
- 正常页面只留标题、必要选择与主动作。
- Windows 默认一键安装，自定义按需展开。
- 正常 UI 无版本、架构徽章、Chrome 或协议连接标签、开关。后台架构与包元数据版本保留。
- 冲突先保存并正常退出，不强杀；卸载保留密码库与密钥。
- 完成后不默认启动。焦点、取消与重试遵循[UI 标准](../ui.md)。

| 区域 | 设计 |
| --- | --- |
| 品牌区 | `surface` 到 `container` 柔和渐变，双柔光透明度为 `0.12` 与 `0.10`；悬浮标记，无白色卡片、轨道装饰、口号或功能清单。 |
| 内容区 | 单一阅读轴；只保留标题、必要目标与选择。 |
| 操作区 | 一个主动作，次动作低强调；位置不随正文变化。 |
| 状态区 | 完成仅留完成标记、标题与目标；冲突与卸载保留必要提示。 |

品牌侧幅与 HTML 内容可定制。原生框架、UAC 与 macOS 认证不重绘；H5 授权浮层只表达时序。

## 2. 页面与动作

| 页面 | 画面重点 | 文案 | 动作 |
| --- | --- | --- | --- |
| Windows 范围 | 两张选择卡，默认当前用户并提示「推荐」 | 仅为我安装 / 为所有用户安装 | 继续 |
| Windows 欢迎 | 仅品牌、标题与范围；第二说明标签为空 | 安装 Keeva | 安装 / 自定义位置… |
| Windows 自定义 | 仅路径、路径复位与桌面快捷方式 | 安装选项 | 返回 / 安装 |
| macOS 介绍 | 仅标题、应用程序与固定目标路径 | 安装 Keeva | 返回禁用 / 继续 |
| macOS 安装类型 | 原生空间摘要，固定启动宗卷 | 点按“安装”以执行标准安装。 | 返回 / 安装 |
| 进度 | 原生进度与阶段提示 | 正在安装 | 等待自动完成 |
| Windows 完成 | 完成标记，无版本徽章 | 安装完成；升级为更新完成 | 完成 |
| macOS 摘要 | 仅完成标记、标题、应用程序与目标路径 | 安装完成 | 返回禁用 / 关闭 |
| 升级 | 保留目标与范围，不展示旧新版本 | 更新 Keeva | 更新 |
| Windows 冲突 | 提示退出，不强杀应用 | Keeva 正在运行 / 退出后重试 | 取消 / 重试 |
| Windows 跨范围冲突 | 阻断安装，不静默搬迁 | 已安装其他范围的 Keeva，请先卸载后重试。 | 关闭 |
| macOS 冲突 | 原生失败摘要；脚本输出运行状态 | Keeva 正在运行：退出后重试 | 返回禁用 / 关闭 |
| macOS 取消授权 | 原生失败摘要 | 你需要有管理权限才能安装此软件。 | 返回禁用 / 关闭 |
| 卸载 | 移除对象与保库提示 | 保留本地密码库数据 | 取消 / 卸载 |

桌面快捷方式默认关闭。安装与卸载静默登记或清理系统关联。Chrome 或扩展未安装不影响登记；登记不等于安装扩展或完成配对。

## 3. 平台实现速查

### Windows

| 项目 | 决定 |
| --- | --- |
| 框架 | Inno Setup 6.6+；`WizardStyle=modern dynamic`；模板与打包脚本位于 [tools/windows/](../../tools/windows)，强制校验工具版本 `>= 6.6.0`。 |
| 范围 | `PrivilegesRequired=lowest`、`PrivilegesRequiredOverridesAllowed=dialog commandline`。默认当前用户；所有用户先经 UAC，再进向导；并支持 `/ALLUSERS` 与 `/CURRENTUSER`。 |
| 当前用户 | `%LocalAppData%\Programs\Keeva`；HKCU。 |
| 所有用户 | 系统 Program Files 下的 Keeva；HKLM，明确 64 位视图。 |
| 位置与升级 | 主程序、助手、DLL 与 `data/` 同目录；保留范围、位置与快捷方式选择。跨范围须先卸载，不能静默搬迁。 |
| 品牌素材 | `WizardImageFile` 164×314、`WizardSmallImageFile` 55×55；浅深与高 DPI 两套。侧幅标记居中，设计尺寸 96 px；沿用柔和渐变与双柔光。H5 不替代原生裁切验收。 |
| 前台文案 | `WelcomeLabel2` 为空；升级标题为「更新 Keeva」，完成标题分别为「安装完成」与「更新完成」。正常 UI 无版本或架构徽章；后台元数据不变。 |
| 发行 | 仅 Inno Setup 安装器，无证书；附 `SHA256SUMS.txt`。不分发自签名根证书，不改根 README。 |
| 信任边界 | [现行管道](../../app/windows/runner/local_ipc_transport.cpp)未签名态核对 SID、同目录与文件名，不保证发布者身份或同用户防替换。未来可信签名要求主程序与助手使用同一叶证书。 |
| 依赖 | 按架构检测官方 VC++ 运行库。缺失时安装或引导；可能需要额外 UAC，不卸载共享运行库。 |

### macOS

| 项目 | 决定 |
| --- | --- |
| 框架 | 在[现行组件包](../../tools/macos/package.py)外封装 `productbuild` Distribution PKG。 |
| 位置 | 固定 `/Applications/Keeva.app`；`BundleIsRelocatable=false`、`rootVolumeOnly="true"`，仅允许启动宗卷。省略 `<domains>`，不启用多域选择。 |
| 品牌素材 | 浅/深色 RGBA 背景；原生左幅宽 172 pt，右区透明。悬浮标记为 72 pt，中心 y=300 pt，位于 174 pt 原生步骤区下方，不覆盖「摘要」；提供 Retina 素材。左幅沿用柔和渐变与双柔光，无白色卡片或轨道装饰。 |
| 介绍与摘要 | HTML 内边距为 `28px 24px`；标题为 `24px / 600`，下方间距 `20px`；目标标签为 `13px / 500`，路径为 `12px`。目标区要求 `10px` 圆角与 `1px outline` 完整边框；完成标记为 `16px / 600`、`10px` 圆角，下方间距 `16px`。正文继承系统浅/深色文字。介绍仅留「安装 Keeva」、应用程序与目标路径；摘要仅留完成标记、「安装完成」与相同目标。移除架构、版本、介绍与完成说明段、尾部版本；包元数据版本不变。 |
| HTML 渲染边界 | Installer 通过 `NSAttributedString` 渲染 HTML。表格、间距、完整边框与圆角须在真实 Installer 窗口验收；CSS 声明不证明圆角生效，不能声称与 H5 等价。 |
| 系统边界 | 省略 `<domains>` 并设置 `rootVolumeOnly="true"`，退出多域选择模式，避免只有一个可用范围却显示三行选项。目的宗卷仅保留在步骤栏；介绍继续直接进入安装类型，目标固定为启动宗卷。`installer -dominfo` 为空且 `installer -volinfo` 仅列 `/`，只证明包的域与宗卷配置，不证明真实窗口跳页。跳页、按钮与三行选项消失须在真实 Installer 窗口另验。认证、标准页面、按钮和错误摘要由 Installer 决定，不重绘。取消授权或安装脚本失败进入摘要，返回禁用，关闭后重新运行。保留现有签名门禁。 |
| 升级 | 原位更新；旧用户级 Chrome 清单先核对归属，不删除其他用户的登记。 |
| 卸载 | [独立卸载脚本](../../tools/macos/uninstall.sh)，不是 PKG 页面；执行前取得授权。 |

### 登记与清理

原生宿主使用 `keeva://` 与 `tech.taicheng.keeva`。安装器登记仍需实机验收。

| 对象 | 目标契约 |
| --- | --- |
| 网页授权 | Windows 的 `Software\Classes\keeva` 指向已安装主程序；Dropbox 返回 `keeva://auth/dropbox`。 |
| Chrome 主机 | `tech.taicheng.keeva`；助手绝对路径；`type=stdio`；来源 `chrome-extension://ilbggiplepcnckedpafmnenhdgjobpab/`。 |
| 清单位置 | Windows 对应范围的 `Software\Google\Chrome\NativeMessagingHosts`；macOS 系统级路径沿用[清单实现](../../tools/macos/chrome_host.py)。 |
| 卸载归属 | 仅移除本安装拥有的程序与登记；保留密码库、密钥、应用数据、凭据与浏览器扩展。 |

## 4. 发布验收

- 分别核验 x64 / arm64 架构、文件、版本、依赖与 SHA-256。
- 在干净系统验证双范围、UAC 拒绝、运行库与中文路径。
- 验证无 Chrome、无扩展时登记；升级、跨范围阻断与失败恢复。
- 验证运行中草稿、卸载归属及密码库、密钥保留。
- 完成整体改名后，验收真实 Chrome 配对及新协议冷启动、重复回调。
- 核对正常 UI 无连接标签或开关；验收焦点、浅深色、高对比与缩放。只用合成库；门禁见[测试规则](../testing.md)。
