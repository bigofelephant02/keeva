# Keeplune 设计稿

这是独立的 Flutter 设计预览入口。页面使用真实窗口约束与合成内容；不连接密码库、书签、钥匙串或剪贴板，不进入正式应用包。

从仓库根目录启动：

```sh
python3 scripts/run_design_gallery.py
```

设计方向见 `docs/design/KEEPLUNE_UI_GUIDE.md`，工作顺序见 `docs/design/FLUTTER_DESIGN_HANDOFF.md`。预览 Profile 只用于比较共享组件在不同尺寸与输入方式下的表现；平台能力和实际设备效果需另行验证。

应用图标源稿位于 `assets/design-preview-icon.svg`，macOS 使用同一源稿导出的 AppIcon 尺寸。
