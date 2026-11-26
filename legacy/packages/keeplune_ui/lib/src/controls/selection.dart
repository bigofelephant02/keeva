part of '../product_controls.dart';

class KChoice<T> extends DropdownButton<T> {
  KChoice({super.key, required super.items, super.selectedItemBuilder, super.value, super.hint, super.disabledHint, required super.onChanged, super.onTap, super.elevation, super.style, super.underline, super.icon, super.iconDisabledColor, super.iconEnabledColor, super.iconSize, super.isDense, super.isExpanded, super.itemHeight, super.menuWidth, super.focusColor, super.focusNode, super.autofocus, super.dropdownColor, super.menuMaxHeight, super.enableFeedback, super.alignment, super.borderRadius, super.padding, super.barrierDismissible, super.mouseCursor, super.dropdownMenuItemMouseCursor});
  @override State<DropdownButton<T>> createState() => _KChoiceState<T>();
}
class _KChoiceState<T> extends State<DropdownButton<T>> {
  @override Widget build(BuildContext context) => _surface(context, DropdownButton<T>(
    items: widget.items,
    selectedItemBuilder: widget.selectedItemBuilder,
    value: widget.value,
    hint: widget.hint,
    disabledHint: widget.disabledHint,
    onChanged: widget.onChanged,
    onTap: widget.onTap,
    elevation: 4,
    style: widget.style ?? _design(context).typography.control.copyWith(color: _design(context).text),
    underline: const SizedBox.shrink(),
    icon: widget.icon,
    iconDisabledColor: widget.iconDisabledColor,
    iconEnabledColor: widget.iconEnabledColor,
    iconSize: widget.iconSize,
    isDense: widget.isDense,
    isExpanded: widget.isExpanded,
    itemHeight: widget.itemHeight,
    menuWidth: widget.menuWidth,
    focusColor: widget.focusColor,
    focusNode: widget.focusNode,
    autofocus: widget.autofocus,
    dropdownColor: _design(context).elevated,
    menuMaxHeight: widget.menuMaxHeight,
    enableFeedback: widget.enableFeedback,
    alignment: widget.alignment,
    borderRadius: BorderRadius.circular(KRadius.popover),
    padding: widget.padding,
    barrierDismissible: widget.barrierDismissible,
    mouseCursor: widget.mouseCursor,
    dropdownMenuItemMouseCursor: widget.dropdownMenuItemMouseCursor,
  ));
}

class KSlider extends StatelessWidget {
  const KSlider({
    super.key,
    required this.value,
    required this.min,
    required this.max,
    required this.divisions,
    required this.onChanged,
    this.onChangeEnd,
    this.semanticFormatterCallback,
  });

  final double value, min, max;
  final int divisions;
  final ValueChanged<double>? onChanged, onChangeEnd;
  final SemanticFormatterCallback? semanticFormatterCallback;

  @override
  Widget build(BuildContext context) {
    final design = _design(context);
    final ink = design.palette[KColorRole.onWorkspaceSky];
    return SliderTheme(
      data: SliderTheme.of(context).copyWith(
        trackHeight: 4,
        trackShape: const RoundedRectSliderTrackShape(),
        thumbShape: const RoundSliderThumbShape(enabledThumbRadius: 7),
        overlayShape: const RoundSliderOverlayShape(overlayRadius: 14),
        tickMarkShape: SliderTickMarkShape.noTickMark,
        activeTrackColor: ink,
        inactiveTrackColor: design.highContrast ? design.border : design.separator,
        thumbColor: ink,
        overlayColor: ink.withValues(alpha: .14),
      ),
      child: Slider(
        value: value,
        min: min,
        max: max,
        divisions: divisions,
        onChanged: onChanged,
        onChangeEnd: onChangeEnd,
        semanticFormatterCallback: semanticFormatterCallback,
      ),
    );
  }
}

class KCheckbox extends Checkbox {
  const KCheckbox({super.key, required super.value, super.tristate, required super.onChanged, super.mouseCursor, super.activeColor, super.fillColor, super.checkColor, super.focusColor, super.hoverColor, super.overlayColor, super.splashRadius, super.materialTapTargetSize, super.visualDensity, super.focusNode, super.autofocus, super.shape, super.side, super.isError, super.semanticLabel});
  @override State<Checkbox> createState() => _KCheckboxState();
}
class _KCheckboxState extends State<Checkbox> {
  @override Widget build(BuildContext context) => _surface(context, Checkbox(
    value: widget.value,
    tristate: widget.tristate,
    onChanged: widget.onChanged,
    mouseCursor: widget.mouseCursor,
    activeColor: _design(context).actionFill,
    fillColor: widget.fillColor,
    checkColor: _design(context).onAccent,
    focusColor: widget.focusColor,
    hoverColor: widget.hoverColor,
    overlayColor: const WidgetStatePropertyAll(Colors.transparent),
    splashRadius: widget.splashRadius,
    materialTapTargetSize: widget.materialTapTargetSize,
    visualDensity: widget.visualDensity,
    focusNode: widget.focusNode,
    autofocus: widget.autofocus,
    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(4)),
    side: widget.side,
    isError: widget.isError,
    semanticLabel: widget.semanticLabel,
  ));
}

class KSwitchRow extends SwitchListTile {
  const KSwitchRow({super.key, required super.value, required super.onChanged, super.activeColor, super.activeThumbColor, super.activeTrackColor, super.inactiveThumbColor, super.inactiveTrackColor, super.activeThumbImage, super.onActiveThumbImageError, super.inactiveThumbImage, super.onInactiveThumbImageError, super.thumbColor, super.trackColor, super.trackOutlineColor, super.thumbIcon, super.materialTapTargetSize, super.dragStartBehavior, super.mouseCursor, super.overlayColor, super.splashRadius, super.focusNode, super.statesController, super.onFocusChange, super.autofocus, super.tileColor, super.title, super.subtitle, super.isThreeLine, super.dense, super.contentPadding, super.secondary, super.selected, super.controlAffinity, super.shape, super.selectedTileColor, super.visualDensity, super.enableFeedback, super.horizontalTitleGap, super.minVerticalPadding, super.minLeadingWidth, super.minTileHeight, super.hoverColor, super.internalAddSemanticForOnTap});
  @override Widget build(BuildContext context) {
    final d = _design(context);
    return KItem(
      title: title,
      subtitle: subtitle,
      leading: secondary,
      contentPadding: contentPadding,
      enabled: onChanged != null,
      focusNode: focusNode,
      onFocusChange: onFocusChange,
      autofocus: autofocus,
      onTap: onChanged == null ? null : () => onChanged!(!value),
      trailing: ExcludeFocus(
        child: Switch(
          value: value,
          onChanged: onChanged,
          activeTrackColor: d.actionFill,
          activeThumbColor: d.onAccent,
          inactiveTrackColor: d.input,
          trackOutlineColor: WidgetStateProperty.resolveWith(
            (states) => states.contains(WidgetState.selected) ? null : d.border,
          ),
        ),
      ),
    );
  }
}

class KCheckRow extends CheckboxListTile {
  const KCheckRow({super.key, required super.value, required super.onChanged, super.mouseCursor, super.activeColor, super.fillColor, super.checkColor, super.hoverColor, super.overlayColor, super.splashRadius, super.materialTapTargetSize, super.visualDensity, super.focusNode, super.statesController, super.autofocus, super.shape, super.side, super.isError, super.enabled, super.tileColor, super.title, super.subtitle, super.isThreeLine, super.dense, super.secondary, super.selected, super.controlAffinity, super.contentPadding, super.tristate, super.checkboxShape, super.selectedTileColor, super.onFocusChange, super.enableFeedback, super.horizontalTitleGap, super.minVerticalPadding, super.minLeadingWidth, super.minTileHeight, super.checkboxSemanticLabel, super.checkboxScaleFactor, super.titleAlignment, super.internalAddSemanticForOnTap});
  @override Widget build(BuildContext context) => _surface(context, CheckboxListTile(
    value: value,
    onChanged: onChanged,
    mouseCursor: mouseCursor,
    activeColor: activeColor,
    fillColor: fillColor,
    checkColor: checkColor,
    hoverColor: hoverColor,
    overlayColor: overlayColor,
    splashRadius: splashRadius,
    materialTapTargetSize: materialTapTargetSize,
    visualDensity: visualDensity,
    focusNode: focusNode,
    statesController: statesController,
    autofocus: autofocus,
    shape: shape,
    side: side,
    isError: isError,
    enabled: enabled,
    tileColor: tileColor,
    title: title,
    subtitle: subtitle,
    isThreeLine: isThreeLine,
    dense: dense,
    secondary: secondary,
    selected: selected,
    controlAffinity: controlAffinity,
    contentPadding: contentPadding,
    tristate: tristate,
    checkboxShape: checkboxShape,
    selectedTileColor: selectedTileColor,
    onFocusChange: onFocusChange,
    enableFeedback: enableFeedback,
    horizontalTitleGap: horizontalTitleGap,
    minVerticalPadding: minVerticalPadding,
    minLeadingWidth: minLeadingWidth,
    minTileHeight: minTileHeight,
    checkboxSemanticLabel: checkboxSemanticLabel,
    checkboxScaleFactor: checkboxScaleFactor,
    titleAlignment: titleAlignment,
    internalAddSemanticForOnTap: internalAddSemanticForOnTap,
  ));
}

class KSegmentedChoice<T> extends SegmentedButton<T> {
  const KSegmentedChoice({super.key, required super.segments, required super.selected, super.onSelectionChanged, super.multiSelectionEnabled, super.emptySelectionAllowed, super.expandedInsets, super.style, super.showSelectedIcon, super.selectedIcon, super.direction});
  @override State<SegmentedButton<T>> createState() => _KSegmentedChoiceState<T>();
}
class _KSegmentedChoiceState<T> extends State<SegmentedButton<T>> {
  @override Widget build(BuildContext context) {
    final d = _design(context);
    final items = [for (final segment in widget.segments) _segment(d, segment)];
    return DecoratedBox(decoration: BoxDecoration(color: d.navigation, borderRadius: BorderRadius.circular(KRadius.control)),
      child: Padding(padding: const EdgeInsets.all(4), child: widget.direction == Axis.horizontal
        ? Row(
            mainAxisSize: widget.expandedInsets == null ? MainAxisSize.min : MainAxisSize.max,
            children: [
              for (final item in items)
                Flexible(fit: widget.expandedInsets == null ? FlexFit.loose : FlexFit.tight, child: item),
            ],
          )
        : Column(mainAxisSize: MainAxisSize.min, children: items)));
  }

  Widget _segment(KDesign design, ButtonSegment<T> segment) {
    final selected = widget.selected.contains(segment.value);
    final defaults = ButtonStyle(
      foregroundColor: WidgetStatePropertyAll(selected ? design.onSecondaryContainer : design.secondary),
      backgroundColor: WidgetStatePropertyAll(selected ? design.secondaryContainer : Colors.transparent),
    );
    final style = widget.style;
    return Semantics(
      selected: selected,
      child: KTextAction(
        onPressed: widget.onSelectionChanged == null || !segment.enabled ? null : () {
          final next = widget.multiSelectionEnabled ? {...widget.selected} : <T>{};
          if (selected) {
            if (widget.multiSelectionEnabled) next.remove(segment.value);
            else if (!widget.emptySelectionAllowed) return;
          } else { next.add(segment.value); }
          if (next.isNotEmpty || widget.emptySelectionAllowed) widget.onSelectionChanged!(next);
        },
        style: defaults.copyWith(
          foregroundColor: WidgetStateProperty.resolveWith((states) {
            final segmentStates = { ...states, if (selected) WidgetState.selected };
            return style?.foregroundColor?.resolve(segmentStates) ?? defaults.foregroundColor!.resolve(states);
          }),
          backgroundColor: WidgetStateProperty.resolveWith((states) {
            final segmentStates = { ...states, if (selected) WidgetState.selected };
            return style?.backgroundColor?.resolve(segmentStates) ?? defaults.backgroundColor!.resolve(states);
          }),
        ),
        child: segment.label ?? segment.icon ?? const SizedBox.shrink(),
      ),
    );
  }
}
