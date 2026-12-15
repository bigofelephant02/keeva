# 桌面安装器人工实机验收清单

本手册列出自动化契约与解包门禁无法替代的实机验收项（仅使用合成密码库与合成凭据）。自动化基础验证为 `make check`、`make test`、`make test-package-macos`（需先构建已签名 Release `Keeva.app`）与 `make test-package-windows`。

## 一、macOS Distribution PKG（Apple 芯片，macOS 15.0+）

1. **签名、公证与校验和**
   - 配置 `.signing.env` 后运行 `make build-macos-release` 与 `INSTALLER_IDENTITY=... NOTARY_PROFILE=... make test-package-macos`。
   - 运行 `shasum -a 256 -c target/package/SHA256SUMS.txt`，确认返回 `OK`。
   - 运行 `pkgutil --check-signature target/package/Keeva.pkg` 与 `spctl -a -vv -t install target/package/Keeva.pkg`，确认 Developer ID Installer 签名与公证有效。
2. **原生安装界面与视觉对齐**
   - 在浅色模式与深色模式（Retina 显示器）分别打开 `Keeva.pkg`：
     - 核对原生左幅宽 172 pt，标记为 72 pt、中心 y=300 pt，位于 174 pt 步骤区下方；不遮挡「摘要」。
     - 核对左幅从 `surface` 到 `container` 柔和渐变，双柔光透明度为 `0.12` 与 `0.10`；标记悬浮，无白色卡片、轨道装饰、口号或功能清单。
     - 核对浅/深色右区透明，与原生窗口背景融合，无蓝色边缘伸入正文；原生框架不重绘。
     - 核对 Welcome 与 Conclusion 的 HTML 内边距为 `28px 24px`，无文字顶边或裁切。
     - 核对标题为 `24px / 600`、下方间距 `20px`，目标标签为 `13px / 500`、路径为 `12px`。
     - 核对目标区 `10px` 圆角与 `1px outline` 完整边框；完成标记为 `16px / 600`、`10px` 圆角，下方间距 `16px`。
     - 记录 `NSAttributedString` 实际渲染的边框、圆角与间距；CSS 声明不证明效果，不以 H5 截图声称原生等价。
     - 核对介绍仅含「安装 Keeva」、「应用程序」与 `/Applications/Keeva.app`；摘要仅含完成标记、「安装完成」与相同目标。
     - 核对两页无架构、版本徽章、介绍或完成说明段、尾部版本、Chrome 或协议连接标签、开关；后台架构与包元数据版本保留。
     - 核对原生五项步骤；介绍点击「继续」后直接进入安装类型，目的宗卷自动跳过。
     - 核对安装类型仅有「返回 / 安装」；不再出现只有一个可用范围的三行选项。
     - 核对目标固定为启动宗卷的 `/Applications/Keeva.app`，不提供重定位或组件自定义。
     - `installer -dominfo` 为空且 `installer -volinfo` 仅列 `/`，不能替代上述真实 Installer 窗口验收。
     - 取消系统授权后核对失败摘要，返回禁用；关闭后可重新运行安装器。
3. **运行中冲突拦截（不强杀）**
   - 启动 `/Applications/Keeva.app` 并保留未保存草稿，再次运行 `Keeva.pkg`：确认安装被阻止并提示先保存修改退出，原应用未被强杀。
   - 手动退出应用后重新安装，确认成功。
4. **原位升级与旧用户清单归属清理**
   - 预置当前用户旧开发清单（`make register-chrome-dev`）与一个第三方假清单文件，执行覆盖安装：确认系统级 `/Library/Google/Chrome/NativeMessagingHosts/tech.taicheng.keeva.json` 更新成功、旧 Keeva 用户清单被移除、第三方清单未被改动。
5. **独立卸载与保库验证**
   - 运行 `sudo make uninstall-macos`：确认 `/Applications/Keeva.app`、系统级清单与 pkg receipt 移除，合成密码库、密钥文件与本机设置保留完好。

## 二、Windows Inno Setup 6.6+（Windows 11 22H2+，`x64` 与 `arm64`）

Windows 编包与真实安装器 UI 仍须人工验收。在 Windows 11 环境安装 Inno Setup 6.6+，分别对 `x64` 与 `arm64` Release bundle 执行打包与验收：

```bash
make package-windows WINDOWS_ARCH=x64
make test-package-windows WINDOWS_ARCH=x64
```

1. **产物与校验和**
   - 核对 `Keeva-<version>-<arch>-setup.exe` 与 `SHA256SUMS.txt` 校验通过。
   - 核对侧幅（`164×314`）与顶栏小图（`55×55`）在 100%/200% DPI 与浅/深色主题下清晰无裁切错位。
   - 核对侧幅标记居中，设计尺寸 96 px；背景从 `surface` 到 `container` 柔和渐变，双柔光透明度为 `0.12` 与 `0.10`；无白色卡片或轨道装饰。
   - 核对 `WelcomeLabel2` 为空，正常 UI 无版本或架构徽章；后台架构与包元数据版本保留。
2. **双范围安装与 UAC**
   - 默认选择「仅为我安装」，提示为「推荐」：不触发 UAC，安装至 `%LocalAppData%\Programs\Keeva`，仅写入 `HKCU\Software\Classes\keeva` 与 `HKCU\Software\Google\Chrome\NativeMessagingHosts\tech.taicheng.keeva`（64 位视图），`tech.taicheng.keeva.json` 指向同目录 `KeevaNativeMessagingHost.exe`。
   - 选择「为所有用户安装」：进入向导前触发 UAC（测试取消 UAC 后安全返回），安装至 64 位 `Program Files\Keeva` 与 `HKLM` 64 位视图。
   - 核对默认一键安装跳过路径与任务页；点击「自定义位置…」可改选中文路径与桌面快捷方式（默认未勾选）；完成页「打开 Keeva」默认未勾选。
   - 核对首次安装标题为「安装 Keeva」，完成标题为「安装完成」。
3. **跨范围阻断与升级**
   - 已有当前用户安装时，使用 `/ALLUSERS` 触发所有用户安装（及已有所有用户安装时使用 `/CURRENTUSER` 触发当前用户安装）：确认提示「已安装其他范围的 Keeva，请先卸载后重试。」并终止，不静默搬迁。
   - 同范围高版本覆盖安装：确认标题为「更新 Keeva」、完成标题为「更新完成」，保留原路径、快捷方式与注册表。
4. **运行中冲突与 VC++ 运行库**
   - `Keeva.exe` 运行中执行升级或卸载：确认显示「Keeva 正在运行」与「退出后重试」，提供「重试 / 取消」，不强杀进程；保存草稿并手动退出后重试。
   - 在未装 VC++ 运行库的干净系统验证缺库提示与引导；卸载时确认不移除共享运行库。
5. **卸载归属与 Chrome / URI 回调**
   - 确认卸载提示明示「保留本地密码库数据」，卸载后仅移除程序目录、所拥有的注册表键与 `tech.taicheng.keeva.json`，保留合成密码库、密钥、应用数据与 Chrome 扩展。
   - 验证真实 Chrome 配对及 `keeva://auth/dropbox` 冷启动与重复回调。
