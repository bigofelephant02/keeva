import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../src/rust/api/access.dart';
import '../src/rust/api/workspace.dart';
import '../theme/theme.dart';
import '../ui/glyphs.dart';
import '../ui/ui.dart';
import 'shared/core_labels.dart';
import 'vault_info_panel.dart';
import 'workspace_navigation_items.dart';

/// Vault identity header shown at the top of [WorkspaceNavigationPane].
class WorkspaceNavigationVaultIdentity extends StatelessWidget {
  const WorkspaceNavigationVaultIdentity({
    super.key,
    required this.vault,
    required this.rail,
    required this.writeRestriction,
    required this.onVisibilityChanged,
  });

  final VaultSummary? vault;
  final bool rail;
  final WriteRestrictionView? writeRestriction;
  final void Function(VoidCallback dismiss, bool visible) onVisibilityChanged;

  @override
  Widget build(BuildContext context) {
    final ui = KUi.of(context);
    final c = ui.colors;
    final target = vault;
    final label = target == null
        ? '密码库'
        : fallbackVaultName(target.displayName, target.fileName);
    final readOnly = target?.readOnly == true || writeRestriction != null;
    final mark = _VaultBrandMark(label: label, rail: rail, readOnly: readOnly);
    final info = target == null
        ? null
        : _WorkspaceVaultInfo(
            vault: target,
            onVisibilityChanged: onVisibilityChanged,
            rail: rail,
            writeRestriction: writeRestriction,
            status: switch (writeRestriction) {
              WriteRestrictionView.offlineCache => '离线缓存 · 只读',
              WriteRestrictionView.safePublicationUnavailable => '此位置无法安全写入',
              WriteRestrictionView.filePermission => '此文件只允许读取',
              null => null,
            },
          );
    if (rail) return Column(spacing: KSpace.xs, children: [mark, ?info]);
    return Row(
      children: [
        mark,
        const SizedBox(width: KSpace.sm),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                label,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: ui.style(KTypeTokens.workspaceVaultTitle),
              ),
              if (readOnly)
                Text(
                  '只读',
                  style: ui.style(ui.type.caption, color: c.onSurfaceVariant),
                ),
            ],
          ),
        ),
        ?info,
      ],
    );
  }
}

class _VaultBrandMark extends StatelessWidget {
  const _VaultBrandMark({
    required this.label,
    required this.rail,
    required this.readOnly,
  });

  final String label;
  final bool rail;
  final bool readOnly;

  @override
  Widget build(BuildContext context) {
    final c = KUi.of(context).colors;
    return Padding(
      padding: const EdgeInsets.all(KSpace.xs),
      child: Stack(
        clipBehavior: Clip.none,
        children: [
          ClipRRect(
            borderRadius: BorderRadius.circular(KRadius.chip),
            child: Image.asset(
              'assets/branding/keelune-mark.png',
              width: KIconSize.entrySlot,
              height: KIconSize.entrySlot,
              semanticLabel: rail ? (readOnly ? '$label，只读' : label) : null,
            ),
          ),
          if (rail && readOnly)
            PositionedDirectional(
              end: -KSpace.xs,
              bottom: -KSpace.xs,
              child: KTooltip(
                message: '只读',
                excludeFromSemantics: true,
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    color: c.blueC,
                    borderRadius: BorderRadius.circular(KRadius.chip),
                    border: Border.all(color: c.container),
                  ),
                  child: Padding(
                    padding: const EdgeInsets.all(KSpace.xs / 2),
                    child: IdentityGlyphIcon(
                      IdentityGlyph.lock,
                      key: const Key('workspace-vault-read-only'),
                      size: KIconSize.sm,
                      color: c.onBlueC,
                    ),
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }
}

class _WorkspaceVaultInfo extends StatefulWidget {
  const _WorkspaceVaultInfo({
    required this.vault,
    required this.rail,
    required this.status,
    required this.writeRestriction,
    required this.onVisibilityChanged,
  });

  final VaultSummary vault;
  final bool rail;
  final String? status;
  final WriteRestrictionView? writeRestriction;
  final void Function(VoidCallback dismiss, bool visible) onVisibilityChanged;

  @override
  State<_WorkspaceVaultInfo> createState() => _WorkspaceVaultInfoState();
}

class _WorkspaceVaultInfoState extends State<_WorkspaceVaultInfo> {
  final _portal = OverlayPortalController();
  final _focus = FocusNode();
  DialogRoute<void>? _route;
  bool _disposed = false;

  bool get _showing => _portal.isShowing || _route != null;

  void _dismiss() {
    if (_portal.isShowing) {
      if (mounted && !_disposed) setState(_portal.hide);
      widget.onVisibilityChanged(_dismiss, false);
    }
    final route = _route;
    if (route != null) {
      _route = null;
      widget.onVisibilityChanged(_dismiss, false);
      scheduleSafeModalRouteRemoval(route);
    }
  }

  void _close() {
    _dismiss();
    if (mounted && !_disposed) _focus.requestFocus();
  }

  Future<void> _openCompactDialog() async {
    if (_route != null || !mounted || _disposed) return;
    final navigator = Navigator.of(context);
    final route = DialogRoute<void>(
      context: context,
      themes: InheritedTheme.capture(
        from: context,
        to: Navigator.of(context, rootNavigator: true).context,
      ),
      useSafeArea: false,
      barrierColor: Colors.transparent,
      barrierDismissible: false,
      builder: (dialogContext) => VaultInfoPanel(
        vault: widget.vault,
        anchor: Rect.zero,
        beside: widget.rail ? KLayout.rail : null,
        alignLeft: KSpace.sm,
        groupId: _portal,
        status: widget.status,
        writeRestriction: widget.writeRestriction,
        alwaysShowFileName: widget.rail,
        onClose: () => Navigator.of(dialogContext).pop(),
        showReveal: false,
      ),
    );
    setState(() => _route = route);
    widget.onVisibilityChanged(_dismiss, true);
    try {
      await navigator.push(route);
    } finally {
      if (_route == route) {
        if (mounted && !_disposed) {
          setState(() => _route = null);
        } else {
          _route = null;
        }
        widget.onVisibilityChanged(_dismiss, false);
        if (mounted && !_disposed) _focus.requestFocus();
      }
    }
  }

  void _toggle() {
    if (_showing) {
      _close();
      return;
    }
    if (MediaQuery.sizeOf(context).width < KBreakpoint.medium) {
      unawaited(_openCompactDialog());
      return;
    }
    setState(_portal.show);
    widget.onVisibilityChanged(_dismiss, true);
  }

  @override
  void dispose() {
    _disposed = true;
    final route = _route;
    if (route != null) {
      _route = null;
      scheduleSafeModalRouteRemoval(route);
    }
    widget.onVisibilityChanged(_dismiss, false);
    _focus.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return OverlayPortal.overlayChildLayoutBuilder(
      controller: _portal,
      overlayChildBuilder: (context, info) {
        final anchor = MatrixUtils.transformRect(
          info.childPaintTransform,
          Offset.zero & info.childSize,
        );
        return VaultInfoPanel(
          vault: widget.vault,
          anchor: anchor,
          beside: widget.rail ? KLayout.rail : null,
          alignLeft: KSpace.sm,
          groupId: _portal,
          status: widget.status,
          writeRestriction: widget.writeRestriction,
          alwaysShowFileName: widget.rail,
          onClose: _close,
          showReveal: false,
        );
      },
      child: TapRegion(
        groupId: _portal,
        child: KIconAction(
          key: const Key('workspace-library-info'),
          glyph: Glyph.info,
          label: '密码库信息',
          focusNode: _focus,
          selected: _showing,
          onPressed: _toggle,
        ),
      ),
    );
  }
}
