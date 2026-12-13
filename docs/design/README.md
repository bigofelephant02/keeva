# H5 设计稿说明

项目只维护一份统一 [H5 设计稿](../../design/keelune-review.html)。顶部提供六个页签：[设计标准](../../design/keelune-review.html#standards)、[打开与解锁](../../design/keelune-review.html#access)、[Dashboard 与条目编辑](../../design/keelune-review.html#dashboard)、[设置](../../design/keelune-review.html#settings)、[自动填充](../../design/keelune-review.html#autofill)、[安装器](../../design/keelune-review.html#installer)。

顶部外观栏可切换桌面、平板与[手机预览](../../design/keelune-review.html?device=phone#access)，并切换六套主题、四套图标与两种材质。「预览设置」位于产品窗口外，仅用合成样本模拟只读、读库失败与保存冲突，不进入正式产品。设计定稿后，数值写入 [tokens.json](../../design/tokens.json)，规则同步到 [UI 标准](../ui.md)，流程遵循 [规范索引](../README.md)。

## Dashboard 走查

| 入口 | 核对重点 |
| --- | --- |
| [解锁后的工作区](../../design/keelune-review.html#dashboard) | 初始选中态、多层分组树、搜索、标签筛选、回收站与恢复 |
| [条目编辑](../../design/keelune-review.html?edit#dashboard) | 模板切换、受保护字段、分组与标签、TOTP 预览、附件与保存 |
| [条目历史](../../design/keelune-review.html?history#dashboard) | 版本切换、旧字段复制、历史附件导出与单版本删除 |
| [纯窗口预览](../../design/keelune-review.html?workspace#dashboard) | 拖拽窗口宽度核对单栏、图标栏与展开三栏，以及[深色主题对比](../../design/keelune-review.html?workspace&theme=dark&palette=vibrant#dashboard) |

完整业务路径见 [Dashboard 业务设计](../features/dashboard.md)。

## 窗口、系统菜单与设置走查

| 入口 | 走查动作 |
| --- | --- |
| [桌面解锁页](../../design/keelune-review.html#access)、[工作区](../../design/keelune-review.html#dashboard)、[设置](../../design/keelune-review.html#settings) | 检查透明标题栏、交通灯避让、空白拖动区与常驻菜单图标。 |
| [手机解锁页](../../design/keelune-review.html?device=phone#access)、[工作区](../../design/keelune-review.html?device=phone#dashboard)、[设置](../../design/keelune-review.html?device=phone#settings) | 检查状态栏与底部手势安全区、抽屉导航、右上保存按钮与底部面板。 |
| [桌面工作区](../../design/keelune-review.html#dashboard) | 对照 [macOS 系统菜单](../ui.md#macos-系统菜单) 核对五组系统菜单（`Keelune`、`文件`、`编辑`、`显示`、`窗口`）与快捷键在只读、草稿、模态和外改冲突下的可用性。 |
| [条目编辑](../../design/keelune-review.html?edit#dashboard) | 修改字段后触发关窗或退出，核对「继续编辑 / 放弃修改 / 保存」焦点与锁库隐藏行为。 |
| [设置](../../design/keelune-review.html#settings) | 核对「应用 → 高级」中的诊断日志开关、导出、清除确认与自定义 Dropbox App Key 弹窗。 |

## Chrome 自动填充走查

打开 [自动填充页](../../design/keelune-review.html#autofill)，核对六类登录表单候选、跨域名确认、HTTPS 降级拦截、[设置配对确认](../../design/keelune-review.html#settings)、锁库唤起解锁及同源跨页接力。填写规则以 [产品清单 §12](../product.md#12-chrome-自动填充) 为准。

## 安装器走查

打开 [安装器页](../../design/keelune-review.html#installer)，切换 Windows 与 macOS，核对以下场景。原生可定制范围见[桌面安装器规范](../features/installer.md)。

| 场景 | 核对重点 |
| --- | --- |
| 首次安装 | Windows 启动范围选择、所有用户的前置 UAC、默认路径与附加项；macOS 固定路径与系统认证边界。 |
| 覆盖升级 | 保留目录与安装范围、不改密码库、旧清单归属核对。 |
| 运行中冲突 | 先保存并正常退出应用，再重试；不提供强制关闭。 |
| 卸载确认 | 明确移除对象，不删密码库与密钥文件，取消为安全默认项。 |

进度、授权与版本均为合成演示。macOS 卸载是独立流程示意，不属于原生 PKG 向导。H5 不能证明真实安装、系统授权或 Chrome 配对可用。
