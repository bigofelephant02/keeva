import 'package:material_ui/material_ui.dart';

import '../src/rust/api/access.dart';
import '../src/rust/api/remote.dart';
import '../theme/theme.dart';
import '../ui/glyphs.dart';
import '../ui/ui.dart';
import 'access_feedback.dart';
import 'remote_browser_view.dart';
import 'remote_connections_view.dart';
import 'remote_sources_controller.dart';
import 'remote_webdav_form_view.dart';

String remoteDialogTitle({
  required RemotePage page,
  required bool pickFolderMode,
  required bool unifiedOpenMode,
  required bool reauthorizing,
  required ConnectionSummaryView? connection,
}) => switch (page) {
  RemotePage.connections =>
    pickFolderMode
        ? '选择存储位置'
        : unifiedOpenMode
        ? '打开密码库'
        : '打开远端密码库',
  RemotePage.webdav => reauthorizing ? '重新授权' : '添加 WebDAV',
  RemotePage.browser => connection?.displayName ?? '选择密码库',
};

Widget? remoteDialogSubtitle(
  KUi ui, {
  required RemotePage page,
  required ConnectionSummaryView? connection,
}) {
  if (page != RemotePage.browser ||
      connection == null ||
      !hasDistinctRemoteDisplayName(connection.kind, connection.displayName)) {
    return null;
  }
  return Text(
    sourceKindLabel(connectionSourceKind(connection.kind)),
    key: const Key('remote-browser-provider'),
    style: ui.style(ui.type.caption, color: ui.colors.onSurfaceVariant),
  );
}

class RemoteDialogLeading extends StatelessWidget {
  const RemoteDialogLeading({
    super.key,
    required this.page,
    required this.busy,
    required this.reauthorizingBrowser,
    required this.modalReauthorize,
    required this.connection,
    required this.onCancelWebdav,
    required this.onBrowserBack,
  });

  final RemotePage page;
  final bool busy;
  final bool reauthorizingBrowser;
  final bool modalReauthorize;
  final ConnectionSummaryView? connection;
  final VoidCallback onCancelWebdav;
  final VoidCallback onBrowserBack;

  @override
  Widget build(BuildContext context) => switch (page) {
    RemotePage.connections => const SizedBox.shrink(),
    RemotePage.webdav =>
      modalReauthorize
          ? const SizedBox.shrink()
          : KIconAction(
              key: const Key('remote-back'),
              label: reauthorizingBrowser ? '返回选择密码库' : '返回远端连接',
              glyph: Glyph.back,
              onPressed: busy ? null : onCancelWebdav,
            ),
    RemotePage.browser => Row(
      mainAxisSize: MainAxisSize.min,
      spacing: KSpace.sm,
      children: [
        KIconAction(
          key: const Key('remote-back'),
          label: '返回远端连接',
          glyph: Glyph.back,
          onPressed: busy ? null : onBrowserBack,
        ),
        if (connection != null) KRemoteMark.provider(connection!.kind),
      ],
    ),
  };
}

class RemoteBrowserActionsMenu extends StatelessWidget {
  const RemoteBrowserActionsMenu({
    super.key,
    required this.busy,
    required this.canCreateHere,
    required this.onRefresh,
    required this.onCreateHere,
    required this.onReauthorize,
    required this.onManageConnections,
  });

  final bool busy;
  final bool canCreateHere;
  final VoidCallback onRefresh;
  final VoidCallback onCreateHere;
  final VoidCallback onReauthorize;
  final VoidCallback onManageConnections;

  @override
  Widget build(BuildContext context) => KMenuAnchor(
    alignEnd: true,
    adaptiveSheet: true,
    sheetTitle: '连接操作',
    outerWidth: KPopover.contextWidth,
    menuChildren: [
      KMenuRow(
        key: const Key('browser-refresh'),
        leading: const GlyphIcon(Glyph.refresh),
        label: '刷新',
        onPressed: busy ? null : onRefresh,
      ),
      if (canCreateHere)
        KMenuRow(
          key: const Key('browser-create-here'),
          leading: const GlyphIcon(Glyph.plus),
          label: '在此新建密码库',
          onPressed: busy ? null : onCreateHere,
        ),
      KMenuRow(
        key: const Key('browser-reauth'),
        leading: const GlyphIcon(Glyph.globe),
        label: '重新授权',
        onPressed: busy ? null : onReauthorize,
      ),
      KMenuRow(
        key: const Key('browser-manage'),
        leading: const GlyphIcon(Glyph.settings),
        label: '切换连接',
        onPressed: busy ? null : onManageConnections,
      ),
    ],
    builder: (context, controller) => KIconAction(
      key: const Key('remote-browser-menu'),
      label: '连接操作',
      glyph: Glyph.more,
      onPressed: busy
          ? null
          : () => controller.isOpen ? controller.close() : controller.open(),
    ),
  );
}

class RemotePanelBody extends StatelessWidget {
  const RemotePanelBody({
    super.key,
    required this.controller,
    required this.compact,
    required this.showCompactCancel,
    required this.pickFolderMode,
    required this.canCreateHere,
    required this.nameController,
    required this.urlController,
    required this.usernameController,
    required this.passwordController,
    required this.nameFocus,
    required this.urlFocus,
    required this.usernameFocus,
    required this.passwordFocus,
    required this.revealPassword,
    required this.onToggleRevealPassword,
    required this.moreFocusFor,
    required this.onBrowseFolder,
    required this.onReauthorizeConnection,
    required this.onDeleteConnection,
    required this.onConnectDropbox,
    required this.onAddWebdav,
    required this.onSubmitWebdav,
    required this.onCancelWebdav,
    required this.onRecoverAccess,
    required this.onClose,
    required this.onCreateHere,
    required this.onReauthorizeBrowser,
    required this.onOpenVault,
    this.onConfigureDropbox,
    this.onPickLocalFile,
  });

  final RemoteSourcesController controller;
  final bool compact;
  final bool showCompactCancel;
  final bool pickFolderMode;
  final bool canCreateHere;
  final TextEditingController nameController;
  final TextEditingController urlController;
  final TextEditingController usernameController;
  final TextEditingController passwordController;
  final FocusNode nameFocus;
  final FocusNode urlFocus;
  final FocusNode usernameFocus;
  final FocusNode passwordFocus;
  final bool revealPassword;
  final VoidCallback onToggleRevealPassword;
  final FocusNode Function(String id) moreFocusFor;
  final void Function(ConnectionSummaryView connection, String path)
  onBrowseFolder;
  final ValueChanged<ConnectionSummaryView> onReauthorizeConnection;
  final ValueChanged<ConnectionSummaryView> onDeleteConnection;
  final VoidCallback onConnectDropbox;
  final VoidCallback onAddWebdav;
  final VoidCallback onSubmitWebdav;
  final VoidCallback onCancelWebdav;
  final ValueChanged<AccessAction> onRecoverAccess;
  final VoidCallback onClose;
  final VoidCallback onCreateHere;
  final VoidCallback onReauthorizeBrowser;
  final ValueChanged<RemoteEntryView> onOpenVault;
  final VoidCallback? onConfigureDropbox;
  final VoidCallback? onPickLocalFile;

  @override
  Widget build(BuildContext context) {
    final connection = controller.connection;
    final busy = controller.busy;
    return switch (controller.page) {
      RemotePage.connections => RemoteConnectionsView(
        connections: controller.connections,
        busy: busy,
        busyKind: controller.busyKind,
        busyConnectionId: controller.busyConnectionId,
        error: controller.error,
        dropboxDisabled: controller.dropboxDisabled,
        pickFolderMode: pickFolderMode,
        onConfigureDropbox: onConfigureDropbox,
        onPickLocalFile: onPickLocalFile,
        onBrowseConnection: (conn) => onBrowseFolder(conn, '/'),
        onReauthorizeConnection: onReauthorizeConnection,
        onDeleteConnection: onDeleteConnection,
        onConnectDropbox: onConnectDropbox,
        onAddWebdav: onAddWebdav,
        moreFocusFor: moreFocusFor,
      ),
      RemotePage.webdav => WebdavFormView(
        compact: compact,
        showCompactCancel: showCompactCancel,
        busyRecoveryAction: controller.busyRecoveryAction,
        reauthorizing: controller.reauthorizing,
        networkRecovery: controller.isNetworkRecovery,
        busy: busy,
        busyKind: controller.busyKind,
        connection: connection,
        access: controller.access,
        error: controller.error,
        nameController: nameController,
        urlController: urlController,
        usernameController: usernameController,
        passwordController: passwordController,
        nameFocus: nameFocus,
        urlFocus: urlFocus,
        usernameFocus: usernameFocus,
        passwordFocus: passwordFocus,
        revealPassword: revealPassword,
        onToggleRevealPassword: onToggleRevealPassword,
        onSubmit: onSubmitWebdav,
        onCancel: onCancelWebdav,
        onRecoverAccess: onRecoverAccess,
        onClose: onClose,
      ),
      RemotePage.browser => RemoteBrowserView(
        connection: connection,
        browse: controller.browseForCurrentConnection,
        busy: busy,
        busyKind: controller.busyKind,
        persistentError: controller.persistentBrowserError
            ? controller.error
            : null,
        onRetry:
            controller.error != null &&
                controller.error != RemoteErrorView.authExpired &&
                connection != null
            ? () => onBrowseFolder(
                connection,
                controller.browseForCurrentConnection?.folderPath ?? '/',
              )
            : null,
        onReauthorize: controller.error == RemoteErrorView.authExpired
            ? onReauthorizeBrowser
            : null,
        pickFolderMode: pickFolderMode,
        onCreateHere: canCreateHere ? onCreateHere : null,
        onFolder: (path) => onBrowseFolder(connection!, path),
        onVault: onOpenVault,
      ),
    };
  }
}

class RemoteDeleteConfirmationDialog extends StatefulWidget {
  const RemoteDeleteConfirmationDialog({
    super.key,
    required this.connection,
    required this.onDelete,
    required this.onClose,
  });

  final ConnectionSummaryView connection;
  final Future<({bool deleted, RemoteErrorView? error})> Function(String id)
  onDelete;
  final ValueChanged<bool> onClose;

  @override
  State<RemoteDeleteConfirmationDialog> createState() =>
      _RemoteDeleteConfirmationDialogState();
}

class _RemoteDeleteConfirmationDialogState
    extends State<RemoteDeleteConfirmationDialog> {
  bool _busy = false;
  RemoteErrorView? _error;

  Future<void> _confirm() async {
    setState(() => _busy = true);
    final result = await widget.onDelete(widget.connection.id);
    if (!mounted) return;
    if (result.error != null) {
      setState(() {
        _error = result.error;
        _busy = false;
      });
    } else if (result.deleted) {
      widget.onClose(true);
    } else {
      setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) => PopScope<bool>(
    canPop: !_busy,
    child: KConfirmation(
      key: const Key('remote-delete'),
      title: '删除连接？',
      subject: widget.connection.displayName,
      detail: '仅删除本机连接与缓存，不影响远端文件',
      error: _error == null ? null : remoteErrorText(_error!),
      cancel: '取消',
      action: _busy ? '正在删除…' : '删除连接',
      danger: true,
      cancelKey: const Key('delete-connection-cancel'),
      actionKey: const Key('delete-connection-confirm'),
      onCancel: () {
        if (!_busy) widget.onClose(false);
      },
      onAction: _busy ? null : _confirm,
    ),
  );
}
