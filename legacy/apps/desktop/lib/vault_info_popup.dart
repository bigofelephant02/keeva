import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:keeplune_ui/keeplune_ui.dart';

import 'platform/contracts.dart' show RecentVaultLocation;

class VaultInfoButton extends StatefulWidget {
  const VaultInfoButton({
    super.key,
    required this.name,
    this.location,
    this.filename,
    this.accessExplanation,
    this.beside = false,
    this.enabled = true,
  });

  final String name;
  final RecentVaultLocation? location;
  final String? filename, accessExplanation;
  final bool beside, enabled;

  @override
  State<VaultInfoButton> createState() => _VaultInfoButtonState();
}

class _VaultInfoButtonState extends State<VaultInfoButton> {
  final portal = OverlayPortalController();
  final triggerFocus = FocusNode();
  final closeFocus = FocusNode();
  bool open = false;

  void toggle() {
    if (open) {
      close();
      return;
    }
    portal.show();
    setState(() {
      open = true;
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
        final width = math.min(320.0, viewport.width - 2 * inset);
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
          style: kFieldIconStyle(context, expanded: open),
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
                Container(
                  width: 34,
                  height: 34,
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    color: design.palette[KColorRole.workspaceSky],
                  ),
                  child: Icon(
                    Icons.lock_outline,
                    size: 18,
                    color: design.palette[KColorRole.onWorkspaceSky],
                  ),
                ),
                const SizedBox(width: KSpace.sm),
                Expanded(
                  child: Text(
                    widget.name,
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
            DecoratedBox(
              decoration: BoxDecoration(
                color: design.input,
                borderRadius: BorderRadius.circular(KRadius.control),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  _fact(
                    design,
                    '文件名',
                    widget.location?.filename ?? widget.filename,
                  ),
                  Divider(height: 1, color: design.separator),
                  _fact(design, '所在目录', widget.location?.directory),
                  Divider(height: 1, color: design.separator),
                  _fact(
                    design,
                    '格式版本',
                    widget.location?.format == null
                        ? null
                        : 'KDBX ${widget.location!.format}',
                    version: true,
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
          ],
        ),
      ),
    ),
  );
  Widget _fact(
    KDesign design,
    String label,
    String? value, {
    bool version = false,
  }) {
    final caption = Text(
      label,
      style: design.typography.caption.copyWith(color: design.secondary),
    );
    final content = Text(
      value ?? '未知',
      style: design.typography.caption.copyWith(
        color: version && value != null
            ? design.palette[KColorRole.onWorkspaceMint]
            : design.text,
      ),
    );
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 9),
      child: version
          ? Row(
              children: [
                Expanded(child: caption),
                if (value == null)
                  content
                else
                  Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 7,
                      vertical: 2,
                    ),
                    decoration: BoxDecoration(
                      color: design.palette[KColorRole.workspaceMint],
                      borderRadius: BorderRadius.circular(6),
                    ),
                    child: content,
                  ),
              ],
            )
          : Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [caption, const SizedBox(height: 3), content],
            ),
    );
  }
}
