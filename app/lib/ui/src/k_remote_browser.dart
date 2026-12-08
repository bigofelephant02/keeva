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
    final c = ui.colors;
    final (bg, fg, glyph, label) = switch (kind) {
      VaultSourceKindView.local => (
        c.neutralC,
        c.onNeutralC,
        Glyph.folder,
        '本机',
      ),
      VaultSourceKindView.webDav => (
        c.tealC,
        c.onTealC,
        Glyph.providerWebdav,
        'WebDAV',
      ),
      VaultSourceKindView.dropbox => (
        c.blueC,
        c.onBlueC,
        Glyph.providerDropbox,
        'Dropbox',
      ),
    };
    return Container(
      padding: const EdgeInsets.symmetric(
        horizontal: KControlShared.chipPadH,
        vertical: KControlShared.chipPadV,
      ),
      decoration: BoxDecoration(
        color: bg,
        borderRadius: BorderRadius.circular(KRadius.chip),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        spacing: KSpace.xs,
        children: [
          GlyphIcon(glyph, size: KIconSize.sm, color: fg),
          Flexible(
            child: Text(
              label,
              maxLines: 1,
              softWrap: false,
              overflow: TextOverflow.ellipsis,
              style: ui.style(ui.type.caption, color: fg),
            ),
          ),
        ],
      ),
    );
  }
}

enum _KRemoteMarkKind { dropbox, webdav, folder, vault }

/// Rounded square icon container used by remote providers, folders and vaults.
class KRemoteMark extends StatelessWidget {
  const KRemoteMark.provider(
    ConnectionKindView kind, {
    super.key,
    this.compact = false,
  }) : _kind = kind == ConnectionKindView.dropbox
           ? _KRemoteMarkKind.dropbox
           : _KRemoteMarkKind.webdav;

  const KRemoteMark.folder({super.key})
    : _kind = _KRemoteMarkKind.folder,
      compact = false;

  const KRemoteMark.vault({super.key})
    : _kind = _KRemoteMarkKind.vault,
      compact = false;

  final _KRemoteMarkKind _kind;
  final bool compact;

  @override
  Widget build(BuildContext context) {
    final c = KUi.of(context).colors;
    final (bg, fg, glyph) = switch (_kind) {
      _KRemoteMarkKind.dropbox => (c.blueC, c.onBlueC, Glyph.providerDropbox),
      _KRemoteMarkKind.webdav => (c.tealC, c.onTealC, Glyph.providerWebdav),
      _KRemoteMarkKind.folder => (c.orangeC, c.onOrangeC, Glyph.folder),
      _KRemoteMarkKind.vault => (c.blueC, c.onBlueC, Glyph.vault),
    };
    return Container(
      width: compact ? KIconSize.lg : KIconSize.entrySlot,
      height: compact ? KIconSize.lg : KIconSize.entrySlot,
      alignment: Alignment.center,
      decoration: BoxDecoration(
        color: bg,
        borderRadius: BorderRadius.circular(
          compact ? KRadius.chip : KRadius.navigationMark,
        ),
      ),
      child: GlyphIcon(
        glyph,
        size: compact ? KIconSize.sm : KIconSize.md,
        color: fg,
      ),
    );
  }
}

/// Inset grouped container for remote connection and directory rows.
class KRemoteGroup extends StatelessWidget {
  const KRemoteGroup({super.key, required this.children});
  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    final ui = KUi.of(context);
    return Container(
      padding: const EdgeInsets.all(KSpace.xs),
      decoration: BoxDecoration(
        color: ui.colors.container,
        borderRadius: BorderRadius.circular(KRadius.standardCard),
        border: Border.all(color: ui.colors.outline, width: KStroke.border),
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          for (var i = 0; i < children.length; i++) ...[
            if (i > 0)
              Divider(
                height: KStroke.border,
                thickness: KStroke.border,
                indent: KSpace.xs + KIconSize.entrySlot + KSpace.md,
                endIndent: KSpace.md,
                color: ui.colors.outline,
              ),
            children[i],
          ],
        ],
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
    final parts = <({Key key, String label, String path})>[
      (key: const Key('remote-root'), label: connection.displayName, path: '/'),
    ];
    for (final segment in segments) {
      ancestor = '$ancestor/$segment';
      parts.add((
        key: Key('remote-breadcrumb-$ancestor'),
        label: segment,
        path: ancestor,
      ));
    }
    final breadcrumbs = <Widget>[];
    for (var i = 0; i < parts.length; i++) {
      if (i > 0) {
        breadcrumbs.add(
          GlyphIcon(
            Glyph.chevronRight,
            size: KIconSize.sm,
            color: ui.colors.onSurfaceVariant,
          ),
        );
      }
      final part = parts[i];
      final current = i == parts.length - 1;
      if (current) {
        breadcrumbs.add(
          Padding(
            key: part.key,
            padding: const EdgeInsets.symmetric(
              horizontal: KSpace.sm,
              vertical: KSpace.xs,
            ),
            child: Text(
              part.label,
              style: ui
                  .style(ui.type.caption, color: ui.colors.onSurface)
                  .copyWith(fontWeight: KTypeTokens.semibold),
            ),
          ),
        );
      } else {
        breadcrumbs.add(
          KButton(
            part.label,
            key: part.key,
            kind: KButtonKind.quiet,
            layout: KButtonLayout.compact,
            textRole: ui.type.caption,
            onPressed: loading ? null : () => onFolder(part.path),
          ),
        );
      }
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        Semantics(
          label: '远端路径',
          child: Container(
            padding: const EdgeInsets.symmetric(
              horizontal: KSpace.sm,
              vertical: KSpace.xs,
            ),
            decoration: BoxDecoration(
              color: ui.colors.container,
              borderRadius: BorderRadius.circular(KRadius.control),
              border: Border.all(
                color: ui.colors.outline,
                width: KStroke.border,
              ),
            ),
            child: Wrap(
              crossAxisAlignment: WrapCrossAlignment.center,
              spacing: KSpace.xs,
              runSpacing: KSpace.xs,
              children: breadcrumbs,
            ),
          ),
        ),
        const SizedBox(height: KSpace.md),
        if (error != null) ...[
          KRemoteStatus(message: error!),
          if (onReauthorize != null) ...[
            const SizedBox(height: KSpace.sm),
            KButton(
              '重新授权',
              key: const Key('reauthorize'),
              kind: KButtonKind.tonal,
              onPressed: loading ? null : onReauthorize,
            ),
          ],
          if (onRetry != null) ...[
            const SizedBox(height: KSpace.sm),
            KButton(
              '重试',
              key: const Key('remote-retry'),
              kind: KButtonKind.tonal,
              onPressed: loading ? null : onRetry,
            ),
          ],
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
        else if (view != null && view.entries.isNotEmpty)
          KRemoteGroup(
            children: [
              for (final entry in view.entries)
                KListAction(
                  key: Key('remote-entry-${entry.path}'),
                  cornerRadius: KRadius.row,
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
                      spacing: KSpace.md,
                      children: [
                        entry.kind == RemoteEntryKindView.folder
                            ? const KRemoteMark.folder()
                            : const KRemoteMark.vault(),
                        Expanded(
                          child: Text(
                            entry.displayName,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: ui
                                .style(ui.type.control)
                                .copyWith(fontWeight: KTypeTokens.medium),
                          ),
                        ),
                        if (entry.kind == RemoteEntryKindView.folder)
                          GlyphIcon(
                            Glyph.chevronRight,
                            size: KIconSize.sm,
                            color: ui.colors.onSurfaceVariant,
                          ),
                      ],
                    ),
                  ),
                ),
            ],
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
