part of 'k_action.dart';

/// 独立勾选项。命中区同时包含标记与文字。
class KCheckChoice extends StatelessWidget {
  const KCheckChoice({
    super.key,
    required this.label,
    required this.value,
    required this.onChanged,
    this.semanticLabel,
    this.trailing = false,
  });

  final String label;
  final String? semanticLabel;
  final bool value, trailing;
  final ValueChanged<bool>? onChanged;

  @override
  Widget build(BuildContext context) {
    final ui = KUi.of(context);
    final colors = ui.colors;
    final ink = onChanged == null ? ui.disabled : colors.onSurfaceVariant;
    final mark = SizedBox.square(
      dimension: ui.metrics.buttonIcon,
      child: DecoratedBox(
        decoration: BoxDecoration(
          color: value ? colors.primary : colors.surface,
          border: Border.all(
            color: value ? colors.primary : colors.outlineStrong,
          ),
          borderRadius: BorderRadius.circular(KRadius.check),
        ),
        child: value
            ? GlyphIcon(
                Glyph.check,
                size: KIconSize.sm,
                color: colors.onPrimary,
              )
            : null,
      ),
    );
    final title = Text(label, style: ui.style(ui.type.caption, color: ink));
    return Semantics(
      checked: value,
      child: _KPressable(
        semanticLabel: semanticLabel ?? label,
        onPressed: onChanged == null ? null : () => onChanged!(!value),
        builder: (_, hovered, pressed, ring) => _surface(
          ui: ui,
          fill: Colors.transparent,
          foreground: ink,
          hovered: hovered,
          pressed: pressed,
          focusRing: ring,
          child: ConstrainedBox(
            constraints: BoxConstraints(minHeight: ui.metrics.target),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: KSpace.sm),
              child: ExcludeSemantics(
                child: Row(
                  spacing: KSpace.iconLabel,
                  mainAxisSize: trailing ? MainAxisSize.max : MainAxisSize.min,
                  children: trailing
                      ? [Expanded(child: title), mark]
                      : [mark, Flexible(child: title)],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// 以等宽分段选择一个模式。
class KSegmentedChoice<T extends Object> extends StatelessWidget {
  const KSegmentedChoice({
    super.key,
    required this.options,
    required this.selected,
    required this.onSelected,
  });

  final Map<T, String> options;
  final T selected;
  final ValueChanged<T> onSelected;

  @override
  Widget build(BuildContext context) {
    final ui = KUi.of(context);
    final c = ui.colors;
    return DecoratedBox(
      decoration: BoxDecoration(
        color: c.containerHigh,
        borderRadius: BorderRadius.circular(KRadius.control),
      ),
      child: Padding(
        padding: const EdgeInsets.all(KControlShared.segmentInset),
        child: Row(
          spacing: KSpace.xs,
          children: [
            for (final option in options.entries)
              Expanded(
                child: Semantics(
                  checked: option.key == selected,
                  inMutuallyExclusiveGroup: true,
                  child: _KPressable(
                    onPressed: () => onSelected(option.key),
                    builder: (_, hovered, pressed, ring) => _surface(
                      ui: ui,
                      fill: option.key == selected
                          ? c.surface
                          : Colors.transparent,
                      foreground: c.onSurface,
                      hovered: hovered,
                      pressed: pressed,
                      focusRing: ring,
                      child: ConstrainedBox(
                        constraints: BoxConstraints(minHeight: ui.actionExtent),
                        child: Center(
                          child: Text(
                            option.value,
                            textAlign: TextAlign.center,
                            style: ui.style(
                              ui.type.control,
                              color: option.key == selected
                                  ? c.onSurface
                                  : c.onSurfaceVariant,
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }
}

/// 可独立勾选的选项，整块均为命中区。
class KToggleChoice extends StatelessWidget {
  const KToggleChoice({
    super.key,
    required this.label,
    required this.value,
    required this.onChanged,
  });

  final String label;
  final bool value;
  final ValueChanged<bool> onChanged;

  @override
  Widget build(BuildContext context) {
    final ui = KUi.of(context);
    final c = ui.colors;
    final ink = value ? c.onTealC : c.onSurface;
    return Semantics(
      checked: value,
      child: _KPressable(
        onPressed: () => onChanged(!value),
        builder: (_, hovered, pressed, ring) => _surface(
          ui: ui,
          fill: value ? c.tealC : c.container,
          foreground: ink,
          hovered: hovered,
          pressed: pressed,
          focusRing: ring,
          child: ConstrainedBox(
            constraints: BoxConstraints(minHeight: ui.actionExtent),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: KSpace.sm),
              child: Row(
                spacing: KSpace.sm,
                children: [
                  SizedBox.square(
                    dimension: ui.metrics.buttonIcon,
                    child: DecoratedBox(
                      decoration: BoxDecoration(
                        color: value ? ink : Colors.transparent,
                        border: Border.all(
                          color: value ? ink : c.outlineStrong,
                        ),
                        borderRadius: BorderRadius.circular(KRadius.check),
                      ),
                      child: value
                          ? GlyphIcon(
                              Glyph.check,
                              size: KIconSize.sm,
                              color: c.tealC,
                            )
                          : null,
                    ),
                  ),
                  Expanded(
                    child: Text(
                      label,
                      style: ui.style(ui.type.control, color: ink),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// 可通过方向键和触屏调整的整数滑块。
class KSlider extends StatefulWidget {
  const KSlider({
    super.key,
    required this.label,
    required this.value,
    required this.min,
    required this.max,
    required this.valueText,
    required this.onChanged,
    required this.onDragStart,
    required this.onDragEnd,
  });

  final String label;
  final String Function(int) valueText;
  final int value, min, max;
  final ValueChanged<int> onChanged, onDragEnd;
  final VoidCallback onDragStart;

  @override
  State<KSlider> createState() => _KSliderState();
}

class _KSliderState extends State<KSlider> {
  final _focus = FocusNode();

  @override
  void dispose() {
    _focus.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final ui = KUi.of(context);
    final c = ui.colors;
    return Semantics(
      label: widget.label,
      child: SizedBox(
        height: ui.actionExtent,
        child: SliderTheme(
          data: SliderTheme.of(context).copyWith(
            trackHeight: KStroke.focus,
            tickMarkShape: SliderTickMarkShape.noTickMark,
          ),
          child: Slider(
            focusNode: _focus,
            value: widget.value.toDouble(),
            min: widget.min.toDouble(),
            max: widget.max.toDouble(),
            divisions: widget.max - widget.min,
            activeColor: c.primary,
            inactiveColor: c.containerHigh,
            semanticFormatterCallback: (value) =>
                widget.valueText(value.round()),
            onChanged: (value) => widget.onChanged(value.round()),
            onChangeStart: (_) {
              _focus.requestFocus();
              widget.onDragStart();
            },
            onChangeEnd: (value) => widget.onDragEnd(value.round()),
          ),
        ),
      ),
    );
  }
}
