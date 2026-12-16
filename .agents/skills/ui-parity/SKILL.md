---
name: ui-parity
description: "Keeva 界面对齐与令牌同步流程：锁定统一 H5 与 tokens.json 基线，通过共享组件实现并跑通无窗口多尺寸截图验证。在改页面、共享组件、主题或响应式布局时触发。"
---

# 界面对齐流程（UI Parity）

[统一 H5](../../../design/keeva-review.html) 与 [tokens.json](../../../design/tokens.json) 是界面唯一权威基线。严禁为凑检查通过篡改设计基线或放宽检查脚本。多步骤界面改造时将适用步骤写入 `update_steps`。

## 执行步骤

1. **锁定统一 H5 与设计规范基线**
   - 对照 [UI 标准](../../../docs/ui.md) 与 [统一 H5](../../../design/keeva-review.html) 确认目标页面的信息顺序、对齐轴、色彩角色及空态、加载、错误、只读与长文本状态。
   - 新增界面或变更既有设计决策，先更新统一 H5 并经评审确认，再改 Flutter 代码；基线存疑或有多种视觉方案时停下向用户确认。
2. **同步设计令牌**
   - 视觉数值（颜色、字号、间距、圆角、阴影、动效）与 SVG 母图只在 [tokens.json](../../../design/tokens.json) 与统一 H5 中维护，修改后立即运行 `make tokens` 并以 `make check-tokens` 核验同步。
3. **在共享组件与页面层落地实现**
   - 多页面或共享组件改动前遵循 [poteto-mode](../poteto-mode/SKILL.md) 与 [共享状态拆分](../principle-separate-before-serializing-shared-state/SKILL.md)（`make tokens` 与共享组件契约先行，并行写不同页面子代理传 `Workspace: "share"`）。
   - `app/lib/pages/` 100% 复用 [ui.dart](../../../app/lib/ui/ui.dart) 导出的共享语义组件，严禁直接调用 Material 交互组件或硬编码布局尺寸与十六进制颜色（约束以 `make check-ui` 为准）。
   - 补齐默认、悬停、按下、键盘焦点（指针点击不留焦点环，Tab 保留清晰焦点环）、选中、禁用与忙碌防连点反馈；业务规则留在 Rust Core。
4. **运行静态 UI 门禁与交互关系测试**
   - 运行 `make check-ui` 与 `make test-desktop`。
   - Flutter 交互测试用 `RustLib.initMock` 验证意图提交、焦点恢复及控件等宽、对齐与 1.3 倍字号不溢出关系，不写死像素常量。
5. **生成无窗口多尺寸截图并逐态核对**
   - 按 [实证验证](../principle-prove-it-works/SKILL.md) 运行 `make shots`（输出至 `target/shots`，不入库，不做像素快照死断言）。
   - 核对桌面与手机代表视口，覆盖浅色、深色与增强对比模式，确认无文字裁切、无浮层溢出、切换编辑态无面板跳动。
6. **核对宿主原生窗口契约并净身**
   - 核对受影响平台的原生窗口、安全区、标题栏、系统菜单与关窗锁库契约。
   - 按 [poteto-mode](../poteto-mode/SKILL.md) 与 [no-comments](../no-comments/SKILL.md) 清理冗余代码与注释，运行 `make check && make test` 收尾；真实窗口未获授权时明列待人工验收项。
