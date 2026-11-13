part of '../product_controls.dart';

class KItem extends ListTile {
  const KItem({super.key, super.leading, super.title, super.subtitle, super.trailing, super.isThreeLine, super.dense, super.visualDensity, super.shape, super.style, super.selectedColor, super.iconColor, super.textColor, super.titleTextStyle, super.subtitleTextStyle, super.leadingAndTrailingTextStyle, super.contentPadding, super.enabled, super.onTap, super.onLongPress, super.onFocusChange, super.mouseCursor, super.selected, super.focusColor, super.hoverColor, super.splashColor, super.focusNode, super.autofocus, super.tileColor, super.selectedTileColor, super.enableFeedback, super.horizontalTitleGap, super.minVerticalPadding, super.minLeadingWidth, super.minTileHeight, super.titleAlignment, super.internalAddSemanticForOnTap, super.statesController});
  @override Widget build(BuildContext context) => _surface(context, ListTile(
    leading: leading,
    title: title,
    subtitle: subtitle,
    trailing: trailing,
    isThreeLine: isThreeLine,
    dense: dense,
    visualDensity: visualDensity,
    shape: shape ?? Theme.of(context).listTileTheme.shape ?? RoundedRectangleBorder(borderRadius: BorderRadius.circular(KRadius.row)),
    style: style,
    selectedColor: selectedColor ?? Theme.of(context).listTileTheme.selectedColor ?? _design(context).onSelection,
    iconColor: iconColor ?? _design(context).secondary,
    textColor: textColor,
    titleTextStyle: titleTextStyle ?? Theme.of(context).listTileTheme.titleTextStyle ?? _design(context).typography.body.copyWith(color: _design(context).text),
    subtitleTextStyle: subtitleTextStyle ?? Theme.of(context).listTileTheme.subtitleTextStyle ?? _design(context).typography.caption.copyWith(color: _design(context).secondary),
    leadingAndTrailingTextStyle: leadingAndTrailingTextStyle,
    contentPadding: contentPadding,
    enabled: enabled,
    onTap: onTap,
    onLongPress: onLongPress,
    onFocusChange: onFocusChange,
    mouseCursor: mouseCursor,
    selected: selected,
    focusColor: KFocusVisibility.keyboardOf(context)
        ? focusColor ?? _design(context).focus.withValues(alpha: .08)
        : Colors.transparent,
    hoverColor: hoverColor ?? _design(context).hoverOverlay(_design(context).text),
    splashColor: Colors.transparent,
    focusNode: focusNode,
    autofocus: autofocus,
    tileColor: tileColor,
    selectedTileColor: selectedTileColor ?? Theme.of(context).listTileTheme.selectedTileColor ?? _design(context).selection,
    enableFeedback: enableFeedback,
    horizontalTitleGap: horizontalTitleGap,
    minVerticalPadding: minVerticalPadding,
    minLeadingWidth: minLeadingWidth,
    minTileHeight: minTileHeight,
    titleAlignment: titleAlignment,
    internalAddSemanticForOnTap: internalAddSemanticForOnTap,
    statesController: statesController,
  ));
}

class KTag extends Chip {
  const KTag({super.key, super.avatar, required super.label, super.labelStyle, super.labelPadding, super.deleteIcon, super.onDeleted, super.deleteIconColor, super.deleteButtonTooltipMessage, super.side, super.shape, super.clipBehavior, super.focusNode, super.autofocus, super.color, super.backgroundColor, super.padding, super.visualDensity, super.materialTapTargetSize, super.elevation, super.shadowColor, super.surfaceTintColor, super.iconTheme, super.avatarBoxConstraints, super.deleteIconBoxConstraints, super.chipAnimationStyle, super.mouseCursor});
  @override Widget build(BuildContext context) => _surface(context, Chip(
    avatar: avatar,
    label: label,
    labelStyle: _design(context).typography.caption.copyWith(color: _design(context).onSecondaryContainer),
    labelPadding: labelPadding,
    deleteIcon: deleteIcon,
    onDeleted: onDeleted,
    deleteIconColor: deleteIconColor,
    deleteButtonTooltipMessage: deleteButtonTooltipMessage,
    side: side,
    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
    clipBehavior: clipBehavior,
    focusNode: focusNode,
    autofocus: autofocus,
    color: color,
    backgroundColor: _design(context).secondaryContainer,
    padding: padding,
    visualDensity: visualDensity,
    materialTapTargetSize: materialTapTargetSize,
    elevation: 0,
    shadowColor: Colors.transparent,
    surfaceTintColor: surfaceTintColor,
    iconTheme: iconTheme,
    avatarBoxConstraints: avatarBoxConstraints,
    deleteIconBoxConstraints: deleteIconBoxConstraints,
    chipAnimationStyle: chipAnimationStyle,
    mouseCursor: mouseCursor,
  ));
}

class KDisclosure extends ExpansionTile {
  const KDisclosure({super.key, super.leading, required super.title, super.subtitle, super.onExpansionChanged, super.children, super.trailing, super.showTrailingIcon, super.initiallyExpanded, super.maintainState, super.tilePadding, super.expandedCrossAxisAlignment, super.expandedAlignment, super.childrenPadding, super.backgroundColor, super.collapsedBackgroundColor, super.textColor, super.collapsedTextColor, super.iconColor, super.collapsedIconColor, super.shape, super.collapsedShape, super.clipBehavior, super.controlAffinity, super.controller, super.dense, super.splashColor, super.visualDensity, super.minTileHeight, super.enableFeedback, super.enabled, super.expansionAnimationStyle, super.internalAddSemanticForOnTap, super.statesController});
  @override State<ExpansionTile> createState() => _KDisclosureState();
}
class _KDisclosureState extends State<ExpansionTile> {
  @override Widget build(BuildContext context) => _surface(context, ExpansionTile(
    leading: widget.leading,
    title: widget.title,
    subtitle: widget.subtitle,
    onExpansionChanged: widget.onExpansionChanged,
    children: widget.children,
    trailing: widget.trailing,
    showTrailingIcon: widget.showTrailingIcon,
    initiallyExpanded: widget.initiallyExpanded,
    maintainState: widget.maintainState,
    tilePadding: widget.tilePadding,
    expandedCrossAxisAlignment: widget.expandedCrossAxisAlignment,
    expandedAlignment: widget.expandedAlignment,
    childrenPadding: widget.childrenPadding,
    backgroundColor: widget.backgroundColor,
    collapsedBackgroundColor: widget.collapsedBackgroundColor,
    textColor: widget.textColor,
    collapsedTextColor: widget.collapsedTextColor,
    iconColor: widget.iconColor,
    collapsedIconColor: widget.collapsedIconColor,
    shape: widget.shape,
    collapsedShape: widget.collapsedShape,
    clipBehavior: widget.clipBehavior,
    controlAffinity: widget.controlAffinity,
    controller: widget.controller,
    dense: widget.dense,
    splashColor: widget.splashColor,
    visualDensity: widget.visualDensity,
    minTileHeight: widget.minTileHeight,
    enableFeedback: widget.enableFeedback,
    enabled: widget.enabled,
    expansionAnimationStyle: widget.expansionAnimationStyle,
    internalAddSemanticForOnTap: widget.internalAddSemanticForOnTap,
    statesController: widget.statesController,
  ));
}

/// Neutral identity/menu trigger: hit target is larger than its visual content.
