# 门禁与交付剧本（Shipping）

你对落库与交付物的可靠性负责。每一项提交都必须经过匹配门禁的独立实证，严禁把「编译通过」当作功能或界面已验收。
开局先把以下 5 步原样写入 `update_steps`。

## 执行步骤

1. **整理可独立验证的提交单元**
   按 [sequence-verifiable-units](../principles/sequence-verifiable-units.md) 检查变更集，确保无关杂项与临时调试代码已由 [deslop](../../deslop/SKILL.md) 清除。
   每个提交只承载一件完整可验证的改动，禁止混入密码库、密钥、`.signing.env`、截图 PNG 或构建缓存。

2. **按改动面跑通全部自动化门禁**
   调用 [verify](../../verify/SKILL.md) 执行必跑基础门禁及本次改动触及的专项门禁：
   - **必跑基线：** `make check && make test`（架构门禁、令牌、UI 静态规则、Rust/Dart 静态分析与全量假平台/交互单测全绿）。
   - **触及 Swift / macOS 工程：** 运行 `make test-swift`，确认发现并通过真实原生合约用例（零用例判失败）。
   - **触及 Android Kotlin 适配器：** 运行 `make test-android`，核实 JVM 合约测试全绿。
   - **触及 Chrome 扩展或本地 IPC：** 运行 `make test-extension`（含 WASM 构建与 `extensions/chrome/test/interop` 独立互操作测试）。
   - **触及 macOS 安装包或主机登记：** 运行 `make test-package-macos`。

3. **执行上线前独立盲审**
   对跨层改动、安全敏感路径或核心状态机变更，确认本轮当前 `HEAD` 已通过 [thermos](../../thermos/SKILL.md) 双路独立审查且高优问题已清零；代码改动后旧审查结论自动失效，必须复审。

4. **按需构建项目本地 Release（不抢焦点、不覆盖正式应用）**
   当改动需要用户亲自验收时，编译对应平台的本地 Release（`make build-macos-release` 或 `make build-android-release`，确保先重编最新 Rust 库再打包）。
   **红线：** 未经用户明确指令，绝不自动安装或覆盖系统正式应用，绝不自动启动应用抢夺桌面焦点；保留脱敏构建日志供核查。

5. **诚实声明「检查通过不代表什么」并交付**
   对照 [AGENTS.md](../../../../AGENTS.md)「检查通过不代表什么」与 [docs/testing.md](../../../../docs/testing.md)，将自动化门禁无法替代的人工验收项（真实窗口交互、系统文件面板与沙箱书签、真实 Keychain / Touch ID、Android SAF / 生物识别、独立 KDBX 客户端互操作）明确列为「待用户人工验收」，提交并按需推送私有 `origin`。

## 交付汇报要素

写明行为变化摘要、实际运行过的每一条门禁命令与通过计数、本地 Release 产物路径（若构建），以及诚实列出的剩余人工验收清单。
