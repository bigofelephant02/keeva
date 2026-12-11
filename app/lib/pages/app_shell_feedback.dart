import 'package:flutter/services.dart' show LogicalKeyboardKey;
import 'package:material_ui/material_ui.dart';

import '../host/effect_host.dart';
import '../src/rust/api/remote.dart';
import '../src/rust/api/session_views.dart';
import '../src/rust/api/workspace_save.dart'
    show SaveEventView_RecentSaveFailed;
import '../theme/theme.dart';
import '../ui/ui.dart';
import 'access_feedback.dart';
import 'password_generator.dart';

void dismissRouteSafely(Route<Object?>? route) {
  if (route == null || !route.isActive) return;
  final nav = route.navigator;
  if (nav != null && nav.mounted) nav.removeRoute(route);
}

List<Widget> buildShellGeneratorOverlay({
  required BuildContext context,
  required EffectHost host,
  required VoidCallback onClose,
}) => [
  KModalScrim(semanticsLabel: '关闭密码生成器', onDismiss: onClose),
  CallbackShortcuts(
    bindings: {const SingleActivator(LogicalKeyboardKey.escape): onClose},
    child: PasswordGeneratorPanel.standalone(
      host: host,
      compact: MediaQuery.sizeOf(context).width < KBreakpoint.medium,
      onClose: onClose,
    ),
  ),
];

/// Displays transient shell toast feedback for non-lifecycle Core events.
void showShellEventToast(
  BuildContext context,
  EventView event, {
  required bool remoteTaskOpen,
  required bool showCopyToast,
}) {
  switch (event) {
    case EventView_ClipboardCopied(
      :final source,
      :final field,
      :final clearAfterMs,
    ):
      if (showCopyToast) {
        KStatusToast.show(
          context,
          clipboardCopyText(source, field),
          tone: KToastTone.success,
          clearAfter: Duration(milliseconds: clearAfterMs.toInt()),
        );
      }
    case EventView_ClipboardCopyFailed():
      KStatusToast.show(context, '复制失败', tone: KToastTone.error);
    case EventView_AttachmentExported():
      KStatusToast.show(context, '附件已保存', tone: KToastTone.success);
    case EventView_AttachmentExportFailed(:final error):
      final message = switch (error) {
        FileErrorView.alreadyExists => '文件已存在，请选择新的文件名',
        FileErrorView.unsupported => '此位置不支持安全保存',
        _ => '附件保存失败',
      };
      KStatusToast.show(context, message, tone: KToastTone.error);
    case EventView_WebsiteOpenFailed():
      KStatusToast.show(context, '无法打开网址', tone: KToastTone.error);
    case EventView_ClipboardCleared():
      KStatusToast.show(context, '剪贴板已清除', tone: KToastTone.success);
    case EventView_RecentSaveFailed() ||
        EventView_Save(event: SaveEventView_RecentSaveFailed()):
      KStatusToast.show(context, '最近记录未能保存', tone: KToastTone.error);
    case EventView_ConnectionFailed(:final error):
      if (!remoteTaskOpen) {
        showToast(context, remoteErrorText(error), tone: KToastTone.error);
      }
    case EventView_RemoteBrowseFailed(:final error):
      if (!remoteTaskOpen &&
          error != RemoteErrorView.authExpired &&
          error != RemoteErrorView.networkUnavailable) {
        showToast(context, remoteErrorText(error), tone: KToastTone.error);
      }
    default:
      break;
  }
}
