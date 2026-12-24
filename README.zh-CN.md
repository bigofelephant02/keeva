<div align="center">
  <img src="design/keeva-mark.png" alt="Keeva" width="88" height="88" />
  <h1>Keeva</h1>
  <p><strong>跨平台、本地缓存、个人掌控、界面现代的 KeePass 密码管理器。</strong></p>
  <p>
    <a href="https://keeva.taicheng.tech/"><img src="https://img.shields.io/badge/Website-keeva.taicheng.tech-18181B?style=flat-square" alt="官网" /></a>
    <img src="https://img.shields.io/badge/KDBX-4.0%20%2F%204.1-0A58CA?style=flat-square" alt="KDBX 4.0 / 4.1" />
    <img src="https://img.shields.io/badge/Platforms-macOS%20%C2%B7%20Windows%20%C2%B7%20Linux%20%C2%B7%20Android%20%C2%B7%20Chrome-1F7A6E?style=flat-square" alt="支持平台" />
    <a href="https://github.com/iamdennisme/keeva/releases"><img src="https://img.shields.io/github/v/release/iamdennisme/keeva?style=flat-square" alt="最新版本" /></a>
    <a href="LICENSE"><img src="https://img.shields.io/badge/License-Apache--2.0-4C1?style=flat-square" alt="Apache-2.0" /></a>
  </p>
  <p>
    <a href="README.md">English</a> | <strong>简体中文</strong>
  </p>
  <p>
    <a href="#界面预览">预览</a> ·
    <a href="#核心功能">功能</a> ·
    <a href="#隐私与安全">安全</a> ·
    <a href="#平台支持">平台</a> ·
    <a href="#下载安装">下载</a> ·
    <a href="CHANGELOG.md">更新日志</a> ·
    <a href="docs/TECHNICAL.zh-CN.md">技术文档</a>
  </p>
</div>

---

<p align="center">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="docs/screenshots/hero-dark.png" />
    <source media="(prefers-color-scheme: light)" srcset="docs/screenshots/hero-light.png" />
    <img src="docs/screenshots/hero-light.png" alt="Keeva 桌面端与 Android 端工作区" width="100%" />
  </picture>
</p>

Keeva 将密码、两步验证码与通行密钥保存在标准 KeePass KDBX 4.0 和 4.1 密码库中，完全归你个人所有。你可以在 macOS、Windows、Linux、Android 与 Chrome 间打开同一份密码库；既支持本机文件，也支持直连 WebDAV 和 Dropbox，断网时依赖本地加密缓存照常查密码、看验证码。

| 核心价值 | 你可以获得 |
| --- | --- |
| 跨平台 | macOS、Windows、Linux、Android 与 Chrome 桌面扩展体验一致。 |
| 本地缓存 | 本机直开，远端密码库自动保留本地加密只读缓存，断网也能查。 |
| 个人管理 | 无账号、无订阅、无开发者服务器，标准 KDBX 文件随时迁移不绑定。 |
| 美观现代 | 六套浅深双色液态玻璃主题、标准材质切换、四套图标包与单色雕塑感图标。 |

## 界面预览

<p align="center">
  <img src="docs/screenshots/themes-showcase.png" alt="Keeva 六套液态玻璃主题" width="100%" />
  <br />
  <sub>六套液态玻璃配色主题覆盖浅色与深色模式，并支持标准材质与四套图标包切换。</sub>
</p>

<p align="center">
  <img src="docs/screenshots/totp-showcase.png" alt="Keeva 独立 TOTP 验证码视图" width="100%" />
  <br />
  <sub>v1.1.0 新增独立 TOTP 验证码视图，支持桌面与移动端实时批量刷码、常用置顶与临期提醒。</sub>
</p>

<p align="center">
  <img src="docs/screenshots/features-workflow.png" alt="快速解锁、远端密码库与密码生成器" width="100%" />
  <br />
  <sub>快速解锁与密钥文件、本机/WebDAV/Dropbox 统一密码库浏览，以及内置密码生成器。</sub>
</p>

<p align="center">
  <img src="docs/screenshots/mobile-showcase.png" alt="Keeva Android 移动端界面" width="100%" />
  <br />
  <sub>响应式 Android 移动端界面，支持生物识别快速解锁、TOTP 验证码与通行密钥摘要。</sub>
</p>

## 核心功能

### 个人密码库与无损兼容

- 支持多级嵌套分组、多标签筛选、中文拼音搜索、按库收藏与回收站恢复。草稿编辑与已保存的结构变更均支持撤销和重做。
- 内置多种条目模板与受保护自定义字段，明文查看敏感信息后按时自动遮蔽。
- 文本和静态图片附件（PNG、JPEG、简单 WebP）纯内存预览，不产生临时文件。可查看条目历史版本、导出历史附件并单独删除某个版本。
- 完整读写标准 KDBX 4.0 与 4.1，保存时保留未知字段、自定义图标、UUID、保护标记与元数据。无法保证无损往返时阻止写入，避免破坏原有数据。

### 本地优先与加密离线缓存

- 在同一个选择器中管理本机 `.kdbx` 文件、WebDAV 与 Dropbox 目录，保留最近使用记录，授权过期可原位重新授权。
- WebDAV 全程要求 HTTPS，并配合冲突检查防止多设备误覆盖。Dropbox 直连官方接口授权，支持填写自定义 App Key。
- 联网验证过的远端密码库会在本机保存加密只读缓存。断网、飞行模式或网盘临时不可用时，仍可用原凭据解锁、搜索、复制密码和查看验证码，同时防止误改远端文件。

### 独立 TOTP 验证码视图与密码生成

- v1.1.0 新增：侧边栏提供独立验证码专区，集中实时批量刷码，支持常用置顶、临期红色预警以及纯验证码条目，省去额外安装 2FA 应用。
- 支持手动输入、选图或拖图、剪贴板读图、macOS/Windows/Linux 屏幕扫码、Android 相机或相册扫码，以及 Chrome 网页扫码。新建条目时不必先进编辑器即可快速绑定，还可在设置中将验证码视图设为解锁后的默认首页。
- 内置密码生成器，支持随机密码与易记短语，可在解锁页、托盘/菜单栏以及条目编辑器中随时调用。
- 支持将通用 CSV、未加密 Bitwarden JSON 和 KDBX 4.0/4.1 导入到按日期新建的分组。导出支持加密 KDBX 4.1 副本，或经提示与主密码确认后的明文 CSV。

### 跨平台快速解锁、后台秒开与自动填充

- 支持 KeePass 常用密钥文件格式（XML v1/v2、二进制、十六进制、SHA-256），并可在本机生成 `.keyx` 密钥文件。快速解锁支持 macOS Touch ID、Windows Hello/TPM、Linux 系统钥匙串与 Android 生物识别。
- 解锁页提供凭据实时校验，反馈更及时。桌面端关闭主窗口后保持密码库已解锁并降低内存占用，从托盘或 Dock 点击即可立刻恢复。
- Chrome 扩展与桌面端本地配对，支持网页密码填充、同源分步登录接力、网页二维码扫描以及通行密钥创建与登录。
- Android 集成系统级密码与验证码自动填充，Android 14+ 支持通过系统凭据服务创建和使用通行密钥。

### 美观且可定制的界面

- 提供六套液态玻璃配色主题，覆盖浅色与深色模式，并支持标准材质与四套图标包切换。
- 桌面与移动端保持统一清晰的视觉层级，换装全新单色雕塑感 `K` 应用图标。

## 隐私与安全

- **防误覆盖且写后核验**：保存前检查密码库是否被外部修改，保存完成后重新读回并解密确认成功。
- **锁定即清理**：手动锁定、切库、系统锁屏、睡眠或退出时清理内存中的敏感数据，并取消过期后台任务。
- **剪贴板与防截屏保护**：敏感剪贴板内容定时自动清除，不影响你之后复制的其他内容；支持平台同时开启防截屏保护。
- **零遥测、无后端**：没有用户账号、开发者服务器或数据统计上报。诊断日志默认关闭，仅保存在本地。

如需了解架构分层、加密校验细节、原子刷盘机制或源码构建方式，请查看[技术文档](docs/TECHNICAL.zh-CN.md)。

## 平台支持

| 平台 | 最低要求 | 主要体验 |
| --- | --- | --- |
| macOS | 15.0+（Apple 芯片 `arm64`） | Touch ID 与钥匙串、屏幕扫码、菜单栏与托盘、Chrome 本地配对 |
| Windows | 11 22H2+（`x64` 或 `arm64`） | Windows Hello 与 TPM、屏幕扫码、系统托盘、Chrome 本地配对 |
| Linux | `x64` 或 `arm64` 桌面端 | 系统钥匙串、屏幕扫码、系统托盘、Chrome 本地配对、`.deb` 与 `.tar.gz` |
| Android | 12 / API 31+（`arm64-v8a`） | 生物识别解锁、相机与相册扫码、自动填充、Android 14+ 通行密钥 |
| Chrome | 桌面版 Chrome | 本地加密配对、自动填充、网页扫码、通行密钥 |

## 下载安装

从 [GitHub Releases](https://github.com/iamdennisme/keeva/releases) 下载对应安装包，将 `<version>` 替换为发布版本号：

| 平台 | 安装包 |
| --- | --- |
| macOS arm64 | `Keeva-<version>-macos-arm64.dmg` |
| Windows x64 | `Keeva-<version>-x64-setup.exe` |
| Linux x64 | `Keeva-<version>-linux-x64.deb`、`Keeva-<version>-linux-x64.tar.gz` |
| Android arm64 | `Keeva-<version>-android-arm64.apk` |
| Chrome 桌面端 | `Keeva-<version>-chrome-extension.zip` |

请使用发布页的 `SHA256SUMS.txt` 核对文件完整性。安装 Chrome 扩展时，解压 ZIP 后打开 `chrome://extensions`，开启开发者模式并选择**加载已解压的扩展程序**；本地配对需要在同一台电脑上安装 Keeva 桌面端。

## 技术文档与从源码构建

分层架构图、安全实现原理、各端构建基线、Dropbox App Key 配置、正式版签名以及仓库目录说明见 [docs/TECHNICAL.zh-CN.md](docs/TECHNICAL.zh-CN.md)。

版本变更历史见 [CHANGELOG.md](CHANGELOG.md)。

## 社区与交流

反馈问题或提出建议请使用 [GitHub Issues](https://github.com/iamdennisme/keeva/issues)。

**友情链接** · [LINUX DO](https://linux.do/)

## 许可证

Keeva 源代码采用 [Apache-2.0](LICENSE)。第三方署名、随包资源与 vendored 代码的独立条款见 [NOTICE](NOTICE) 和[第三方声明](docs/THIRD_PARTY_NOTICES.md)。MiSans 字体保留小米字体协议，不适用 Apache-2.0。

安全漏洞按 [SECURITY.md](.github/SECURITY.md) 私密提交。报告中不要包含真实密码库或凭据。
