import 'package:material_ui/material_ui.dart';

import '../host/effect_host.dart' show fileManagerRevealLabel;
import '../src/rust/api/access.dart';
import '../src/rust/api/remote.dart';
import '../src/rust/api/workspace.dart' show WriteRestrictionView;
import '../theme/theme.dart';
import '../ui/glyphs.dart';
import '../ui/ui.dart';
import 'access_feedback.dart' show VaultLabel;
import 'shared/core_labels.dart';

/// Shared metadata body used by both compact modal and desktop popover variants
/// of `VaultInfoPanel`.
class VaultInfoBody extends StatelessWidget {
  const VaultInfoBody({
    super.key,
    required this.vault,
    required this.showReveal,
    this.onReveal,
    this.onForget,
    this.forgetKey,
    this.status,
    this.writeRestriction,
    this.alwaysShowFileName = false,
  });

  final VaultSummary vault;

  /// Keeps the file name row even when it equals the vault name.
  final bool alwaysShowFileName;
  final bool showReveal;
  final VoidCallback? onReveal;
  final VoidCallback? onForget;
  final Key? forgetKey;
  final String? status;
  final WriteRestrictionView? writeRestriction;

  @override
  Widget build(BuildContext context) {
    final ui = KUi.of(context);
    final colors = ui.colors;
    final minor = vault.kdbxMinor;
    final muted = ui.style(
      KTypeTokens.infoLabel,
      color: colors.onSurfaceVariant,
    );
    final valueStyle = ui.style(KTypeTokens.infoValue);
    final showFinder = showReveal && vault.canRevealInFileManager;
    final sourceWidget = _remoteSourceValue(colors, valueStyle);
    final version = Text(
      minor == null ? '未知' : 'KDBX 4.$minor',
      key: minor == null ? const Key('vault-info-version-unknown') : null,
      textAlign: TextAlign.end,
      style: minor == null
          ? ui.style(KTypeTokens.infoValue, color: colors.onSurfaceVariant)
          : valueStyle,
    );
    final fileName = fallbackFileName(vault.fileName);
    final showFileName = alwaysShowFileName || vault.label != fileName;
    final hasActions = showFinder || onForget != null;
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (showFileName) _textRow('文件名', fileName, muted, valueStyle),
        if (vault.directory.trim().isNotEmpty)
          _stackedRow('所在目录', vault.directory, muted, valueStyle),
        if (sourceWidget != null) _widgetRow('来源', sourceWidget, muted),
        if (writeRestriction == WriteRestrictionView.offlineCache)
          _textRow('模式', '离线缓存 · 只读', muted, valueStyle),
        _widgetRow('格式版本', version, muted),
        if (status case final reason?
            when writeRestriction != WriteRestrictionView.offlineCache) ...[
          const SizedBox(height: KSpace.xs),
          Text(reason, style: muted),
        ],
        if (hasActions) ...[
          const SizedBox(height: KSpace.xs),
          Divider(
            height: KStroke.border,
            thickness: KStroke.border,
            color: colors.outline,
          ),
          const SizedBox(height: KSpace.xs),
        ],
        if (showFinder)
          KMenuRow(
            key: const Key('vault-info-reveal'),
            label: fileManagerRevealLabel(Theme.of(context).platform),
            leading: GlyphIcon(
              Glyph.folder,
              size: ui.metrics.buttonIcon,
              color: colors.primary,
            ),
            closeOnPressed: false,
            onPressed: onReveal,
          ),
        if (onForget case final forget?)
          KMenuRow(
            key: forgetKey,
            label: '从最近打开中移除',
            destructive: true,
            leading: GlyphIcon(
              Glyph.removeItem,
              size: ui.metrics.buttonIcon,
              color: colors.error,
            ),
            closeOnPressed: false,
            onPressed: forget,
          ),
      ],
    );
  }

  Widget _stackedRow(
    String label,
    String value,
    TextStyle muted,
    TextStyle valueStyle,
  ) => Padding(
    padding: const EdgeInsets.symmetric(vertical: KSpace.iconLabel),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(label, style: muted),
        const SizedBox(height: KSpace.xs),
        Text(value, style: valueStyle),
      ],
    ),
  );

  Widget _textRow(
    String label,
    String value,
    TextStyle muted,
    TextStyle valueStyle,
  ) => Padding(
    padding: const EdgeInsets.symmetric(vertical: KSpace.iconLabel),
    child: Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      spacing: KSpace.md,
      children: [
        Padding(
          padding: const EdgeInsets.only(top: KStroke.border),
          child: Text(label, style: muted),
        ),
        Expanded(
          child: Text(value, textAlign: TextAlign.end, style: valueStyle),
        ),
      ],
    ),
  );

  Widget _widgetRow(String label, Widget trailing, TextStyle muted) => Padding(
    padding: const EdgeInsets.symmetric(vertical: KSpace.iconLabel),
    child: Row(
      crossAxisAlignment: CrossAxisAlignment.center,
      spacing: KSpace.md,
      children: [
        Text(label, style: muted),
        Expanded(
          child: Align(
            alignment: AlignmentDirectional.centerEnd,
            child: trailing,
          ),
        ),
      ],
    ),
  );

  Widget? _remoteSourceValue(KColors colors, TextStyle valueStyle) {
    switch (vault.sourceKind) {
      case VaultSourceKindView.local:
        return null;
      case VaultSourceKindView.dropbox:
        return Row(
          mainAxisSize: MainAxisSize.min,
          spacing: KSpace.xs,
          children: [
            GlyphIcon(
              Glyph.providerDropbox,
              size: KIconSize.sm,
              color: colors.blue,
            ),
            Text('Dropbox', style: valueStyle),
          ],
        );
      case VaultSourceKindView.webDav:
        final label = vault.sourceLabel?.trim();
        return Row(
          mainAxisSize: MainAxisSize.min,
          spacing: KSpace.xs,
          children: [
            GlyphIcon(
              Glyph.providerWebdav,
              size: KIconSize.sm,
              color: colors.teal,
            ),
            Flexible(
              child: Text(
                label != null && label.isNotEmpty ? label : 'WebDAV',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: valueStyle,
              ),
            ),
          ],
        );
    }
  }
}
