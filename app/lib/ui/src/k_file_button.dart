part of 'k_action.dart';

/// 文件名即为选择入口。读屏与悬停始终提供完整名称。
class KFileButton extends StatelessWidget {
  const KFileButton({
    super.key,
    required this.label,
    required this.actionLabel,
    required this.identityGlyph,
    this.subtle = false,
    this.focusNode,
    this.onPressed,
  });

  final String label, actionLabel;
  final IdentityGlyph identityGlyph;
  final bool subtle;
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
          final fill = subtle
              ? (hovered ? c.hover : Colors.transparent)
              : hovered
              ? c.primaryContainer
              : Color.lerp(
                  c.surface,
                  c.primaryContainer,
                  KStateOpacity.tonalFill,
                )!;
          final ink = onPressed == null
              ? ui.disabled
              : subtle
              ? (hovered ? c.onSurface : c.onSurfaceVariant)
              : c.onPrimaryContainer;
          final style = ui
              .style(ui.type.caption, color: ink)
              .copyWith(fontWeight: KTypeTokens.medium);
          return _surface(
            ui: ui,
            fill: fill,
            foreground: ink,
            hovered: false,
            pressed: pressed,
            focusRing: ring,
            cornerRadius: KRadius.control,
            child: ExcludeSemantics(
              child: ConstrainedBox(
                constraints: BoxConstraints(minHeight: ui.metrics.target),
                child: Padding(
                  padding: const EdgeInsets.symmetric(
                    horizontal: KControlShared.fileButtonPadH,
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      IdentityGlyphIcon(
                        identityGlyph,
                        size: KIconSize.md,
                        color: ink,
                      ),
                      const SizedBox(width: KSpace.iconLabel),
                      Flexible(child: KFileNameText(label, style: style)),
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

/// 按可用宽度省略文件名中部，读屏始终提供完整名称。
class KFileNameText extends StatefulWidget {
  const KFileNameText(this.name, {super.key, required this.style});

  final String name;
  final TextStyle style;

  @override
  State<KFileNameText> createState() => _KFileNameTextState();
}

class _KFileNameTextState extends State<KFileNameText> {
  static const _fitCacheLimit = 16;
  final _fitCache =
      <(TextStyle, double, TextScaler, TextDirection, Locale?), String>{};

  @override
  void didUpdateWidget(KFileNameText oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.name != widget.name || oldWidget.style != widget.style) {
      _fitCache.clear();
    }
  }

  @override
  void dispose() {
    _fitCache.clear();
    super.dispose();
  }

  String _fit(BuildContext context, TextStyle effectiveStyle, double width) {
    final name = widget.name;
    if (name.isEmpty || !width.isFinite) return name;
    final direction = Directionality.of(context);
    final textScaler = MediaQuery.textScalerOf(context);
    final locale = Localizations.maybeLocaleOf(context);
    final key = (effectiveStyle, width, textScaler, direction, locale);
    final cached = _fitCache.remove(key);
    if (cached != null) {
      _fitCache[key] = cached;
      return cached;
    }
    final fitted = _measureFitFileName(
      name,
      effectiveStyle,
      width,
      direction: direction,
      textScaler: textScaler,
      locale: locale,
    );
    if (_fitCache.length >= _fitCacheLimit) {
      _fitCache.remove(_fitCache.keys.first);
    }
    return _fitCache[key] = fitted;
  }

  @override
  Widget build(BuildContext context) {
    final effectiveStyle = DefaultTextStyle.of(context).style
        .merge(widget.style);
    return LayoutBuilder(
      builder: (context, constraints) => Semantics(
        label: widget.name,
        excludeSemantics: true,
        child: Text(
          _fit(context, effectiveStyle, constraints.maxWidth),
          style: effectiveStyle,
          maxLines: 1,
          softWrap: false,
          overflow: TextOverflow.clip,
        ),
      ),
    );
  }
}

String _measureFitFileName(
  String name,
  TextStyle style,
  double width, {
  required TextDirection direction,
  required TextScaler textScaler,
  required Locale? locale,
}) {
  final painter = TextPainter(
    textDirection: direction,
    textScaler: textScaler,
    locale: locale,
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
