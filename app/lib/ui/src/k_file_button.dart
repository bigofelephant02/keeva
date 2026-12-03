part of 'k_action.dart';

/// 文件名即为选择入口。读屏与悬停始终提供完整名称。
class KFileButton extends StatelessWidget {
  const KFileButton({
    super.key,
    required this.label,
    required this.actionLabel,
    this.art,
    this.identityGlyph,
    this.focusNode,
    this.onPressed,
  }) : assert((art == null) != (identityGlyph == null));

  final String label, actionLabel;
  final EntryArt? art;
  final IdentityGlyph? identityGlyph;
  final FocusNode? focusNode;
  final VoidCallback? onPressed;

  @override
  Widget build(BuildContext context) {
    final ui = KUi.of(context);
    final c = ui.colors;
    return KTooltip(
      message: actionLabel,
      excludeFromSemantics: true,
      child: _KPressable(
        focusNode: focusNode,
        semanticLabel: actionLabel,
        onPressed: onPressed,
        builder: (context, hovered, pressed, ring) {
          final fill = hovered
              ? c.primaryContainer
              : Color.lerp(
                  c.surface,
                  c.primaryContainer,
                  KStateOpacity.tonalFill,
                )!;
          final ink = onPressed == null
              ? ui.disabled
              : hovered
              ? c.onPrimaryContainer
              : c.primary;
          final style = DefaultTextStyle.of(context).style
              .merge(ui.style(ui.type.caption, color: ink))
              .copyWith(fontWeight: KTypeTokens.medium);
          return _surface(
            ui: ui,
            fill: fill,
            foreground: ink,
            hovered: false,
            pressed: pressed,
            focusRing: ring,
            cornerRadius: ui.liquid ? KRadius.pill : KRadius.chip,
            child: ExcludeSemantics(
              child: ConstrainedBox(
                constraints: BoxConstraints(
                  minHeight: ui.metrics.fieldIconAction,
                ),
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: KSpace.sm),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      if (identityGlyph case final glyph?)
                        IdentityGlyphIcon(glyph, size: KIconSize.md, color: ink)
                      else
                        EntryArtIcon(
                          art!,
                          size: KIconSize.md,
                          color: ink,
                          cutout: fill,
                        ),
                      const SizedBox(width: KSpace.iconLabel),
                      Flexible(
                        child: LayoutBuilder(
                          builder: (context, box) {
                            final text = _fitFileName(
                              context,
                              label,
                              style,
                              box.maxWidth,
                            );
                            return Text(
                              text,
                              style: style,
                              maxLines: 1,
                              softWrap: false,
                              overflow: TextOverflow.clip,
                            );
                          },
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          );
        },
      ),
    );
  }
}

String _fitFileName(
  BuildContext context,
  String name,
  TextStyle style,
  double width,
) {
  final painter = TextPainter(
    textDirection: Directionality.of(context),
    textScaler: MediaQuery.textScalerOf(context),
    locale: Localizations.maybeLocaleOf(context),
    maxLines: 1,
  );
  bool fits(String value) {
    painter.text = TextSpan(text: value, style: style);
    painter.layout();
    return painter.width.ceilToDouble() <= width;
  }

  try {
    if (fits(name)) return name;
    final chars = name.characters.toList();
    final dot = chars.lastIndexOf('.');
    final extensionLength = dot > 0 && chars.length - dot <= 12
        ? chars.length - dot
        : 0;
    // 保留扩展名和名称末尾七个字素。极窄时优先显示最末端。
    var end = (chars.length - extensionLength - 7).clamp(1, chars.length);
    var suffix = '…${chars.skip(end).join()}';
    while (end < chars.length && !fits(chars.first + suffix)) {
      suffix = '…${chars.skip(++end).join()}';
    }
    var low = 0;
    var high = end;
    while (low < high) {
      final middle = (low + high + 1) ~/ 2;
      if (fits(chars.take(middle).join() + suffix)) {
        low = middle;
      } else {
        high = middle - 1;
      }
    }
    return chars.take(low).join() + suffix;
  } finally {
    painter.dispose();
  }
}
