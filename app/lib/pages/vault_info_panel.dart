import 'package:flutter/services.dart' show LogicalKeyboardKey;
import 'package:material_ui/material_ui.dart';

import '../src/rust/api/access.dart';
import '../src/rust/api/workspace.dart' show WriteRestrictionView;
import '../theme/theme.dart';
import '../ui/ui.dart';
import 'access_feedback.dart';
import 'vault_info_content.dart';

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
    this.alwaysShowFileName = false,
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

  /// Keeps the file name row even when it equals the vault name.
  final bool alwaysShowFileName;

  @override
  Widget build(BuildContext context) {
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
    final body = VaultInfoBody(
      key: compact ? const Key('vault-info-panel') : null,
      vault: vault,
      showReveal: showReveal,
      onReveal: onReveal,
      onForget: onForget,
      forgetKey: forgetKey,
      status: status,
      writeRestriction: writeRestriction,
      alwaysShowFileName: alwaysShowFileName,
    );
    if (compact) return _buildCompactModal(context, body);
    return _buildDesktopPopover(
      context,
      body: body,
      width: width,
      inset: inset,
      gap: gap,
    );
  }

  Widget _buildCompactModal(BuildContext context, Widget body) {
    final colors = KUi.of(context).colors;
    return CallbackShortcuts(
      bindings: {const SingleActivator(LogicalKeyboardKey.escape): onClose},
      child: TapRegion(
        groupId: groupId,
        child: KDialogShell(
          compact: true,
          title: vault.label,
          leading: KVaultBadge(
            fill: colors.primaryContainer,
            ink: colors.onPrimaryContainer,
            compact: true,
          ),
          headerDivider: true,
          showClose: true,
          closeKey: const Key('vault-info-close'),
          closeLabel: '关闭密码库信息',
          focusClose: true,
          onClose: onClose,
          child: body,
        ),
      ),
    );
  }

  Widget _buildDesktopPopover(
    BuildContext context, {
    required Widget body,
    required double width,
    required double inset,
    required double gap,
  }) {
    final content = Material(
      type: MaterialType.transparency,
      child: SizedBox(
        width: width,
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(KPopover.infoPad),
          child: body,
        ),
      ),
    );
    return CustomSingleChildLayout(
      delegate: _InfoLayout(
        anchor: anchor,
        beside: beside,
        alignLeft: alignLeft,
        panelWidth: width,
        inset: inset,
        topInset: KWindowChrome.paddingOf(context).top > inset
            ? KWindowChrome.paddingOf(context).top
            : inset,
        gap: gap,
      ),
      child: TapRegion(
        groupId: groupId,
        onTapOutside: (_) => onClose(),
        child: Shortcuts(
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
              child: Focus(
                autofocus: true,
                child: KGlassSurface(
                  key: const Key('vault-info-panel'),
                  kind: KGlassKind.menu,
                  child: content,
                ),
              ),
            ),
          ),
        ),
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
    required this.topInset,
    required this.gap,
  });
  final Rect anchor;
  final double? beside;
  final double? alignLeft;
  final double panelWidth, inset, topInset, gap;

  @override
  BoxConstraints getConstraintsForChild(BoxConstraints c) {
    final loose = BoxConstraints.loose(c.biggest)
        .deflate(EdgeInsets.fromLTRB(inset, topInset, inset, inset));
    final side = beside == null ? null : beside! + gap;
    final fitsBeside = side != null && side + panelWidth <= c.maxWidth - inset;
    if (fitsBeside) return loose;
    final below = c.maxHeight - inset - (anchor.bottom + gap);
    final above = anchor.top - gap - topInset;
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
    final above = anchor.top - gap - topInset;
    final top = fits
        ? anchor.top
        : below >= child.height || below >= above
        ? anchor.bottom + gap
        : anchor.top - child.height - gap;
    double clampX(double v, double max) =>
        v.clamp(inset, (max - inset).clamp(inset, double.infinity));
    double clampY(double v, double max) =>
        v.clamp(topInset, (max - inset).clamp(topInset, double.infinity));
    return Offset(
      clampX(left, size.width - child.width),
      clampY(top, size.height - child.height),
    );
  }

  @override
  bool shouldRelayout(_InfoLayout old) =>
      old.anchor != anchor ||
      old.beside != beside ||
      old.alignLeft != alignLeft ||
      old.panelWidth != panelWidth ||
      old.topInset != topInset;
}
