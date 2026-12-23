import 'package:material_ui/material_ui.dart';

import '../../src/rust/api/remote.dart';
import '../../theme/theme.dart';
import '../glyphs.dart';
import 'k_action.dart';
import 'k_context.dart';
import 'k_remote_status.dart';

export 'k_remote_inputs.dart';
export 'k_remote_status.dart';

class KRemoteBrowser extends StatelessWidget {
  const KRemoteBrowser({
    super.key,
    required this.connection,
    this.view,
    this.loading = false,
    this.loadingMessage,
    this.error,
    this.onRetry,
    this.onReauthorize,
    this.pickFolderMode = false,
    this.onCreateHere,
    required this.onFolder,
    required this.onVault,
  });
  final ConnectionSummaryView connection;
  final RemoteBrowseView? view;
  final bool loading;
  final String? loadingMessage;
  final String? error;
  final VoidCallback? onRetry, onReauthorize, onCreateHere;
  final bool pickFolderMode;
  final ValueChanged<String> onFolder;
  final ValueChanged<RemoteEntryView> onVault;

  Widget _buildBreadcrumbs(KUi ui, String path) {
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
      if (i == parts.length - 1) {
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
                  .copyWith(fontWeight: KTypeTokens.medium),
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
    return Semantics(
      label: '远端路径',
      child: Container(
        padding: const EdgeInsets.symmetric(
          horizontal: KSpace.sm,
          vertical: KSpace.xs,
        ),
        decoration: BoxDecoration(
          color: ui.colors.container,
          borderRadius: BorderRadius.circular(KRadius.control),
          border: Border.all(color: ui.colors.outline, width: KStroke.border),
        ),
        child: Wrap(
          crossAxisAlignment: WrapCrossAlignment.center,
          spacing: KSpace.xs,
          runSpacing: KSpace.xs,
          children: breadcrumbs,
        ),
      ),
    );
  }

  Widget _buildDisabledVaultRow(KUi ui, RemoteEntryView entry) {
    return Semantics(
      key: Key('remote-entry-${entry.path}'),
      enabled: false,
      label: '${entry.displayName}，仅可选择文件夹',
      child: Padding(
        padding: const EdgeInsets.all(KSpace.sm),
        child: Row(
          spacing: KSpace.md,
          children: [
            const KRemoteMark.vault(),
            Expanded(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    entry.displayName,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: ui
                        .style(ui.type.control, color: ui.disabled)
                        .copyWith(fontWeight: KTypeTokens.medium),
                  ),
                  Text(
                    '仅可选择文件夹',
                    style: ui.style(ui.type.caption, color: ui.disabled),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildEntryRow(KUi ui, RemoteEntryView entry) {
    if (pickFolderMode && entry.kind == RemoteEntryKindView.vault) {
      return _buildDisabledVaultRow(ui, entry);
    }
    return KListAction(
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
    );
  }

  Widget _buildEntryList(
    KUi ui,
    List<RemoteEntryView> entries, {
    required bool bounded,
  }) {
    return Container(
      padding: const EdgeInsets.all(KSpace.xs),
      decoration: BoxDecoration(
        color: ui.colors.container,
        borderRadius: BorderRadius.circular(KRadius.standardCard),
        border: Border.all(color: ui.colors.outline, width: KStroke.border),
      ),
      child: ListView.builder(
        primary: false,
        padding: EdgeInsets.zero,
        shrinkWrap: !bounded,
        physics: bounded ? null : const NeverScrollableScrollPhysics(),
        itemCount: entries.length,
        itemBuilder: (context, index) {
          final row = _buildEntryRow(ui, entries[index]);
          if (index == 0) return row;
          return Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Divider(
                height: KStroke.border,
                thickness: KStroke.border,
                indent: KSpace.xs + KIconSize.entrySlot + KSpace.md,
                endIndent: KSpace.md,
                color: ui.colors.outline,
              ),
              row,
            ],
          );
        },
      ),
    );
  }

  List<Widget> _buildErrorSection() {
    if (error == null) return const [];
    return [
      KRemoteStatus(message: error!),
      if (onReauthorize != null || onRetry != null) ...[
        const SizedBox(height: KSpace.sm),
        Wrap(
          spacing: KSpace.sm,
          runSpacing: KSpace.sm,
          children: [
            if (onReauthorize != null)
              KButton(
                '重新授权',
                key: const Key('reauthorize'),
                kind: KButtonKind.primary,
                onPressed: loading ? null : onReauthorize,
              ),
            if (onRetry != null)
              KButton(
                '重试',
                key: const Key('remote-retry'),
                kind: KButtonKind.tonal,
                onPressed: loading ? null : onRetry,
              ),
          ],
        ),
      ],
      const SizedBox(height: KSpace.md),
    ];
  }

  Widget _buildEmptyState(KUi ui) {
    return Container(
      key: const Key('remote-empty'),
      padding: const EdgeInsets.all(KSpace.xl),
      decoration: BoxDecoration(
        color: ui.colors.container,
        borderRadius: BorderRadius.circular(KRadius.standardCard),
        border: Border.all(color: ui.colors.outline, width: KStroke.border),
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.center,
        spacing: KSpace.md,
        children: [
          Text(
            pickFolderMode ? '此文件夹没有子文件夹' : '此文件夹没有密码库',
            textAlign: TextAlign.center,
            style: ui.style(ui.type.control, color: ui.colors.onSurfaceVariant),
          ),
          if (!pickFolderMode && onCreateHere != null)
            KButton(
              '在此新建密码库',
              key: const Key('remote-create-here'),
              kind: KButtonKind.primary,
              glyph: Glyph.plus,
              onPressed: loading ? null : onCreateHere,
            ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final ui = KUi.of(context);
    final activeView = view?.connectionId == connection.id ? view : null;
    final path = activeView?.folderPath ?? '/';
    final entries = activeView?.entries ?? const <RemoteEntryView>[];
    return LayoutBuilder(
      builder: (context, constraints) {
        final bounded = constraints.hasBoundedHeight;
        final list = !loading && activeView != null && entries.isNotEmpty
            ? _buildEntryList(ui, entries, bounded: bounded)
            : null;
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          mainAxisSize: bounded ? MainAxisSize.max : MainAxisSize.min,
          children: [
            _buildBreadcrumbs(ui, path),
            const SizedBox(height: KSpace.md),
            ..._buildErrorSection(),
            if (loading)
              KRemoteStatus(
                key: const Key('remote-loading'),
                message: loadingMessage ?? '正在读取远端文件夹…',
                error: false,
                loading: true,
              )
            else if (activeView != null && error == null && entries.isEmpty)
              _buildEmptyState(ui)
            else if (list != null)
              if (bounded) Expanded(child: list) else list,
          ],
        );
      },
    );
  }
}
