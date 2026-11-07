# ADR 073：本地 Mac 安装镜像

日期：2026-10-25。状态：安装包构建与隔离启动完成，完整产品目标未完成。

## 产物

新增内部 scripts/package_macos.py：先检查正式构建应用没有运行，调用现有 Release 构建与签名，验证 Keeplune 名称／正式标识、arm64、沙盒及禁用调试附加。源应用逐文件散列及符号链接清单，在最终只读挂载镜像中逐项核对，随后再次严格验证签名。镜像通过 hdiutil 校验才发布。输出为 target/distribution/Keeplune-0.1.0-arm64.dmg，附中文使用说明和校验元数据；不提交构建产物。

镜像只含 Keeplune.app、指向 /Applications 的安装链接，以及隐藏的背景与 Finder 布局元数据。开发依赖 ds-store 1.3.3／mac-alias 2.2.3 仅在 target 的独立环境；SVG和打包脚本不进入用户应用。双分辨率 TIFF 背景由自有 SVG 生成，无 Finder 脚本或系统偏好修改。输出已有同名镜像时拒绝覆盖；卸载失败保留工作目录，避免递归删除仍挂载的卷。

## 验证与限制

最终镜像 29 个应用文件／链接逐项一致，签名、沙盒、资源排除通过；未发现固定合成凭据、独立验证应用名或本地证明记录标记。主程序、App与FlutterMacOS framework的最低构建目标均为12.0；当前只实测本机系统，不把构建目标当作所有旧系统实机证据。

第一次在现有 Finder 窗口导航时沿用原视图，背景没有出现；补齐标准布局字段后，以卷的“在新窗口中打开”完成观察，最终高清镜像实际显示安装文字／箭头／图标，隐藏工具栏且尺寸正确。别把现有窗口导航视图等同于独立镜像打开效果。最终界面截图在 target/distribution，仅作为安装外观预览。

实际从最终镜像复制应用到独立目录，先确认 App.framework 字节一致，再仅修改外层应用名称／标识和可执行文件名并重新签名，以独立容器启动。完成欢迎页、固定合成库打开／认证、详情及新辅助按钮名称、手动锁定回欢迎页、菜单退出；未读取／复制秘密字段，合成原库密文不变。未将正式标识应用安装到 /Applications 或替换用户实例，因此不把此证据表述为正式标识安装后的全流程验收。

本地 ad-hoc 签名，不是 Developer ID 或 Apple 公证；带下载隔离属性的 Gatekeeper 首次启动未验证，未关闭系统保护。真实 VoiceOver、全套日常 GUI、锁屏／睡眠等组合与安全输入继续推进。没有 Core／ABI 或写入变化，复用113项组件及已有底层结果，不重跑格式矩阵或Foundation。

## 内部构建

```
python3 -m venv target/packaging-tools
target/packaging-tools/bin/pip install -r scripts/requirements-macos-packaging.txt
KEEPLUNE_CARGO_ARGS='--config config/cargo-china.toml --offline' target/packaging-tools/bin/python scripts/package_macos.py
```

需已有固定FVM、Xcode与 rsvg-convert。依赖格式参考 [ds-store](https://ds-store.readthedocs.io/en/latest/)、[mac-alias](https://mac-alias.readthedocs.io/en/latest/) 和 [dmgbuild布局源码](https://github.com/dmgbuild/dmgbuild/blob/main/src/dmgbuild/core.py)。证据见 macos-installer-evidence.json。用户说明单独放在 docs/user-guide.zh-CN.md，不包含合成凭据或内部验收步骤。
