import 'package:material_ui/material_ui.dart';

import '../src/rust/api/remote.dart';
import '../theme/theme.dart';
import '../ui/glyphs.dart';
import '../ui/ui.dart';
import 'access_feedback.dart';
import 'remote_sources_controller.dart';

class RemoteConnectionsView extends StatelessWidget {
  const RemoteConnectionsView({
    super.key,
    required this.connections,
    required this.busy,
    required this.busyKind,
    required this.busyConnectionId,
    required this.error,
    this.dropboxDisabled = false,
    this.pickFolderMode = false,
    this.onConfigureDropbox,
    required this.onBrowseConnection,
    required this.onReauthorizeConnection,
    required this.onDeleteConnection,
    required this.onConnectDropbox,
    required this.onAddWebdav,
    required this.moreFocusFor,
    this.onPickLocalFile,
  });

  final List<ConnectionSummaryView> connections;
  final bool busy;
  final RemoteBusyKind? busyKind;
  final String? busyConnectionId;
  final RemoteErrorView? error;
  final bool dropboxDisabled;
  final bool pickFolderMode;
  final VoidCallback? onConfigureDropbox;
  final ValueChanged<ConnectionSummaryView> onBrowseConnection;
  final ValueChanged<ConnectionSummaryView> onReauthorizeConnection;
  final ValueChanged<ConnectionSummaryView> onDeleteConnection;
  final VoidCallback onConnectDropbox;
  final VoidCallback onAddWebdav;
  final FocusNode Function(String connectionId) moreFocusFor;
  final VoidCallback? onPickLocalFile;

  Widget _providerRow(
    KUi ui, {
    required Key key,
    required ConnectionKindView kind,
    required String label,
    required VoidCallback onPressed,
    bool loading = false,
    Key? loadingKey,
    bool enabled = true,
  }) => IgnorePointer(
    ignoring: busy || !enabled,
    child: KListAction(
      key: key,
      cornerRadius: KRadius.row,
      label: label,
      onPressed: () {
        if (!busy && enabled) onPressed();
      },
      child: Padding(
        padding: const EdgeInsets.all(KSpace.sm),
        child: Row(
          spacing: KSpace.md,
          children: [
            KRemoteMark.provider(kind),
            Expanded(
              child: Text(
                label,
                style: ui
                    .style(
                      ui.type.control,
                      color: enabled || loading
                          ? ui.colors.onSurface
                          : ui.disabled,
                    )
                    .copyWith(fontWeight: KTypeTokens.medium),
              ),
            ),
            if (loading)
              KSpinner(key: loadingKey)
            else
              GlyphIcon(
                Glyph.chevronRight,
                size: KIconSize.sm,
                color: enabled ? ui.colors.onSurfaceVariant : ui.disabled,
              ),
          ],
        ),
      ),
    ),
  );

  Widget _localFileGroup(KUi ui) => KRemoteGroup(
    children: [
      IgnorePointer(
        ignoring: busy,
        child: KListAction(
          key: const Key('open-local-file'),
          cornerRadius: KRadius.row,
          label: '本机文件…',
          onPressed: () {
            if (!busy) onPickLocalFile!();
          },
          child: Padding(
            padding: const EdgeInsets.all(KSpace.sm),
            child: Row(
              spacing: KSpace.md,
              children: [
                SizedBox.square(
                  dimension: KIconSize.entrySlot,
                  child: DecoratedBox(
                    decoration: BoxDecoration(
                      color: ui.colors.containerHigh,
                      borderRadius: BorderRadius.circular(
                        KRadius.navigationMark,
                      ),
                    ),
                    child: Center(
                      child: IconTheme(
                        data: IconThemeData(
                          size: KIconSize.md,
                          color: busy
                              ? ui.disabled
                              : ui.colors.onSurfaceVariant,
                        ),
                        child: const GlyphIcon(Glyph.folder),
                      ),
                    ),
                  ),
                ),
                Expanded(
                  child: Text(
                    '本机文件…',
                    style: ui
                        .style(
                          ui.type.control,
                          color: busy ? ui.disabled : ui.colors.onSurface,
                        )
                        .copyWith(fontWeight: KTypeTokens.medium),
                  ),
                ),
                GlyphIcon(
                  Glyph.chevronRight,
                  size: KIconSize.sm,
                  color: busy ? ui.disabled : ui.colors.onSurfaceVariant,
                ),
              ],
            ),
          ),
        ),
      ),
    ],
  );

  Widget _connectionMenu(ConnectionSummaryView connection) => KMenuAnchor(
    alignEnd: true,
    adaptiveSheet: true,
    sheetTitle: '连接操作',
    outerWidth: KPopover.contextWidth,
    menuChildren: [
      KMenuRow(
        key: Key('browse-${connection.id}'),
        leading: const GlyphIcon(Glyph.folder),
        label: pickFolderMode ? '浏览文件夹' : '浏览密码库',
        onPressed: busy ? null : () => onBrowseConnection(connection),
      ),
      KMenuRow(
        key: Key('reauth-${connection.id}'),
        leading: const GlyphIcon(Glyph.globe),
        label: '重新授权',
        onPressed: busy ? null : () => onReauthorizeConnection(connection),
      ),
      const Padding(
        padding: EdgeInsets.symmetric(vertical: KSpace.xs),
        child: Divider(height: KStroke.border),
      ),
      KMenuRow(
        key: Key('delete-${connection.id}'),
        destructive: true,
        leading: const GlyphIcon(Glyph.trash),
        label: '删除连接',
        onPressed: busy ? null : () => onDeleteConnection(connection),
      ),
    ],
    builder: (context, controller) => KIconAction(
      key: Key('more-${connection.id}'),
      focusNode: moreFocusFor(connection.id),
      label: '连接操作 · ${connection.displayName}',
      glyph: Glyph.more,
      onPressed: busy
          ? null
          : () => controller.isOpen ? controller.close() : controller.open(),
    ),
  );

  Widget _connectionRow(KUi ui, ConnectionSummaryView connection) => Row(
    spacing: KSpace.xs,
    children: [
      Expanded(
        child: IgnorePointer(
          ignoring: busy,
          child: KListAction(
            key: Key('connection-${connection.id}'),
            cornerRadius: KRadius.row,
            label: connection.displayName,
            onPressed: () {
              if (!busy) onBrowseConnection(connection);
            },
            child: Padding(
              padding: const EdgeInsets.all(KSpace.sm),
              child: Row(
                spacing: KSpace.md,
                children: [
                  KRemoteMark.provider(connection.kind),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text(
                          connection.displayName,
                          style: ui
                              .style(
                                ui.type.control,
                                color: busy ? ui.disabled : ui.colors.onSurface,
                              )
                              .copyWith(fontWeight: KTypeTokens.medium),
                        ),
                        if (hasDistinctRemoteDisplayName(
                          connection.kind,
                          connection.displayName,
                        ))
                          Text(
                            sourceKindLabel(
                              connectionSourceKind(connection.kind),
                            ),
                            style: ui.style(
                              ui.type.caption,
                              color: busy
                                  ? ui.disabled
                                  : ui.colors.onSurfaceVariant,
                            ),
                          ),
                      ],
                    ),
                  ),
                  GlyphIcon(
                    Glyph.chevronRight,
                    size: KIconSize.sm,
                    color: busy ? ui.disabled : ui.colors.onSurfaceVariant,
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
      if (busyKind == RemoteBusyKind.reauthorizeDropbox &&
          busyConnectionId == connection.id)
        SizedBox.square(
          key: Key('reauth-loading-${connection.id}'),
          dimension: ui.metrics.target,
          child: const Center(child: KSpinner()),
        )
      else
        _connectionMenu(connection),
    ],
  );

  Widget _providerGroup(KUi ui) => KRemoteGroup(
    children: [
      _providerRow(
        ui,
        key: const Key('add-dropbox'),
        kind: ConnectionKindView.dropbox,
        label: 'Dropbox',
        onPressed: onConnectDropbox,
        loading: busyKind == RemoteBusyKind.connectDropbox,
        loadingKey: const Key('add-dropbox-loading'),
        enabled: !busy || busyKind == RemoteBusyKind.connectDropbox,
      ),
      _providerRow(
        ui,
        key: const Key('add-webdav'),
        kind: ConnectionKindView.webDav,
        label: 'WebDAV',
        onPressed: onAddWebdav,
        enabled: !busy,
      ),
    ],
  );

  Widget _sectionHeading(KUi ui, String text) => Padding(
    padding: const EdgeInsets.only(bottom: KSpace.xs),
    child: Text(
      text,
      style: ui
          .style(ui.type.caption, color: ui.colors.onSurfaceVariant)
          .copyWith(fontWeight: KTypeTokens.medium),
    ),
  );

  @override
  Widget build(BuildContext context) {
    final ui = KUi.of(context);
    final dropboxBusy =
        busyKind == RemoteBusyKind.connectDropbox ||
        busyKind == RemoteBusyKind.reauthorizeDropbox;
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (onPickLocalFile != null) ...[
          _localFileGroup(ui),
          const SizedBox(height: KSpace.md),
        ],
        if (connections.isNotEmpty) ...[
          _sectionHeading(ui, '已有连接'),
          KRemoteGroup(
            children: [
              for (final connection in connections)
                _connectionRow(ui, connection),
            ],
          ),
          const SizedBox(height: KSpace.md),
        ],
        _sectionHeading(ui, '添加连接'),
        _providerGroup(ui),
        if (dropboxBusy) ...[
          const SizedBox(height: KSpace.md),
          KRemoteStatus(
            key: const Key('remote-connections-loading'),
            message: busyKind == RemoteBusyKind.reauthorizeDropbox
                ? '正在重新授权 Dropbox…'
                : '正在连接 Dropbox…',
            error: false,
            loading: true,
          ),
        ],
        if (dropboxDisabled) ...[
          const SizedBox(height: KSpace.md),
          KRemoteStatus(
            key: const Key('remote-dropbox-disabled'),
            message: '请先在设置中配置 Dropbox App Key',
            actionLabel: onConfigureDropbox == null ? null : '去配置',
            actionKey: const Key('remote-configure-dropbox'),
            onAction: onConfigureDropbox,
          ),
        ],
        if (error != null) ...[
          const SizedBox(height: KSpace.md),
          KRemoteStatus(message: remoteErrorText(error!)),
        ],
      ],
    );
  }
}
