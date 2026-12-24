<div align="center">
  <img src="design/keeva-mark.png" alt="Keeva" width="80" height="80" />
  <h1>Keeva</h1>
  <p>跨平台、本地优先的 KeePass 密码管理器。</p>
  <p>
    <a href="https://github.com/iamdennisme/keeva/releases"><img src="https://img.shields.io/github/v/release/iamdennisme/keeva?style=flat-square&color=18181B" alt="最新版本" /></a>
    <a href="LICENSE"><img src="https://img.shields.io/badge/license-Apache--2.0-52525B?style=flat-square" alt="Apache-2.0" /></a>
    <a href="https://github.com/iamdennisme/keeva/actions/workflows/ci.yml"><img src="https://github.com/iamdennisme/keeva/actions/workflows/ci.yml/badge.svg" alt="CI" /></a>
  </p>
  <p>
    <a href="https://keeva.taicheng.tech/">官网</a> ·
    <a href="#下载">下载</a> ·
    <a href="CHANGELOG.md">更新日志</a> ·
    <a href="docs/ARCHITECTURE.zh-CN.md">架构与构建</a> ·
    <a href="docs/CUSTOM_RELEASE_MAINTENANCE.zh-CN.md">自定义版维护</a>
  </p>
  <p><a href="README.md">English</a> · <strong>简体中文</strong></p>
</div>

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="docs/screenshots/hero-dark.png" />
  <source media="(prefers-color-scheme: light)" srcset="docs/screenshots/hero-light.png" />
  <img src="docs/screenshots/hero-light.png" alt="Keeva macOS 沉浸式工作区与 Android 移动端界面" width="100%" />
</picture>

<p align="center"><sub>macOS 沉浸式工作区与 Android 移动端 · 液态玻璃</sub></p>

## 概览

| 核心价值 | 你可以获得 |
| --- | --- |
| **跨平台** | 覆盖 macOS、Windows、Linux、Android 与 Chrome 桌面端，体验一致。 |
| **本地缓存** | 远端库在本地保留加密只读缓存，断网照常搜索、复制密码与查看验证码。 |
| **个人掌控** | 无账号、无订阅、无开发者服务器，标准 KDBX 文件随时迁移不绑定。 |
| **液态玻璃** | 六套浅深双色主题、标准材质切换、四套图标包与单色雕塑感图标。 |

## 独立 TOTP 视图（v1.1.0）

实时批量刷码、常用置顶、临期红色提醒、纯验证码条目、扫码快速录入，可设为解锁后默认首页。

![Keeva macOS 与 Android 独立 TOTP 验证码视图](docs/screenshots/totp-showcase.png)

## 六套液态玻璃主题 · macOS 与 Windows 11

原生沉浸式窗口标题栏适配 macOS 与 Windows 11，提供六套浅深双色液态玻璃主题、标准材质与四套图标包。

![Keeva macOS 与 Windows 11 六套液态玻璃主题预览](docs/screenshots/themes-showcase.png)

<details>
<summary>查看更多截图：macOS / Windows 11 核心工作流与 Android 端</summary>

![macOS 快速解锁、Windows 11 远端密码库与 macOS 密码生成器](docs/screenshots/features-workflow.png)

![Keeva Android 移动端：指纹解锁、验证码与通行密钥、Emerald 浅色列表](docs/screenshots/mobile-showcase.png)

</details>

## 日常能力

- **无损 KDBX 4.0 / 4.1。** 多级分组、多标签筛选、中文拼音搜索、收藏、回收站、历史版本、内存附件预览与撤销重做，保存时保留未知字段与元数据。
- **本机、WebDAV 与 Dropbox。** 同一入口浏览多源密码库，全程 HTTPS 与冲突检查防误覆盖，远端库自动维护本地加密只读缓存。
- **快速解锁与自动填充。** 支持生物识别、系统钥匙串与密钥文件（可生成 `.keyx`）。桌面关窗后保持低内存解锁，从托盘或 Dock 秒开。Chrome 与 Android 支持密码、验证码和通行密钥填充。
- **生成器与数据迁移。** 在解锁页、托盘或编辑器随时生成随机密码与易记短语。支持导入 CSV、未加密 Bitwarden JSON 和 KDBX；支持导出加密 KDBX 4.1 或主密码确认后的明文 CSV。

## 下载

从 [GitHub Releases](https://github.com/iamdennisme/keeva/releases) 下载对应安装包，将 `<version>` 替换为版本号。

| 平台 | 最低要求 | 安装包 |
| --- | --- | --- |
| macOS | 15.0+（`arm64`） | `Keeva-<version>-macos-arm64.dmg` |
| Windows | 11 22H2+（`x64`） | `Keeva-<version>-x64-setup.exe` |
| Linux | `x64` 桌面端 | `Keeva-<version>-linux-x64.deb`、`Keeva-<version>-linux-x64.tar.gz` |
| Android | 12 / API 31+（`arm64-v8a`） | `Keeva-<version>-android-arm64.apk` |
| Chrome | 桌面版 Chrome | `Keeva-<version>-chrome-extension.zip` |

<details>
<summary>校验文件完整性与安装 Chrome 扩展</summary>

1. 使用发布页的 `SHA256SUMS.txt` 校验下载文件哈希。
2. 解压 `Keeva-<version>-chrome-extension.zip`，打开 `chrome://extensions`，开启**开发者模式**并选择**加载已解压的扩展程序**。
3. 在同一台电脑上保持 Keeva 桌面版已安装，即可使用本地加密配对填充。

</details>

## 隐私与安全

- **保存有核验。** 写入前检查外部修改，写入后重新读回解密确认成功。
- **锁定即清理。** 锁定、切库、睡眠或退出时清理内存敏感数据并丢弃过期回调。
- **剪贴板与防截屏。** 定时清除仅删除 Keeva 写入的内容，支持平台开启系统防截屏。
- **零遥测。** 无账号、无追踪、无开发者后端；可选诊断日志默认关闭且仅存本地。

分层架构、安全实现与源码构建见 [docs/ARCHITECTURE.zh-CN.md](docs/ARCHITECTURE.zh-CN.md)。

## Star History

<a href="https://www.star-history.com/#iamdennisme/keeva&Date">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="https://api.star-history.com/svg?repos=iamdennisme/keeva&type=Date&theme=dark" />
    <source media="(prefers-color-scheme: light)" srcset="https://api.star-history.com/svg?repos=iamdennisme/keeva&type=Date" />
    <img alt="Star 趋势图" src="https://api.star-history.com/svg?repos=iamdennisme/keeva&type=Date" width="100%" />
  </picture>
</a>

## 社区与许可证

反馈问题或建议请前往 [GitHub Issues](https://github.com/iamdennisme/keeva/issues)。安全漏洞按 [SECURITY.md](.github/SECURITY.md) 私密提交，请勿附带真实密码库或凭据。

源代码采用 [Apache-2.0](LICENSE)。第三方署名、随包资源与 vendored 代码见 [NOTICE](NOTICE) 与[第三方声明](docs/THIRD_PARTY_NOTICES.md)。MiSans 字体保留小米字体协议。

友情链接：[LINUX DO](https://linux.do/)
