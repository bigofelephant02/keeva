import 'package:material_ui/material_ui.dart';

import '../../src/rust/api/remote.dart';
import '../../theme/theme.dart';
import '../glyphs.dart';
import 'k_action.dart';
import 'k_context.dart';

String sourceKindLabel(VaultSourceKindView kind) => switch (kind) {
  VaultSourceKindView.local => '本机',
  VaultSourceKindView.webDav => 'WebDAV',
  VaultSourceKindView.dropbox => 'Dropbox',
};

VaultSourceKindView connectionSourceKind(ConnectionKindView kind) =>
    switch (kind) {
      ConnectionKindView.webDav => VaultSourceKindView.webDav,
      ConnectionKindView.dropbox => VaultSourceKindView.dropbox,
    };

/// Source labels contain no server address, account or authorization token.
class KSourceBadge extends StatelessWidget {
  const KSourceBadge({super.key, required this.kind});
  final VaultSourceKindView kind;

  @override
  Widget build(BuildContext context) {
    final ui = KUi.of(context);
    return Container(
      padding: const EdgeInsets.symmetric(
        horizontal: KControlShared.chipPadH,
        vertical: KControlShared.chipPadV,
      ),
      decoration: BoxDecoration(
        color: ui.colors.containerHigh,
        borderRadius: BorderRadius.circular(KRadius.chip),
      ),
      child: Text(
        sourceKindLabel(kind),
        style: ui.style(ui.type.caption, color: ui.colors.onSurfaceVariant),
      ),
    );
  }
}

/// Both remote providers use the same projected folder and vault rows.
class KRemoteBrowser extends StatelessWidget {
  const KRemoteBrowser({
    super.key,
    required this.connection,
    this.view,
    this.loading = false,
    this.error,
    this.onRetry,
    this.onReauthorize,
    required this.onFolder,
    required this.onVault,
  });
  final ConnectionSummaryView connection;
  final RemoteBrowseView? view;
  final bool loading;
  final String? error;
  final VoidCallback? onRetry, onReauthorize;
  final ValueChanged<String> onFolder;
  final ValueChanged<RemoteEntryView> onVault;

  @override
  Widget build(BuildContext context) {
    final ui = KUi.of(context);
    final view = this.view?.connectionId == connection.id ? this.view : null;
    final path = view?.folderPath ?? '/';
    // This is presentation of Core's folder path, not URL parsing.
    final segments = path.split('/').where((segment) => segment.isNotEmpty);
    var ancestor = '';
    final breadcrumbs = <Widget>[
      KButton(
        '根目录',
        key: const Key('remote-root'),
        kind: KButtonKind.quiet,
        onPressed: loading ? null : () => onFolder('/'),
      ),
    ];
    for (final segment in segments) {
      ancestor = '$ancestor/$segment';
      final destination = ancestor;
      breadcrumbs.add(
        KButton(
          segment,
          key: Key('remote-breadcrumb-$destination'),
          kind: KButtonKind.quiet,
          onPressed: loading ? null : () => onFolder(destination),
        ),
      );
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        Row(
          spacing: KSpace.sm,
          children: [
            KSourceBadge(kind: connectionSourceKind(connection.kind)),
            Expanded(
              child: Text(
                connection.displayName,
                style: ui.style(ui.type.control),
              ),
            ),
          ],
        ),
        const SizedBox(height: KSpace.md),
        Semantics(
          label: '远端路径',
          child: Wrap(
            spacing: KSpace.xs,
            runSpacing: KSpace.xs,
            children: breadcrumbs,
          ),
        ),
        const SizedBox(height: KSpace.md),
        if (error != null) ...[
          KRemoteStatus(message: error!),
          if (onReauthorize != null)
            KButton(
              '重新授权',
              key: const Key('reauthorize'),
              kind: KButtonKind.tonal,
              onPressed: loading ? null : onReauthorize,
            ),
          if (onRetry != null)
            KButton(
              '重试',
              key: const Key('remote-retry'),
              kind: KButtonKind.tonal,
              onPressed: loading ? null : onRetry,
            ),
          const SizedBox(height: KSpace.md),
        ],
        if (loading)
          KRemoteStatus(
            key: const Key('remote-loading'),
            message: '正在读取远端文件夹…',
            error: false,
          )
        else if (view != null && error == null && view.entries.isEmpty)
          const KRemoteStatus(
            key: Key('remote-empty'),
            message: '此文件夹没有密码库',
            error: false,
          )
        else if (view != null)
          for (final entry in view.entries)
            Padding(
              padding: const EdgeInsets.only(bottom: KSpace.xs),
              child: KListAction(
                key: Key('remote-entry-${entry.path}'),
                label: entry.displayName,
                onPressed: () {
                  if (loading) return;
                  switch (entry.kind) {
                    case RemoteEntryKindView.folder:
                      onFolder(entry.path);
                    case RemoteEntryKindView.vault:
                      onVault(entry);
                  }
                },
                child: Padding(
                  padding: const EdgeInsets.all(KSpace.sm),
                  child: Row(
                    spacing: KSpace.sm,
                    children: [
                      GlyphIcon(
                        entry.kind == RemoteEntryKindView.folder
                            ? Glyph.folder
                            : Glyph.vault,
                        size: ui.metrics.icon,
                      ),
                      Expanded(
                        child: Text(
                          entry.displayName,
                          style: ui.style(ui.type.control),
                        ),
                      ),
                      if (entry.kind == RemoteEntryKindView.folder)
                        RotatedBox(
                          quarterTurns: 2,
                          child: GlyphIcon(Glyph.back, size: ui.metrics.icon),
                        ),
                    ],
                  ),
                ),
              ),
            ),
        const SizedBox(height: KSpace.md),
        Text(
          '密钥文件仍只从本机选择。',
          key: const Key('remote-keyfile-hint'),
          style: ui.style(ui.type.caption, color: ui.colors.onSurfaceVariant),
        ),
      ],
    );
  }
}

/// Persistent remote failures stay within the active task panel.
class KRemoteStatus extends StatelessWidget {
  const KRemoteStatus({super.key, required this.message, this.error = true});
  final String message;
  final bool error;

  @override
  Widget build(BuildContext context) {
    final ui = KUi.of(context);
    return Semantics(
      liveRegion: true,
      child: Container(
        padding: const EdgeInsets.all(KSpace.md),
        decoration: BoxDecoration(
          color: error ? ui.colors.errorContainer : ui.colors.containerHigh,
          borderRadius: BorderRadius.circular(KRadius.control),
        ),
        child: Text(
          message,
          style: ui.style(
            ui.type.control,
            color: error
                ? ui.colors.onErrorContainer
                : ui.colors.onSurfaceVariant,
          ),
        ),
      ),
    );
  }
}

/// This mode is projected by Core; navigation and clipboard actions stay available.
class KOfflineCacheBanner extends StatelessWidget {
  const KOfflineCacheBanner({super.key});

  @override
  Widget build(BuildContext context) {
    final ui = KUi.of(context);
    return Semantics(
      liveRegion: true,
      child: Container(
        padding: const EdgeInsets.all(KSpace.md),
        decoration: BoxDecoration(
          color: ui.colors.orangeC,
          borderRadius: BorderRadius.circular(KRadius.control),
        ),
        child: Row(
          spacing: KSpace.sm,
          children: [
            GlyphIcon(
              Glyph.wifi,
              size: ui.metrics.icon,
              color: ui.colors.onOrangeC,
            ),
            Expanded(
              child: Text(
                '正在查看本机离线缓存。此密码库为只读。',
                style: ui.style(ui.type.control, color: ui.colors.onOrangeC),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
