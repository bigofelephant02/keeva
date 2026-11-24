# Keelune 开发规范索引

## Pre-Development Checklist

- 阅读 [项目约定](../../../AGENTS.md)、[V1 产品范围](../product/v1.md) 和 [第一原则](architecture-boundaries.md)。
- 产品规则统一维护于 [产品规范](../product/index.md)，包级索引不得复制产品行为条文。
- 按改动路径选择 package 和 layer。Flutter 页面看 [桌面 UI](../desktop/frontend/index.md)，共享组件看 [UI 包](../keeplune_ui/frontend/index.md)，浏览器端看 [Chrome 扩展](../chrome/frontend/index.md)。Rust 改动查看同名 crate 的 backend 索引。
- 涉及用户操作、保存和异常处理时，阅读 [交互简化](interaction-simplification.md)。
- 桥接改动按 [第一原则](architecture-boundaries.md) 审查，提交前对照 [变更门禁](change-gates.md)。

## Quality Check

确认 Trellis 上下文指向本仓库的规范与实现。实现和审查均引用涉及的索引，按改动继续查阅索引内的正式合同。
