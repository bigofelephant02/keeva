# H5 设计稿

唯一现行入口是 [keelune-review.html](keelune-review.html)。同一文件包含设计标准、打开与解锁、Dashboard 与条目编辑；在相关页面继续评审浮窗、标签、生成器和回收站等状态。直接用现代浏览器打开，切换顶部页签；设计状态控制位于预览外层，不进入产品。

页面以已确认的当前交互为基线，2026-11-14 增加标准索引。后续在本文件修改，确认的决定同步 [UI 标准](../../dev/ui.md)，实施按 [规范索引](../../dev/index.md)。原型使用合成内容，规则演示不可直接复制为 Flutter 业务实现。

以下文件保留历史，不继续更新，也不作为现行设计基准：

- [dashboard.html](dashboard.html)：早期 Dashboard 比例稿。
- [dashboard-navigation-review.html](dashboard-navigation-review.html)：早期导航和条目编辑评审。

H5 的浏览器效果用于设计评审，正式 Flutter 的窗口、输入和运行表现仍需另行核对。

## Dashboard 走查

| 从哪里开始 | 可以查看什么 |
| --- | --- |
| [解锁后的工作区](keelune-review.html#dashboard) | 初始选择、四层分组、搜索、标签、回收站和恢复 |
| [条目编辑](keelune-review.html?edit#dashboard) | 字段、所属分组、标签、附件和一次保存。回到列表点「新建」可看类型切换。 |
| [条目历史](keelune-review.html?history#dashboard) | 选择版本、查看旧字段和导出该版本的合成附件 |
| [纯窗口预览](keelune-review.html?workspace#dashboard) | 按窗口实际宽度查看单栏、图标栏和三栏。可对照[深色鲜艳配色](keelune-review.html?workspace&theme=dark&palette=vibrant#dashboard)。 |

「预览设置」位于产品窗口外。用它切换只读库、模拟列表读取失败或指定下次保存的结果。重新载入还原合成样本。

完整操作路径和异常处理见 [Dashboard 业务设计](../../dev/dashboard.md)。文字、焦点、命中区和反馈位置按 [UI 标准](../../dev/ui.md) 核对。
