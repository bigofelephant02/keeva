import 'package:material_ui/material_ui.dart';

import '../../src/rust/api/remote.dart';
import '../../theme/theme.dart';
import '../glyphs.dart';
import 'k_action.dart';
import 'k_context.dart';
import 'k_tooltip.dart';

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

String formatRemoteSourceLabel(ConnectionKindView kind, String displayName) {
  final provider = sourceKindLabel(connectionSourceKind(kind));
  final trimmed = displayName.trim();
  return (trimmed.isEmpty || trimmed == provider)
      ? provider
      : '$trimmed · $provider';
}

bool hasDistinctRemoteDisplayName(ConnectionKindView kind, String displayName) {
  final trimmed = displayName.trim();
  return trimmed.isNotEmpty &&
      trimmed != sourceKindLabel(connectionSourceKind(kind));
}

enum _KRemoteMarkKind { dropbox, webdav, folder, vault }

/// 远端库的轻量来源图标。本机库不显示来源。
class KRemoteInlineMark extends StatelessWidget {
  const KRemoteInlineMark({super.key, required this.kind});
  final VaultSourceKindView kind;

  @override
  Widget build(BuildContext context) {
    final ui = KUi.of(context);
    final label = sourceKindLabel(kind);
    final (glyph, ink) = switch (kind) {
      VaultSourceKindView.dropbox => (Glyph.providerDropbox, ui.colors.blue),
      _ => (Glyph.providerWebdav, ui.colors.teal),
    };
    return Semantics(
      label: label,
      child: KTooltip(
        message: label,
        excludeFromSemantics: true,
        child: GlyphIcon(glyph, size: KIconSize.sm, color: ink),
      ),
    );
  }
}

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

/// Persistent remote failures and in-flight status stay within the active task panel.
class KRemoteStatus extends StatelessWidget {
  const KRemoteStatus({
    super.key,
    required this.message,
    this.error = true,
    this.loading = false,
  });
  final String message;
  final bool error;
  final bool loading;

  @override
  Widget build(BuildContext context) {
    final ui = KUi.of(context);
    final style = ui.style(
      ui.type.control,
      color: error ? ui.colors.onErrorContainer : ui.colors.onSurfaceVariant,
    );
    return Semantics(
      liveRegion: true,
      child: Container(
        padding: const EdgeInsets.all(KSpace.md),
        decoration: BoxDecoration(
          color: error ? ui.colors.errorContainer : ui.colors.containerHigh,
          borderRadius: BorderRadius.circular(KRadius.control),
        ),
        child: loading
            ? Row(
                spacing: KSpace.sm,
                children: [
                  KSpinner(color: ui.colors.primary),
                  Expanded(child: Text(message, style: style)),
                ],
              )
            : Text(message, style: style),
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
