# Keelune · 月匣

Keelune 是一款以本地 KeePass KDBX 文件为核心的密码管理器，优先适配 macOS。密码库保存在你选择的位置。V1 围绕单个本地 KDBX 4.0/4.1 密码库，提供打开与解锁、浏览与搜索、条目编辑与安全保存流程。

## 开发入口

长期规则见 [文档入口](docs/README.md)，设计评审统一使用 [H5 设计稿](design/keelune-review.html)。产品范围与验收要求见 [产品清单](docs/product.md)。具体平台能力以源码装配为准，缺失能力在接入点标注 TODO。

## 在 macOS 本地构建

Apple 芯片 Mac 上准备 Xcode、[fenv](https://github.com/gavinliu/fenv)、Python 3 和 Rust。Flutter 与 Rust 版本由仓库中的 `.flutter-version` 和 `rust-toolchain.toml` 固定。在仓库根目录执行：

```sh
fenv install
make build-macos
```

Debug 构建产物为 `app/build/macos/Build/Products/Debug/Keelune Next.app`。开发试用请使用独立的合成 KDBX 文件。

需要仓库提供的 Cargo 镜像配置时，可设置 `KEEPLUNE_CARGO_ARGS='--config config/cargo-china.toml'`。开发与合成验证约定见 [AGENTS.md](AGENTS.md)。

## macOS 安装包和 Chrome 自动填充

`make package-macos` 从 Release 目录的 `Keelune Next.app` 打包。可用 `APP_BUNDLE` 指定应用路径。安装器签名使用 `INSTALLER_IDENTITY`。公证使用 `NOTARY_PROFILE`。发布前需核对应用签名和沙箱权限。

| 任务 | 命令 | 作用 |
| --- | --- | --- |
| 构建 PKG | `make package-macos` | 打包应用和 Chrome 系统级主机清单。 |
| 核对 PKG | `make test-package-macos` | 解包检查内容。真实安装另行验收。 |
| 登记开发版 | `make register-chrome-dev` | 写入当前用户的 Chrome 主机清单。`DEV_APP_BUNDLE` 默认指向 Debug 目录的 `Keelune Next.app`。 |
| 注销开发版 | `make unregister-chrome-dev` | 移除开发用用户级清单。测试系统级登记前先注销。 |
| 卸载正式版 | `make uninstall-macos` | 移除安装的应用和系统级主机清单。 |

开发时先运行 `make build-extension`。在 Chrome 的扩展程序页面启用开发者模式，选择「加载已解压的扩展程序」，打开 `extensions/chrome/`。

启用步骤及旧版自定义目录的处理见[用户指南](docs/user-guide.zh-CN.md#macos-上的-chrome-自动填充)。

## 仓库结构

| 路径 | 职责 |
| --- | --- |
| `app` | Flutter 应用（`lib/theme` 为由设计稿生成的主题）与 macOS 宿主 |
| `crates/keelune_core` | 业务规则、会话与 epoch/generation 撤销，直接读写 keepass-rs 模型 |
| `crates/keelune_facade` | UI 唯一入口：命令与视图类型，FRB 绑定 |
| `crates/keelune_platform` | 平台原子能力清单 |
| `vendor/keepass` | 带本地补丁的 keepass-rs |
| `tools/` | 设计令牌生成器与界面规范检查脚本 |
| `design/` | 统一 H5 设计稿、设计令牌与品牌图 |
| `docs/` | 长期规范、功能设计与设计说明 |
| `handoff/` | 跨会话交接文档 |

产品范围见 [产品清单](docs/product.md)，分层和桥接约定见 [架构边界](docs/architecture.md)。

界面规范见 [设计指南](docs/ui.md)。阅读顺序见 [文档入口](docs/README.md)。
