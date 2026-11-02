# Keeplune 原生设计工作台

独立Flutter开发入口，使用原生macOS窗口，内容按窗口真实约束响应；不使用WebView或H5；手机预览限制宽度，桌面预览随窗口适配。正式应用不引用或打包本目录。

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

1. 默认进入“体验”，使用搜索、选择、收藏、编辑、完成和锁定体验完整任务流。
2. 顶部切换“组件”“反馈”“规范”；章节保持独立状态，来回切换不丢弃编辑。
3. 顶部切换桌面/iOS/Android。桌面铺满可用空间，手机预览上限390逻辑像素，同时切换字体与密度；不会改变原生窗口尺寸。
4. 明暗按钮直接切换外观；字号缩放、动态色增强对比、减少动效集中在预览设置。
5. 主色固定为靛蓝#4F5BD5，Fidelity生成动态角色，中性背景。换色实验不再占据工厂入口。

当前实际运行的是macOS宿主，iOS/Android为共享组件的尺寸/交互预设。真实安全区、系统返回/手势、输入法、敏感输入和系统能力仍需后续原生平台实现，不能据此宣称真机支持。

设计规范见`docs/design/KEEPLUNE_DESIGN_LANGUAGE.md`。本轮不迁移正式产品，不运行Foundation/Rust或完整自动测试；由用户查看并反馈设计。

Token合同：`docs/design/KEEPLUNE_TOKENS.md`（0.9）。Token页按语义分组展示实际浅深/增强对比色板、文字、状态与几何。显示预设支持减少动效；独立开发工作台不代表正式产品或移动端已经验收。
