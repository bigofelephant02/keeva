# Keelune Flutter 应用

此目录包含共享 Flutter 内容界面，以及 macOS、Linux、Android 宿主。界面通过类型化 FRB 接口访问 Rust 业务能力；系统窗口、文件访问、安全输入和剪贴板等通过平台接口接入。

## 代码入口

- [main.dart](lib/main.dart)：应用启动与窗口入口。
- [application](lib/application)：页面接入和共享交互协调。
- [platform/composition.dart](lib/platform/composition.dart)：系统能力装配与缺失能力 TODO。
- [bridge](lib/bridge)：Flutter 与 Rust 的类型化请求和结果交接。
- [共享 UI 包](../../packages/keeplune_ui/README.md)：产品控件、布局和视觉角色。

Flutter 保留导航、选择、焦点、忙碌状态和未提交输入；业务校验、权限判定、会话规则及持久化归 Rust。业务流程不能按平台复制，平台差异集中在能力装配。具体职责见 [第一原则](../../.trellis/spec/guides/architecture-boundaries.md)。

## 开发与界面

使用仓库固定 Flutter 版本和 `fvm flutter`，构建与启动见 [仓库说明](../../README.md)。测试、构建、启动和应用安装遵循 [AGENTS.md](../../AGENTS.md) 与用户当前要求。

页面以 [统一 H5](../../docs/design/reference/keelune-review.html) 和 [UI 标准](../../.trellis/spec/keeplune_ui/frontend/ui-standard.md) 为依据，通过共享语义组件实现。设计工作台已废弃。核对方式见 [变更门禁](../../.trellis/spec/guides/change-gates.md)。

产品范围见 [V1 规格](../../.trellis/spec/product/v1.md)，包括主密码解锁与 KDBX 4.0/4.1 支持；不在模块说明中另立功能完成清单。开发验证只使用合成数据，产品不提供示例库或调试入口，日志不记录秘密字段、主密码或完整投影。
