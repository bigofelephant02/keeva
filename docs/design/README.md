# H5 设计稿

只维护一份 [H5 设计稿](../../design/keelune-review.html)。顶部有五个页签：[设计标准](../../design/keelune-review.html#standards)、[打开与解锁](../../design/keelune-review.html#access)、[Dashboard 与条目编辑](../../design/keelune-review.html#dashboard)、[设置](../../design/keelune-review.html#settings)、[自动填充](../../design/keelune-review.html#autofill)。应用与当前库共用「设置」页签。

各页共用顶部外观栏。可在此切换桌面、平板和手机预览，也可直接查看[手机上的打开与解锁页](../../design/keelune-review.html?device=phone#access)。外观栏提供六套配色、四套图标和两种材质。默认使用③ MingCute 柔润和高通透液态。在页面内可以评审浮窗、标签、生成器和回收站。预览控制不进入产品。

在统一 H5 中修改设计稿。将确认的决定同步到 [UI 标准](../ui.md)。实施时查阅[规范索引](../README.md)。原型使用合成内容，规则演示不可直接复制为 Flutter 业务实现。

H5 的浏览器效果用于设计评审，正式 Flutter 的窗口、输入和运行表现仍需另行核对。

## Dashboard 走查

| 从哪里开始 | 可以查看什么 |
| --- | --- |
| [解锁后的工作区](../../design/keelune-review.html#dashboard) | 初始选择、四层分组、搜索、标签、回收站和恢复 |
| [条目编辑](../../design/keelune-review.html?edit#dashboard) | 字段、所属分组、标签、附件和一次保存。回到列表点「新建」可看类型切换。 |
| [条目历史](../../design/keelune-review.html?history#dashboard) | 选择版本、查看旧字段和导出该版本的合成附件 |
| [纯窗口预览](../../design/keelune-review.html?workspace#dashboard) | 按窗口实际宽度查看单栏、图标栏和三栏。可对照[深色鲜艳配色](../../design/keelune-review.html?workspace&theme=dark&palette=vibrant#dashboard)。 |

「预览设置」位于产品窗口外。用它切换只读库、模拟列表读取失败或指定下次保存的结果。重新载入还原合成样本。

完整操作路径和异常处理见 [Dashboard 业务设计](../features/dashboard.md)。文字、焦点、命中区和反馈位置按 [UI 标准](../ui.md) 核对。

## 窗口、系统菜单与日志走查

| 从哪里开始 | 走查动作 |
| --- | --- |
| [桌面解锁页](../../design/keelune-review.html#access)、[工作区](../../design/keelune-review.html#dashboard)、[设置](../../design/keelune-review.html#settings) | 检查三个窗口的透明标题栏。检查交通灯、拖动区和控件的边界。桌面全景显示原生菜单和常驻图标。纯窗口预览只取窗口。 |
| [手机解锁页](../../design/keelune-review.html?device=phone#access)、[工作区](../../design/keelune-review.html?device=phone#dashboard)、[设置](../../design/keelune-review.html?device=phone#settings) | 检查时间、信号、电池和手势区。展开抽屉和编辑页。检查滚动、保存及底部按钮。 |
| [桌面工作区](../../design/keelune-review.html#dashboard) | 按[菜单状态](../ui.md#macos-系统菜单)核对六组命令和快捷键。分别检查只读、有草稿、模态和冲突。文本输入内核对撤销。 |
| [条目编辑](../../design/keelune-review.html?edit#dashboard) | 修改一个字段并请求关闭。先取消，再试保存失败、成功或放弃。放行后从常驻图标重开锁定窗口。检查设置窗口关闭和退出的区别。 |
| [设置](../../design/keelune-review.html#settings) | 在「应用 → 高级」的诊断日志检查默认关闭、开启、关闭后保留、导出、取消及确认清除。检查空态按钮和锁定时入口。仅使用合成日志。 |

## Chrome 自动填充走查

打开[自动填充页](../../design/keelune-review.html#autofill)。切换场景时使用合成账号和网页。

| 场景 | 走查动作 |
| --- | --- |
| 日常填充 | 切换下列六种登录表单。聚焦不同字段，打开 K 按钮，选择候选。 |
| 来源核对 | 查看目标网页与条目的来源。分别检查跨域名确认和 HTTPS 降级拦截。 |
| 启用与配对 | 进入[设置](../../design/keelune-review.html#settings)，启用自动填充。检查首次连接的允许和拒绝操作。 |
| 解锁续接 | 从锁定状态发起填充，解锁后重新选择候选。 |
| 连接状态及外观 | 检查应用未运行时的提示。客户端更改外观后检查扩展控件。断开时沿用上次值，首次未连接时使用默认外观和系统深浅色。 |

| 登录表单 | 核对结果 |
| --- | --- |
| 用户名和密码 | 选一次账号，填写两个可编辑字段。 |
| 用户名、密码和验证码 | 先填用户名和密码，再从验证码字段填码。 |
| 仅用户名 | 只填写用户名。 |
| 仅密码 | 只填写密码。 |
| 仅验证码 | 查看验证码卡片，核对填写和复制动作。 |
| 密码和验证码 | 先填密码，再从验证码字段填码。 |

在跨页演示中，先在用户名页选定账号。进入同源密码页，核对该账号位于候选首位。选定账号后进入验证码页。打开 K 按钮，查看该账号的验证码卡片和「切换账号」。完整填写范围见[产品清单 §12](../product.md#12-chrome-自动填充)。
