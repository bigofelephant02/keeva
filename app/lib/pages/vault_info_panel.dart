import 'package:flutter/services.dart' show LogicalKeyboardKey;
import 'package:material_ui/material_ui.dart';

import '../src/rust/api/access.dart';
import '../src/rust/api/remote.dart';
import '../src/rust/api/workspace.dart' show WriteRestrictionView;
import '../theme/theme.dart';
import '../ui/glyphs.dart';
import '../ui/ui.dart';
import 'access_feedback.dart';

/// 库信息浮层。宽屏贴菜单右侧或锚点旁侧，紧凑宽度下居中模态展示并配遮罩。
class VaultInfoPanel extends StatelessWidget {
  const VaultInfoPanel({
    super.key,
    required this.vault,
    required this.anchor,
    required this.groupId,
    required this.onClose,
    this.onReveal,
    this.onForget,
    this.forgetKey,
    this.showReveal = true,
    this.beside,
    this.alignLeft,
    this.status,
    this.writeRestriction,
  });
  final VaultSummary vault;
  final Rect anchor;
  final double? beside;
  final double? alignLeft;
  final Object groupId;
  final VoidCallback onClose;
  final VoidCallback? onReveal;
  final VoidCallback? onForget;
  final Key? forgetKey;
  final bool showReveal;
  final String? status;
  final WriteRestrictionView? writeRestriction;

  @override
  Widget build(BuildContext context) {
    final ui = KUi.of(context);
    final colors = ui.colors;
    final size = MediaQuery.sizeOf(context);
    final compact = size.width < KBreakpoint.medium;
    final chrome = KWindowChrome.paddingOf(context);
    const inset = KPopover.edgeInset, gap = KPopover.anchorGap;
    final width = compact
        ? (size.width - inset * 2 - chrome.horizontal).clamp(
            0.0,
            KConfirm.compactMax,
          )
        : (size.width - inset * 2).clamp(0.0, KPopover.infoWidth);
    final minor = vault.kdbxMinor;
    final muted = ui.style(
      KTypeTokens.infoLabel,
      color: colors.onSurfaceVariant,
    );
    // KButton 已内置此间距。字段正文与 Finder 图标共用阅读轴。
    final fieldPadding = EdgeInsets.symmetric(
      horizontal: ui.metrics.buttonPadH,
      vertical: KSpace.sm,
    );
    final divider = Divider(
      height: KStroke.border,
      thickness: KStroke.border,
      color: colors.outline,
    );

    Widget field(String label, String value) => Padding(
      padding: fieldPadding,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(label, style: muted),
          const SizedBox(height: KSpace.xs),
          Text(value, style: ui.style(KTypeTokens.infoValue)),
        ],
      ),
    );

    final version = minor == null
        ? Text(
            '未知',
            key: const Key('vault-info-version-unknown'),
            style: ui.style(
              KTypeTokens.infoValue,
              color: colors.onSurfaceVariant,
            ),
          )
        : Container(
            padding: const EdgeInsets.symmetric(
              horizontal: KControlShared.chipPadH,
              vertical: KControlShared.chipPadV,
            ),
            decoration: BoxDecoration(
              color: colors.tealC,
              borderRadius: BorderRadius.circular(KRadius.chip),
            ),
            child: Text(
              'KDBX 4.$minor',
              style: ui
                  .style(KTypeTokens.infoValue, color: colors.onTealC)
                  .copyWith(fontWeight: KTypeTokens.semibold),
            ),
          );

    final content = Material(
      type: MaterialType.transparency,
      child: SizedBox(
        width: width,
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(KPopover.infoPad),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  Container(
                    width: KPopover.headerIcon,
                    height: KPopover.headerIcon,
                    decoration: BoxDecoration(
                      color: colors.primaryContainer,
                      borderRadius: BorderRadius.circular(KRadius.control),
                    ),
                    child: Center(
                      child: IdentityGlyphIcon(
                        IdentityGlyph.vault,
                        size: ui.metrics.icon,
                        color: colors.onPrimaryContainer,
                      ),
                    ),
                  ),
                  const SizedBox(width: KSpace.sm),
                  Expanded(
                    child: Text(
                      vault.label,
                      style: ui.style(KTypeTokens.infoTitle),
                    ),
                  ),
                  const SizedBox(width: KSpace.rowGap),
                  KIconAction(
                    key: const Key('vault-info-close'),
                    style: KIconActionStyle.frostedClose,
                    autofocus: true,
                    label: '关闭密码库信息',
                    glyph: Glyph.close,
                    onPressed: onClose,
                  ),
                ],
              ),
              const SizedBox(height: KSpace.md),
              DecoratedBox(
                decoration: BoxDecoration(
                  color: ui.liquid ? ui.liquidSheen : colors.container,
                  borderRadius: BorderRadius.circular(KRadius.control),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    field('文件名', vault.fileName),
                    if (vault.directory.trim().isNotEmpty) ...[
                      divider,
                      field('所在目录', vault.directory),
                    ],
                    if (showReveal &&
                        vault.sourceKind == VaultSourceKindView.local)
                      Padding(
                        padding: const EdgeInsets.only(bottom: KSpace.sm),
                        child: Align(
                          alignment: AlignmentDirectional.centerStart,
                          child: KButton(
                            '在 Finder 中显示',
                            key: const Key('vault-info-reveal'),
                            kind: KButtonKind.quiet,
                            glyph: Glyph.folder,
                            onPressed: vault.unavailableReason == null
                                ? onReveal
                                : null,
                          ),
                        ),
                      ),
                    if (vault.sourceKind != VaultSourceKindView.local) ...[
                      divider,
                      Padding(
                        padding: fieldPadding,
                        child: Row(
                          children: [
                            Expanded(child: Text('来源', style: muted)),
                            Flexible(
                              child: Text(
                                vault.sourceLabel ??
                                    sourceKindLabel(vault.sourceKind),
                                overflow: TextOverflow.ellipsis,
                                style: ui.style(KTypeTokens.infoValue),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ],
                    if (writeRestriction ==
                        WriteRestrictionView.offlineCache) ...[
                      divider,
                      Padding(
                        padding: fieldPadding,
                        child: Row(
                          children: [
                            Expanded(child: Text('模式', style: muted)),
                            Flexible(
                              child: Text(
                                '离线缓存 · 只读',
                                overflow: TextOverflow.ellipsis,
                                style: ui.style(KTypeTokens.infoValue),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ],
                    divider,
                    Padding(
                      padding: fieldPadding,
                      child: Row(
                        children: [
                          Expanded(child: Text('格式版本', style: muted)),
                          version,
                        ],
                      ),
                    ),
                  ],
                ),
              ),
              if (status case final reason?
                  when writeRestriction !=
                      WriteRestrictionView.offlineCache) ...[
                const SizedBox(height: KSpace.sm),
                Text(reason, style: muted),
              ],
              if (onForget case final forget?) ...[
                const SizedBox(height: KSpace.md),
                KButton(
                  '从最近打开中移除',
                  key: forgetKey,
                  kind: KButtonKind.danger,
                  layout: KButtonLayout.form,
                  glyph: Glyph.removeItem,
                  onPressed: forget,
                ),
              ],
            ],
          ),
        ),
      ),
    );

    final shortcuts = Shortcuts(
      shortcuts: const {
        SingleActivator(LogicalKeyboardKey.escape): DismissIntent(),
      },
      child: Actions(
        actions: {
          DismissIntent: CallbackAction<DismissIntent>(
            onInvoke: (_) {
              onClose();
              return null;
            },
          ),
        },
        child: FocusScope(
          autofocus: true,
          child: KGlassSurface(
            key: const Key('vault-info-panel'),
            kind: compact ? KGlassKind.dialog : KGlassKind.menu,
            child: content,
          ),
        ),
      ),
    );

    if (compact) {
      return Stack(
        fit: StackFit.expand,
        children: [
          TapRegion(
            groupId: groupId,
            child: KModalScrim(semanticsLabel: '关闭密码库信息', onDismiss: onClose),
          ),
          Padding(
            padding: EdgeInsets.fromLTRB(
              inset + chrome.left,
              inset + chrome.top,
              inset + chrome.right,
              inset + chrome.bottom,
            ),
            child: Center(
              child: TapRegion(groupId: groupId, child: shortcuts),
            ),
          ),
        ],
      );
    }

    return CustomSingleChildLayout(
      delegate: _InfoLayout(
        anchor: anchor,
        beside: beside,
        alignLeft: alignLeft,
        panelWidth: width,
        inset: inset,
        gap: gap,
      ),
      child: TapRegion(
        groupId: groupId,
        onTapOutside: (_) => onClose(),
        child: shortcuts,
      ),
    );
  }
}

class _InfoLayout extends SingleChildLayoutDelegate {
  const _InfoLayout({
    required this.anchor,
    required this.beside,
    required this.alignLeft,
    required this.panelWidth,
    required this.inset,
    required this.gap,
  });
  final Rect anchor;
  final double? beside;
  final double? alignLeft;
  final double panelWidth, inset, gap;

  @override
  BoxConstraints getConstraintsForChild(BoxConstraints c) {
    final loose = BoxConstraints.loose(c.biggest)
        .deflate(EdgeInsets.all(inset));
    final side = beside == null ? null : beside! + gap;
    final fitsBeside = side != null && side + panelWidth <= c.maxWidth - inset;
    if (fitsBeside) return loose;
    final below = c.maxHeight - inset - (anchor.bottom + gap);
    final above = anchor.top - gap - inset;
    final vertical = (below > above ? below : above).clamp(
      0.0,
      loose.maxHeight,
    );
    return loose.copyWith(maxHeight: vertical);
  }

  @override
  Offset getPositionForChild(Size size, Size child) {
    final side = beside == null ? null : beside! + gap;
    final fits = side != null && side + child.width <= size.width - inset;
    final left = fits ? side : alignLeft ?? anchor.right - child.width;
    final below = size.height - inset - (anchor.bottom + gap);
    final above = anchor.top - gap - inset;
    final top = fits
        ? anchor.top
        : below >= child.height || below >= above
        ? anchor.bottom + gap
        : anchor.top - child.height - gap;
    double clamp(double v, double max) =>
        v.clamp(inset, (max - inset).clamp(inset, double.infinity));
    return Offset(
      clamp(left, size.width - child.width),
      clamp(top, size.height - child.height),
    );
  }

  @override
  bool shouldRelayout(_InfoLayout old) =>
      old.anchor != anchor ||
      old.beside != beside ||
      old.alignLeft != alignLeft ||
      old.panelWidth != panelWidth;
}
