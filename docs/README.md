# Keelune V1 规格包

- `docs/specification/Keelune_V1_SPEC.md`：V1 产品与技术需求基线。
- `docs/specification/AGENT_HANDOFF.md`：开发顺序、已决策项与完成标准。
- `docs/specification/keelune-original-icon-reference.png`：低分辨率品牌参考，**不是生产级 App Icon**。
- `docs/specification/progress.md`：V1 实施状态与下一项验证工作。

文档状态：2026-10-26 已收敛的 V1 设计基线；非现有工程的实际完成状态。与真实代码能力冲突时，先记录验证证据和风险，不要自行弱化规格或宣称完成。

建议交给实现 Agent 的第一句话：

> 请阅读 `docs/specification/` 中的规格与交接文件。先核对 keepass-rs 的真实 KDBX 双向兼容能力，再按阶段实现。

UI与交互的唯一指南：[Keeplune UI 与交互设计指南](design/KEEPLUNE_UI_GUIDE.md)。包含设计原则、靛蓝动态色、字体、图标、组件、交互与全部Token；旧设计语言和Token文档已合并删除。
