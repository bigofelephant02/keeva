# TOTP 人工验收

TOTP 是基于时间的一次性密码。
代码已接通，人工验收尚未执行。
本文件不表示下列项目已通过。

> [!WARNING]
> 全程只使用合成密码库和合成凭据。
> 不要覆盖正式应用。
> 不要读取真实密码库。
> 不要在结果中记录密钥或验证码。

## 前置产物

路径相对仓库根目录。
构建产物、截图和合成库不提交。

| 产物 | 路径 |
| --- | --- |
| 本地 Release 应用 | [Keelune Next.app](../app/build/macos/Build/Products/Release/Keelune%20Next.app) |
| 构建日志 | [release-logs](../target/release-logs/) |
| Chrome 扩展 | [chrome](../extensions/chrome/) |
| 扩展 WASM | [noise.wasm](../extensions/chrome/crypto/noise.wasm) |
| 合成密码库 | [synthetic.kdbx](../target/manual-acceptance/synthetic.kdbx) |
| 合成复合凭据库 | [with-key.kdbx](../target/manual-acceptance/with-key.kdbx) |
| 120 张评审截图 | [totp_shots](../target/totp_shots/) |

合成库由 [synthetic_vault.rs](../crates/keelune_platform/examples/synthetic_vault.rs) 生成。
测试凭据仅取自该合成 fixture。
图像样本由 [totp_qr.rs](../crates/keelune_core/tests/flow/totp_qr.rs) 在测试中生成。
当前手册未提供现成二维码图片。

## 必须人工执行的项目

### X-04：独立客户端互操作

- [ ] 验证独立客户端读回。

1. 准备合成 KDBX 4.0/4.1。
2. 在应用内配置并保存 TOTP。
3. 通过网页绑定另一个合成条目。
4. 用 KeePassXC 打开保存后的库。
5. 核对 UUID、字段、历史和附件。
6. 对照实时 6 位和 8 位验证码。

通过标准：两种保存流程均保留原内容。
独立客户端计算的验证码必须一致。
需另行准备独立客户端。
当前生成器不证明两种版本均已覆盖。

### M-01：真实图片输入

- [ ] 验证系统剪贴板、选图和拖图。

1. 启动本地 Release。
2. 打开合成库的编辑页。
3. 选择单二维码 PNG/JPEG。
4. 拖入同一图片。
5. 从系统剪贴板读取图片。
6. 确认预览并保存。
7. 验证详情显示和复制。
8. 输入多二维码和超限图片。
9. 输入没有二维码的图片。

通过标准：三种来源共用预览。
未确认预览不能改变草稿。
多二维码提示「不支持多个二维码。」。
短时错误使用共享提示组件。
取消或失败不改变原库。

### M-02 / M-03：屏幕权限与多屏

- [ ] 验证真实权限和显示器行为。

权限变更由验收者在系统设置中执行。

1. 在未授权状态发起扫描。
2. 允许屏幕录制权限后重试。
3. 拒绝权限后重试。
4. 撤销已有权限后重试。
5. 在多显示器上重复扫描。
6. 在 Retina 缩放下重复扫描。
7. 核对自身窗口排除效果。

通过标准：失败明确提示。
允许权限后只采集一帧。
应用不持续录制屏幕。
锁库后的在途结果不能继续使用。

### M-06：最低系统版本

- [ ] 验证 macOS 15.0 真机。

1. 在 Apple 芯片设备启动 Release。
2. 打开并解锁合成库。
3. 编辑并保存合成条目。
4. 执行图片输入和屏幕扫描。

通过标准：macOS 15.0 正常运行。
较新系统结果不能替代此项。

### M-07：真实 Chrome 网页绑定

- [ ] 验证真实扩展与 Release 交互。

> [!CAUTION]
> 临时登记会改变用户级主机清单。
> 先检查是否已有用户级登记。
> 使用隔离测试用户或测试环境。
> 不要覆盖已有正式登记。

1. 临时登记本地 Release 主机。
2. 在 Chrome 加载扩展目录。
3. 启动 Release 并完成主动配对。
4. 打开合成双因素验证网页。
5. 从工具栏或快捷键发起扫码。
6. 在主窗口确认保存。
7. 核对一次性回填。
8. 导航、取消及锁库后重复验证。
9. 注销临时主机登记。

登记命令在仓库根目录执行：

```bash
python3 tools/macos/chrome_host.py register "$PWD/app/build/macos/Build/Products/Release/Keelune Next.app"
```

清理命令：

```bash
make unregister-chrome-dev
```

合成网页分别使用 `img`、`canvas`、`svg`。
输入框声明 `autocomplete="one-time-code"`。
网页准备由验收者完成。
不得使用真实网站凭据。

通过标准：只有主动手势触发截图。
主窗口确认前不保存。
认证读回前不释放验证码。
保存成功后仅回填原请求一次。
导航后的迟到结果不能回填。
保存结果与填充结果分别显示。

### 全量视觉签收

- [ ] 对照统一 H5 检查 120 张截图。

1. 检查六套主题的全部截图。
2. 检查桌面和手机布局。
3. 对照 [统一 H5](../design/keelune-review.html)。
4. 记录裁切、溢出和对比度问题。

通过标准：无裁切和溢出。
界面使用统一组件和文案。
需要时运行 `make shots`。

### 依赖安全审计

- [ ] 执行依赖漏洞审计。

本机尚未安装 `cargo-audit`。
此项无需窗口交互。
安装与审计由验收者执行。

```bash
cargo install cargo-audit
cargo audit
```

通过标准：逐项处理审计发现。
不得把未执行写成通过。

## 收尾

1. 记录系统、应用版本和结果。
2. 记录每项通过或失败。
3. 注销临时 Chrome 主机登记。
4. 清理隔离测试数据。

不要在记录中写入秘密。
安装、启动和权限变更均由人执行。
