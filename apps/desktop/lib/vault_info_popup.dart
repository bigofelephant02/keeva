import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:keeplune_ui/keeplune_ui.dart';

import 'platform/contracts.dart';

class VaultInfoButton extends StatefulWidget {
  const VaultInfoButton({
    super.key,
    required this.name,
    this.location,
    this.filename,
    this.accessExplanation,
    this.beside = false,
    this.onRemoveRecent,
    this.enabled = true,
  });

  final String name;
  final RecentVaultLocation? location;
  final String? filename, accessExplanation;
  final bool beside, enabled;
  final Future<void> Function()? onRemoveRecent;

  @override
  State<VaultInfoButton> createState() => _VaultInfoButtonState();
}

class _VaultInfoButtonState extends State<VaultInfoButton> {
  final portal = OverlayPortalController();
  final triggerFocus = FocusNode();
  final closeFocus = FocusNode();
  bool open = false, removing = false;
  String? error;

  Future<void> removeRecent() async {
    if (removing) return;
    setState(() {
      removing = true;
      error = null;
    });
    try {
      await widget.onRemoveRecent!();
      if (mounted) close();
    } on PlatformFailure catch (failure) {
      if (mounted) setState(() => error = failure.message);
    } finally {
      if (mounted) setState(() => removing = false);
    }
  }

  void toggle() {
    if (open) {
      close();
      return;
    }
    portal.show();
    setState(() {
      open = true;
      error = null;
    });
  }

  void close() {
    if (!open) return;
    portal.hide();
    setState(() => open = false);
    triggerFocus.requestFocus();
  }

  @override
  void dispose() {
    triggerFocus.dispose();
    closeFocus.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final design = KDesign.of(context);
    final size = design.profile.touch ? 44.0 : 36.0;
    return OverlayPortal.overlayChildLayoutBuilder(
      controller: portal,
      overlayChildBuilder: (context, layout) {
        final anchor = MatrixUtils.transformRect(
          layout.childPaintTransform,
          Offset.zero & layout.childSize,
        );
        const inset = 12.0;
        final viewport = layout.overlaySize;
        final width = math.min(292.0, viewport.width - 2 * inset);
        if (width <= 0 || viewport.height <= 2 * inset) {
          return const SizedBox.shrink();
        }
        final side = anchor.right + KSpace.sm;
        final beside = widget.beside && side + width <= viewport.width - inset;
        final below = viewport.height - anchor.bottom - 2 * inset;
        final above = anchor.top - 2 * inset;
        final showAbove = !beside && below < 170 && above > below;
        final height = math.max(
          0.0,
          beside
              ? viewport.height - anchor.top - inset
              : showAbove
              ? above
              : below,
        );
        final detached = height < 120;
        final left = beside ? side : anchor.right - width;
        return Stack(
          children: [
            Positioned.fill(
              child: GestureDetector(
                excludeFromSemantics: true,
                behavior: HitTestBehavior.opaque,
                onTap: close,
              ),
            ),
            Positioned(
              left: left.clamp(inset, viewport.width - inset - width),
              top: detached
                  ? inset
                  : showAbove
                  ? null
                  : beside
                  ? math.max(inset, anchor.top)
                  : anchor.bottom + KSpace.xs,
              bottom: !detached && showAbove
                  ? viewport.height - anchor.top + KSpace.xs
                  : null,
              width: width,
              child: ConstrainedBox(
                constraints: BoxConstraints(
                  maxHeight: detached ? viewport.height - 2 * inset : height,
                ),
                child: _card(design),
              ),
            ),
          ],
        );
      },
      child: SizedBox.square(
        dimension: size,
        child: KIconButton(
          focusNode: triggerFocus,
          tooltip: '密码库信息',
          padding: EdgeInsets.zero,
          isSelected: open,
          onPressed: widget.enabled ? toggle : null,
          icon: const Icon(Icons.info_outline, size: 17),
        ),
      ),
    );
  }

  Widget _card(KDesign design) => CallbackShortcuts(
    bindings: {const SingleActivator(LogicalKeyboardKey.escape): close},
    child: Material(
      key: const Key('vault-information-card'),
      color: design.elevated,
      elevation: KDepth.popover,
      shadowColor: design.shadow,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(KRadius.popover),
        side: BorderSide(color: design.separator),
      ),
      child: SingleChildScrollView(
        primary: false,
        padding: const EdgeInsets.fromLTRB(14, 8, 12, 14),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Expanded(
                  child: Text(
                    widget.beside ? widget.name : '密码库信息',
                    style: design.typography.section.copyWith(
                      color: design.text,
                    ),
                  ),
                ),
                SizedBox.square(
                  dimension: design.profile.touch ? 44 : 32,
                  child: KIconButton(
                    autofocus: true,
                    focusNode: closeFocus,
                    tooltip: '关闭密码库信息',
                    padding: EdgeInsets.zero,
                    onPressed: close,
                    icon: const Icon(Icons.close, size: 17),
                  ),
                ),
              ],
            ),
            const SizedBox(height: KSpace.xs),
            for (final (label, value) in [
              ('文件名', widget.location?.filename ?? widget.filename),
              ('所在目录', widget.location?.directory),
              (
                '格式版本',
                widget.location?.format == null
                    ? null
                    : 'KDBX ${widget.location!.format}',
              ),
            ])
              Padding(
                padding: const EdgeInsets.only(bottom: KSpace.xs),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    SizedBox(
                      width: 66,
                      child: Text(
                        label,
                        style: design.typography.caption.copyWith(
                          color: design.secondary,
                        ),
                      ),
                    ),
                    const SizedBox(width: KSpace.xs),
                    Expanded(
                      child: Text(
                        value ?? '未知',
                        style: design.typography.caption.copyWith(
                          color: design.text,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            if (widget.accessExplanation case final message?)
              Text(
                message,
                style: design.typography.caption.copyWith(
                  color: design.secondary,
                ),
              ),
            if (widget.onRemoveRecent != null) ...[
              Divider(color: design.separator),
              if (error case final message?)
                Semantics(
                  liveRegion: true,
                  child: Text(message, style: TextStyle(color: design.danger)),
                ),
              Align(
                alignment: AlignmentDirectional.centerEnd,
                child: KTextAction(
                  key: const Key('remove-recent-vault'),
                  onPressed: removing ? null : removeRecent,
                  child: Text(removing ? '正在移除…' : '从最近打开中移除'),
                ),
              ),
            ],
          ],
        ),
      ),
    ),
  );
}
