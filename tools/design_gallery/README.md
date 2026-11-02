# Keeplune 原生设计工作台

独立Flutter开发入口，使用原生macOS窗口，内容按窗口真实约束响应；没有WebView、H5页面、固定画布或手机框。正式应用不引用或打包本目录。

仅使用`packages/keeplune_ui`及Flutter，不启动Rust、不读取库/书签/钥匙串/剪贴板，不保存表单输入；复制按钮只展示反馈。请仅输入虚构内容。

## 运行

仓库根目录运行：

```sh
python3 scripts/run_design_gallery.py
```

它只构建并打开本目录的Release，不安装Applications，不构建密码库业务。

已构建后也可以直接打开：

```sh
open "tools/design_gallery/build/macos/Build/Products/Release/Keeplune Design.app"
```

运行输出：`/tmp/keeplune-design.stdout.log`及`/tmp/keeplune-design.stderr.log`。工作台是供本轮设计讨论的开发窗口；评审结束后正常退出并清理，不作为正式用户软件交付。

## 怎么看效果

1. 直接拖动窗口边缘。宽窗口显示章节/设置侧栏，窄窗口把入口收进菜单，内容持续使用实际剩余宽度。
2. 选择Tokens、组件、反馈，查看实际共享代码，而不是截图。
3. 页面样板包含解锁（正常/错误/失效）、详情及编辑。宽度足够时详情增加列表和侧栏；窄窗按单栏任务导航。
4. 切换桌面/iOS/Android尺寸预设。它只改变命中区、文字、行高、输入布局和必要图标，不改变窗口大小，不模拟设备安全区或软键盘。
5. 切换浅深色、增强对比和130%/160%文字。输入Profile切换不主动清空样板输入；切换章节时样例可重置。

当前实际运行的是macOS宿主，iOS/Android为共享组件的尺寸/交互预设。真实安全区、系统返回/手势、输入法、敏感输入和系统能力仍需后续原生平台实现，不能据此宣称真机支持。

设计规范见`docs/design/KEEPLUNE_DESIGN_LANGUAGE.md`。本轮不迁移正式产品，不运行Foundation/Rust或完整自动测试；由用户查看并反馈设计。

Token合同：`docs/design/KEEPLUNE_TOKENS.md`（0.4）。Token页按语义分组展示实际浅深/增强对比色板、文字、状态与几何。显示预设支持减少动效；独立开发工作台不代表正式产品或移动端已经验收。
