# Keelune 设计稿

这是独立的 Flutter 设计预览入口。页面使用真实窗口约束与合成内容；不连接密码库、书签、钥匙串或剪贴板，不进入正式应用包。

在 macOS 或 Linux 上，从仓库根目录启动：

```sh
python3 scripts/run_design_gallery.py
```

Linux 使用 Flutter 原生 GTK 窗口。需要仓库固定版本的 Flutter 和 Clang、CMake、Ninja、pkg-config、GTK 3 开发文件。使用本机的用户级 FVM 安装时，可用以下命令指定 SDK 和包缓存的位置：

```sh
PATH="$HOME/.local/bin:$PATH" \
FVM_CACHE_PATH="$HOME/.local/share/fvm" \
PUB_CACHE="$HOME/.local/share/keelune/pub-cache" \
python3 scripts/run_design_gallery.py
```

Linux 启动日志保存在 `tools/design_gallery/build/linux/<架构>/release/`。在窗口中正常关闭即可结束预览。

设计方向见 `docs/design/KEEPLUNE_UI_GUIDE.md`，工作顺序见 `docs/design/FLUTTER_DESIGN_HANDOFF.md`。预览 Profile 只用于比较共享组件在不同尺寸与输入方式下的表现；平台能力和实际设备效果需另行验证。

应用图标源稿位于 `assets/design-preview-icon.svg`，macOS 使用同一源稿导出的 AppIcon 尺寸。
