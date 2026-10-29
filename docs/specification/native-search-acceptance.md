# 原生搜索输入与 AX 名称（B-06ai）

## 问题与实现

固定 Flutter 3.47.7 的搜索 TextField 在 Widget 语义节点有名称，但实际 macOS AX 文本框没有名称。对照 [该版本文本代理实现](https://raw.githubusercontent.com/flutter/flutter/3.47.7/engine/src/flutter/shell/platform/darwin/macos/framework/Source/FlutterTextInputSemanticsObject.mm) 与实机表现，判断外层 Semantics 无法补齐其 AppKit 名称传递。未修改 Flutter engine、没有运行时 swizzle 或读取私有引擎指针。

macOS 的唯一主搜索入口改用 NSSearchField，直接设置 accessibility label“搜索条目”和帮助说明。其他平台保留既有 Flutter TextField 及语义标签。搜索字段通过公开 Platform View/API 接入，复用原有输入同步、命令序号、Native revision 和 privacy context 生命周期；没有引入第二份业务模型或搜索实现。查询仍调用原有 Rust 统一列表搜索。

搜索与隐藏密码分别注册 search-input / secure-input view type 和 channel；默认密码工厂仍创建 NSSecureTextField。原生输入仅由各自固定工厂选择类型，不能由查询/密码文本改变控件类型。锁定/换库立即清空并禁用 Native 控件，撤销后的编辑/方向键事件被 Dart 拒绝。搜索历史 maximumRecents=0、无 autosave name，撤销时再次清空 recentSearches。原生编辑器关闭自动纠正/拼写/替换等既有输入功能，不记录查询或凭据。

⌘F 与菜单查找在 macOS 可用时同步聚焦原生字段并选中已有查询，保留 Flutter 回退；避免异步转交焦点后首批输入丢失。原生全选/剪切/复制走实际搜索 editor，密码仍遵守原有禁止秘密复制的路由。上/下键通过已有 moveSelectionBy 选择条目；搜索清除按钮更新同一 TextEditingController。控件使用系统圆角、焦点环及语义色；字号/高度跟随 Flutter text scaler，保持唯一主搜索。

## 验证

| 范围 | 状态 | 证据 |
| --- | --- | --- |
| Native AX 名称与角色 | PASS | 实际搜索文本框 Description=搜索条目，ID=keeplune-search |
| ⌘F、立即输入、替换已有查询 | PASS | 最终 Release 实机首次输入完整保留，再次 ⌘F 替换查询并筛选 |
| 清除、原生全选删除、方向键 | PASS | 清除/删除恢复两条结果；Down 选中筛选条目 |
| 锁定/重新认证 | PASS | 搜索焦点中 ⌘L 后 AX 不再有查询/搜索框；重新认证后查询为空 |
| 隐藏主密码输入 | PASS（本次范围） | 实际仍为原生安全文本框，认证/Return 正常；既有密码输入回归继续通过 |
| 输入生命周期 | PASS | Swift 6 warnings-as-errors smoke：上下文、命令重放、撤销、迟到控件拒绝；新增 Widget 验证搜索迟到编辑/导航拒绝 |
| 双倍文字 | PASS（Widget/配置合同） | Native 搜索字号与布局同步放大；未声称真实系统放大文字验收 |
| Flutter | PASS | 全套 324 项与 analyze |
| Release | PASS | 构建、签名、部署目标检查与实际运行 |
| VoiceOver 朗读/完整焦点链 | NOT TESTED | AX 名称通过不等于屏幕阅读器验收 |
| 深色/高对比/多屏矩阵 | NOT TESTED（本次） | B-06/G-02 仍开放 |

日志：target/b06-search-native-flutter-final.log、b06-search-native-analyze-final.log、b06-search-native-release-final3.log、b06-native-input-lifecycle.log。实机截图见本轮对话，脱敏结果见 [native-search-evidence.json](native-search-evidence.json)。

本次只用既有独立合成容器/合成库，库密文哈希与此前验证值一致。所有隔离应用包与本轮 build Release 用后正常退出、注销并移入废纸篓，保留合成数据与容器；正式应用未修改。

固定顶层 28/37 完成，剩余 9 项；本切片关闭原生搜索 AX 名称缺口，不代表完整 B-06/VoiceOver 或 V1 已通过。
