import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import '../../theme/theme.dart';
import '../glyphs.dart';
import 'k_action.dart';
import 'k_chrome.dart';
import 'k_context.dart';
import 'k_surface.dart';

/// 独立弹窗和底部抽屉共用标题、焦点范围、可滚动正文与底部操作。
class KDialogShell extends StatelessWidget {
  const KDialogShell({
    super.key,
    this.title,
    this.subtitle,
    this.semanticLabel,
    this.leading,
    this.trailing,
    this.onClose,
    this.closeKey,
    this.closeLabel = '关闭',
    this.focusClose = false,
    this.showClose = true,
    this.compact,
    this.maxWidth = KLayout.dialogMax,
    this.maxHeight = double.infinity,
    this.scrollable = true,
    this.expandBody = false,
    this.headerDivider = false,
    this.footer,
    this.footerDivider = false,
    this.bodyPadding,
    required this.child,
  });

  final String? title, semanticLabel;
  final Widget? subtitle, leading, trailing, footer;
  final VoidCallback? onClose;
  final Key? closeKey;
  final String closeLabel;
  final bool headerDivider, footerDivider;
  final bool? compact;
  final bool focusClose, showClose, scrollable, expandBody;
  final double maxWidth, maxHeight;
  final EdgeInsetsGeometry? bodyPadding;
  final Widget child;

  Widget _header(KUi ui, bool isCompact) {
    final row = Row(
      spacing: KSpace.sm,
      children: [
        ?leading,
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              if (title != null)
                Text(title!, style: ui.style(KTypeTokens.dialogTitle)),
              ?subtitle,
            ],
          ),
        ),
        ?trailing,
        if (showClose)
          KIconAction(
            key: closeKey,
            label: closeLabel,
            glyph: Glyph.close,
            style: KIconActionStyle.frostedClose,
            autofocus: focusClose,
            onPressed: onClose,
          ),
      ],
    );
    if (!headerDivider) {
      return Padding(
        padding: const EdgeInsets.fromLTRB(KSpace.lg, KSpace.md, KSpace.lg, 0),
        child: row,
      );
    }
    return Container(
      padding: const EdgeInsets.fromLTRB(
        KSpace.lg,
        KSpace.md,
        KSpace.lg,
        KSpace.md,
      ),
      decoration: BoxDecoration(
        border: Border(
          bottom: BorderSide(color: ui.colors.outline, width: KStroke.border),
        ),
      ),
      child: row,
    );
  }

  Widget? _footer(KUi ui) {
    if (footer == null) return null;
    return Container(
      decoration: footerDivider
          ? BoxDecoration(
              border: Border(top: BorderSide(color: ui.colors.outline)),
            )
          : null,
      padding: const EdgeInsets.fromLTRB(
        KSpace.lg,
        KSpace.md,
        KSpace.lg,
        KSpace.lg,
      ),
      child: footer,
    );
  }

  List<Widget> _heading(KUi ui, bool isCompact, bool hasHeader) {
    final showHandle = isCompact && onClose != null;
    if (!showHandle && !hasHeader) return const [];
    final topChrome = Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (showHandle)
          Padding(
            padding: EdgeInsets.only(
              top: KSpace.sm,
              bottom: hasHeader ? 0 : KSpace.sm,
            ),
            child: Center(
              child: Container(
                width: KControlShared.sheetHandle,
                height: KSpace.xs,
                decoration: BoxDecoration(
                  color: ui.colors.outlineStrong.withValues(
                    alpha: KStateOpacity.navigationDivider,
                  ),
                  borderRadius: BorderRadius.circular(KRadius.pill),
                ),
              ),
            ),
          ),
        if (hasHeader) _header(ui, isCompact),
      ],
    );
    if (showHandle) {
      return [
        GestureDetector(
          behavior: HitTestBehavior.translucent,
          onVerticalDragEnd: (details) {
            if ((details.primaryVelocity ?? 0) > 0) onClose!();
          },
          child: topChrome,
        ),
      ];
    }
    return [topChrome];
  }

  Widget _contents(
    BuildContext context,
    BoxConstraints constraints,
    bool isCompact,
  ) {
    final ui = KUi.of(context);
    final hasHeader =
        title != null ||
        subtitle != null ||
        leading != null ||
        trailing != null ||
        showClose;
    final body = Padding(
      padding: bodyPadding ?? const EdgeInsets.all(KSpace.lg),
      child: child,
    );
    final panelFooter = _footer(ui);
    final heading = _heading(ui, isCompact, hasHeader);
    // 极矮视口容不下固定操作区时，整张短表单仍可滚动。
    final controlsHeight =
        (hasHeader ? ui.actionExtent + KSpace.md : 0.0) +
        (panelFooter == null ? 0.0 : ui.actionExtent + KSpace.md + KSpace.lg) +
        (isCompact ? KSpace.sm + KSpace.xs : 0.0);
    if (scrollable && constraints.maxHeight < controlsHeight + ui.fieldExtent) {
      return SingleChildScrollView(
        primary: false,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [...heading, body, ?panelFooter],
        ),
      );
    }
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        ...heading,
        Flexible(
          fit: expandBody ? FlexFit.tight : FlexFit.loose,
          child: scrollable
              ? SingleChildScrollView(primary: false, child: body)
              : body,
        ),
        ?panelFooter,
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final ui = KUi.of(context);
    final isCompact =
        compact ?? (MediaQuery.sizeOf(context).width < KBreakpoint.medium);
    final radius = Radius.circular(
      isCompact
          ? (ui.liquid ? KRadius.liquidSheet : KRadius.sheet)
          : (ui.liquid ? KRadius.liquidDialog : KRadius.dialog),
    );
    final edge = isCompact ? 0.0 : KSpace.lg;
    final sheetMaxWidth = isCompact ? double.infinity : maxWidth;
    final chrome = KWindowChrome.paddingOf(context);
    final inset = MediaQuery.viewInsetsOf(context).bottom;
    final routeLabel = semanticLabel ?? title;
    return Padding(
      padding: EdgeInsets.fromLTRB(
        edge + (isCompact ? 0.0 : chrome.left),
        isCompact
            ? math.max(KSpace.md, chrome.top + KSpace.sm)
            : edge + chrome.top,
        edge + (isCompact ? 0.0 : chrome.right),
        edge + (isCompact ? inset : math.max(inset, chrome.bottom)),
      ),
      child: Align(
        alignment: isCompact ? Alignment.bottomCenter : Alignment.center,
        child: ConstrainedBox(
          constraints: BoxConstraints(
            maxWidth: sheetMaxWidth,
            maxHeight: maxHeight,
          ),
          child: KGlassSurface(
            kind: KGlassKind.dialog,
            borderRadius: isCompact
                ? BorderRadius.vertical(top: radius)
                : BorderRadius.all(radius),
            child: Material(
              type: MaterialType.transparency,
              child: SafeArea(
                top: false,
                left: isCompact,
                right: isCompact,
                bottom: isCompact,
                child: Semantics(
                  scopesRoute: true,
                  namesRoute: routeLabel != null,
                  explicitChildNodes: true,
                  label: routeLabel,
                  child: FocusScope(
                    autofocus: true,
                    child: LayoutBuilder(
                      builder: (context, constraints) =>
                          _contents(context, constraints, isCompact),
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
