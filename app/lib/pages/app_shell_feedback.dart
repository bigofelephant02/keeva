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

class ShellRouteTracker extends NavigatorObserver {
  final _overlays = <Route<dynamic>>[];

  @override
  void didPush(Route<dynamic> route, Route<dynamic>? previousRoute) {
    if (previousRoute != null) _overlays.add(route);
  }

  @override
  void didReplace({Route<dynamic>? newRoute, Route<dynamic>? oldRoute}) {
    if (oldRoute == null) return;
    final index = _overlays.indexOf(oldRoute);
    if (index < 0) return;
    if (newRoute == null) {
      _overlays.removeAt(index);
    } else {
      _overlays[index] = newRoute;
    }
  }

  @override
  void didPop(Route<dynamic> route, Route<dynamic>? previousRoute) =>
      _overlays.remove(route);

  @override
  void didRemove(Route<dynamic> route, Route<dynamic>? previousRoute) =>
      _overlays.remove(route);

  void dismissOverlays() {
    for (final route in _overlays.reversed.toList(growable: false)) {
      removeRouteSafely(route);
    }
  }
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

void showShellEventToast(
  BuildContext context,
  EventView event, {
  required bool remoteTaskOpen,
  required bool showCopyToast,
  bool showingRecovery = false,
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
      KStatusToast.show(context, '复制失败，请重试', tone: KToastTone.error);
    case EventView_AttachmentExported():
      KStatusToast.show(context, '附件已保存', tone: KToastTone.success);
    case EventView_AttachmentExportFailed(:final error):
      final message = switch (error) {
        FileErrorView.alreadyExists => '文件已存在，请更换文件名',
        FileErrorView.unsupported => '当前位置不支持保存',
        FileErrorView.permissionDenied => '没有权限保存到所选位置，请更换位置或检查权限',
        FileErrorView.notFound => '找不到目标位置或附件，请重新尝试',
        FileErrorView.tooLarge => '附件超出目标位置的大小限制，请更换位置后重试',
        _ => '附件保存失败，请检查目标位置后重试',
      };
      KStatusToast.show(context, message, tone: KToastTone.error);
    case EventView_WebsiteOpenFailed():
      KStatusToast.show(
        context,
        '无法打开网址，请检查网址格式或默认浏览器设置',
        tone: KToastTone.error,
      );
    case EventView_ClipboardCleared():
      KStatusToast.show(context, '剪贴板已清除', tone: KToastTone.success);
    case EventView_RecentSaveFailed() ||
        EventView_Save(event: SaveEventView_RecentSaveFailed()):
      KStatusToast.show(
        context,
        '无法更新最近打开的密码库列表，不影响当前密码库内容',
        tone: KToastTone.error,
      );
    case EventView_ConnectionFailed(:final error):
      final redundantWithRecovery =
          showingRecovery &&
          (error == RemoteErrorView.networkUnavailable ||
              error == RemoteErrorView.authExpired);
      if (!remoteTaskOpen && !redundantWithRecovery) {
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
