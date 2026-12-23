import 'package:material_ui/material_ui.dart';

import '../src/rust/api/remote.dart';
import '../ui/ui.dart';
import 'access_feedback.dart';
import 'remote_sources_controller.dart';

/// Pure view presenting Core's remote folder/vault projection via
/// `KRemoteBrowser`. Must sit inside a bounded viewport when entries are shown
/// so `ListView.builder` virtualizes rows.
class RemoteBrowserView extends StatelessWidget {
  const RemoteBrowserView({
    super.key,
    required this.connection,
    required this.browse,
    required this.busy,
    required this.busyKind,
    required this.persistentError,
    required this.pickFolderMode,
    required this.onFolder,
    required this.onVault,
    this.onRetry,
    this.onReauthorize,
    this.onCreateHere,
  });

  final ConnectionSummaryView? connection;
  final RemoteBrowseView? browse;
  final bool busy;
  final RemoteBusyKind? busyKind;
  final RemoteErrorView? persistentError;
  final bool pickFolderMode;
  final ValueChanged<String> onFolder;
  final ValueChanged<RemoteEntryView> onVault;
  final VoidCallback? onRetry;
  final VoidCallback? onReauthorize;
  final VoidCallback? onCreateHere;

  @override
  Widget build(BuildContext context) {
    final conn = connection;
    if (conn == null) {
      return const KRemoteStatus(message: '连接已删除或不存在，请返回重新选择');
    }
    return KRemoteBrowser(
      connection: conn,
      view: browse?.connectionId == conn.id ? browse : null,
      loading: busy,
      loadingMessage: switch (busyKind) {
        RemoteBusyKind.reauthorizeDropbox => '正在重新授权 Dropbox…',
        RemoteBusyKind.openVault => '正在打开远端密码库…',
        _ => null,
      },
      error: persistentError != null ? remoteErrorText(persistentError!) : null,
      onRetry: onRetry,
      onReauthorize: onReauthorize,
      pickFolderMode: pickFolderMode,
      onCreateHere: onCreateHere,
      onFolder: onFolder,
      onVault: onVault,
    );
  }
}
