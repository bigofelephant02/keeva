# Keeplune · 月匣

现代化的 KeePass / KDBX 密码管理器。Rust 提供跨平台核心，Flutter 提供用户界面，原生平台层提供系统能力。

Keeplune 由 Keep 与 lune（月亮）组合而成，中文名「月匣」，寓意安静、私密地保管个人凭据。仓库名为 `keeplune`。公开名称初筛未发现同名软件或 GitHub 仓库；商标、应用商店名称与域名仍需在公开发布前核查。

## 项目定位

- macOS 优先，后续支持 Android、iOS、Windows 和 Linux。
- 第一阶段仅支持本地 KDBX 4.1 数据库，保留 StorageProvider 扩展接口；不做其他版本兼容或升级。
- Rust 是唯一业务状态源，Flutter 只持有受限投影与 UI 状态。
- Keychain / Keystore、生物识别、文件授权、自动填充、窗口和快捷键由原生层承担。
- 原生 Credential Provider / Autofill 必须能在 Flutter Engine 未运行时独立使用 Rust Core。

## 当前阶段

macOS本地完整个人试用版实施中，尚未完成。Rust/Core和原生保存／加密恢复已有独立验证，主应用源码现接入合格KDBX4.1库的字段编辑、手动保存、恢复／放弃与关闭确认，独立测试应用已完成首个真实使用闭环。支持主密码／密钥文件／组合认证、三栏浏览与全库基础搜索、按需显示和复制。按最新确认，本阶段只支持4.1，不做其他版本兼容或升级；源码新增条目创建、分组创建／重命名及按组浏览，新增界面真实验收尚待完成；建库、删除／移动／回收站、历史附件、4.1常规另存、完整冲突处理、设置和安装包继续开发。详见实际进度及[完整交付目标](docs/macos-trial-plan.md)。

默认Cargo Native reader保持隔离；Mac产品构建显式链接已验证的正式local-product接口，不含合成开发保存桥。Native主ABI6／可选本地扩展1，Swift、Flutter与Rust分层不变；不把构建或组件测试当作全部真实应用验收。
本阶段保持现有 Flutter／Swift MethodChannel 与独立 Native ABI，不同时迁移 FRB；扩展与更多平台分别验收。KDBX 写入仅对通过对应保真、授权与恢复验证的内容开放。

## 运行 macOS 预览

Apple Silicon 本地开发构建（功能仍在完善，请先用独立测试库体验）：

```sh
KEEPLUNE_CARGO_ARGS='--config config/cargo-china.toml --offline' python3 scripts/run_macos.py
```

应用通过系统文件选择器打开密码库，不内置示例库、测试密码或诊断入口。源码对合格4.1库支持字段编辑与保存，4.0保持只读。完整试用产品和安装交付尚未完成；开发验收与合成数据仅用于独立验证流程。

## 开发入口

- [独立架构评审、分层图、目录建议与 PoC 验收标准](docs/architecture/independent-review-2026-10-20.md)
- [版本与来源证据](docs/architecture/review-evidence-2026-10-20.json)
- [ADR 待决策清单](docs/adr/README.md)
- [开发计划与验收关卡](docs/development-plan.md)
- [当前进度与验证记录](docs/progress.md)
- [本地开发与验证](docs/development.md)

当前按[macOS 本地完整试用目标](docs/macos-trial-plan.md)推进：先完成单窗口本地管理闭环，扩展、多窗口和桥接迁移后续单列；正式写入仍须先通过对应保真、事务恢复和生命周期关卡。
