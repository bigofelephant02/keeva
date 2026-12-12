/// Keelune 共享组件（docs/ui.md「设计来源与 token 规则」）。
///
/// 页面只用这里的交互组件。组件用组合封装，不继承 Material 组件：
/// 尺寸全部来自 design/tokens.json，调用方不能覆盖高度、内边距和状态反馈。
library;

export 'src/k_chrome.dart';
export 'src/k_context.dart' hide KInput;
export 'src/k_focus.dart';
export 'src/k_action.dart';
export 'src/k_confirmation.dart';
export 'src/k_modal_route.dart';
export 'src/k_remote_browser.dart';
export 'src/k_field.dart';
export 'src/k_tooltip.dart';
export 'src/k_switch.dart';
export 'src/k_strength_meter.dart';
export 'src/k_surface.dart';
export 'src/k_toast.dart' hide KToastAction;
export 'src/k_page_header.dart';
export 'src/k_access_stage.dart';
export 'settings_section.dart';
