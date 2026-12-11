# TOTP 与二维码采集人工验收交接

本文记录 TOTP 动态验证码、二维码图片采集与网页扫码绑定交付前须由人工在真机、真实浏览器与独立客户端上执行的验收清单。自动化门禁定义见[测试规则](../docs/testing.md#4-门禁)。代码接通与自动测试通过不代表下列人工项已验收。

> [!WARNING]
> 全程只使用合成密码库、合成凭据与合成测试网页。
> 严禁覆盖正式已安装应用、读取真实密码库，或在验收记录中写入种子密钥与实时验证码。

## 1. 前置产物与合成样本

路径均相对仓库根目录；构建产物、日志、截图与合成密码库不提交入库：

| 类别 | 路径 | 说明 |
| --- | --- | --- |
| macOS 本地 Release | `app/build/macos/Build/Products/Release/Keelune.app` | 由 `make build-macos-release` 在 Apple 芯片 macOS 15.0+ 构建 |
| Android 构建产物 | `app/build/app/outputs/flutter-apk/app-debug.apk`（或 Release APK） | 由 `make build-android` / `make build-android-release` 构建，单 ABI `arm64-v8a`（16 KB 页对齐 `0x4000`） |
| Chrome 扩展源码 | [chrome](../extensions/chrome/) | 扩展目录；构建后生成的 WASM 产物位于 `extensions/chrome/crypto/noise.wasm` |
| 合成密码库样本 | `target/manual-acceptance/synthetic.kdbx`、`target/manual-acceptance/with-key.kdbx` | 由 [synthetic_vault.rs](../crates/keelune_platform/examples/synthetic_vault.rs) 生成，仅使用该夹具定义的合成凭据 |
| 二维码测试生成参考 | [totp_qr.rs](../crates/keelune_core/tests/flow/totp_qr.rs) | 自动化流程测试中的合成 `otpauth://` 二维码生成逻辑；人工验收需另备独立合成二维码图片与网页 |
| 构建日志与评审截图 | `target/release-logs/`、`target/totp_shots/` | 当次构建输出与 `make shots` 无窗口评审截图 |

## 2. 必须人工执行的验收项

### 1. KeePassXC 独立客户端互操作

- [ ] 验证 KDBX 4.0 / 4.1 保存后与 KeePassXC 的双向兼容及验证码一致性。

1. 准备 KDBX 4.0（复合凭据）与 KDBX 4.1 合成密码库副本。
2. 在 Keelune 编辑页分别配置 6 位与 8 位合成 TOTP 并保存；再通过 Chrome 网页扫码绑定保存另一条合成条目。
3. 用 KeePassXC 打开保存后的同一文件，核对条目 UUID、保护位、自定义字段、历史版本与附件，并在同一时间窗口比对实时验证码。

**通过标准**：原字段、历史与附件完整保留，KeePassXC 计算出的实时 6 位/8 位验证码与 Keelune 一致。

### 2. 桌面真实图片输入（选图、拖入与剪贴板）

- [ ] 验证 macOS `Keelune.app` 的文件选图、拖入图片与系统剪贴板读图。

1. 启动本地 Release `Keelune.app`，打开合成库条目编辑页的 TOTP 配置面板。
2. 依次通过文件选择器选入、鼠标拖入、系统剪贴板粘贴同一张单二维码 PNG/JPEG，核对预览确认前草稿未变更，确认后保存并在详情页查看倒计时与单次复制。
3. 分别输入含多个二维码的图片、无二维码图片、`otpauth://hotp/` 图片及超过像素或字节预算的图片。

**通过标准**：三种输入源共用候选预览且未确认不改草稿；多码明确提示「不支持多个二维码。」，无码、HOTP 与超限均通过共享提示组件准确报错且不修改原库。

### 3. macOS 屏幕录制权限、多显示器与窗口排除

- [ ] 验证 macOS 15.0+ `SCScreenshotManager` 单帧采集、权限变更与多屏缩放。

1. 在系统未授予屏幕录制权限时点击屏幕扫码；随后在系统设置中依次执行允许权限、拒绝权限、撤销已授予权限并重试。
2. 在外接多显示器与 Retina 缩放环境下分别发起屏幕扫码，核对应用自身窗口排除（`excludeSelf`）效果。
3. 在采集返回前锁定密码库，验证在途图像回执被撤销。

**通过标准**：未授权或拒绝时明确报错；授权后每次仅单帧截图、不持续录屏；本应用窗口被排除，锁库后的迟到结果不会进入预览或草稿。

### 4. Android 14+ 真机相机自动定格、相册与剪贴板采集

- [ ] 验证 Android 14+ 真机 `captureCameraImage`、`pickPhotoImage` 与 `clipboardReadImage`。

1. 在 Android 14+ 真机安装受测 `arm64-v8a` APK，打开合成库 TOTP 配置页。
2. 点击「扫描二维码」：验证首次拒绝相机权限与允许权限行为；对准合成 `otpauth://totp/` 二维码，验证点按对焦、手电筒开关，以及亮度平面探测到二维码后**自动定格返回**（界面无手动快门回退按钮）。
3. 分别测试「从相册选图」（`PickVisualMedia`，无需存储权限）与「读取剪贴板」图片输入，以及多二维码和超限图片拒绝。

**通过标准**：相机探测命中后自动采集完整帧灰度 PNG 交由 Rust 解码校验，不落盘临时文件；相册与剪贴板无额外存储权限请求，确认保存后验证码正常刷新与复制。

### 5. macOS 15.0 最低部署目标真机验证

- [ ] 在运行 macOS 15.0 的 Apple 芯片设备上验证 `Keelune.app` Release 启动、解锁、TOTP 图片采集、屏幕单帧扫码与保存（更高版本 macOS 的测试结果不能替代此项）。

### 6. 真实 Chrome 扩展网页扫码绑定

- [ ] 验证真实 Chrome 扩展与本地 `Keelune.app` Release 的加密分片传输、主窗口确认与单次回填。

> [!CAUTION]
> 临时登记开发主机会写入当前用户的 Chrome Native Messaging 清单目录。操作前先确认无冲突正式登记，尽量使用隔离测试用户，验收完毕立即注销。

1. 在仓库根目录临时登记本地 Release 主机并在 Chrome 加载 `extensions/chrome/`（先执行 `make build-extension` 确保 `extensions/chrome/crypto/noise.wasm` 为最新构建）：
   ```bash
   python3 tools/macos/chrome_host.py register "$PWD/app/build/macos/Build/Products/Release/Keelune.app"
   ```
2. 启动 `Keelune.app` 并由用户点击扩展完成首次主动配对。
3. 打开分别以 `<img>`、`<canvas>`、`<svg>` 渲染合成二维码且含 `autocomplete="one-time-code"` 输入框的本地测试网页，从扩展工具栏或快捷键主动触发扫码。
4. 在主窗口核对来源、发行方与账户预览（分别测试绑定已有条目二次确认与新建条目），点击「保存并填充」核对一次性回填；再分别测试网页提前跳转/关闭、取消确认与锁库后的撤销行为。
5. 验收结束后注销临时主机登记：
   ```bash
   make unregister-chrome-dev
   ```

**通过标准**：仅主动扩展手势可触发 `captureVisibleTab`；主窗口确认并完成认证读回前绝不释放验证码；保存成功后仅向原请求回填一次，导航或锁库后的迟到结果不回填，保存结果与填充结果分开提示。

### 7. 全量视觉签收

- [ ] 对照[统一 H5](../design/keelune-review.html) 检查 `make shots` 生成的桌面与手机六套主题（浅色、深色、高对比、1.3 倍字号）TOTP 截图无裁切、无溢出、倒计时不挤压复制按钮。

### 8. 依赖安全审计

- [ ] 执行 Rust 依赖漏洞审计并逐项处理发现项（若本机未安装 `cargo-audit`，先安装再运行，未执行不得记为通过）：
  ```bash
  cargo install cargo-audit
  cargo audit
  ```

## 3. 收尾与记录

记录受测提交哈希、macOS / Android / Chrome / KeePassXC 版本及每项实际结果，注销临时 Chrome 主机登记并清理 `target/manual-acceptance/` 隔离样本，确保验收记录中零密钥、零验证码、零敏感路径泄露。
