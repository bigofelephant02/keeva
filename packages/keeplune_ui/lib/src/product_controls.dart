import 'package:flutter/material.dart';
import 'package:flutter/cupertino.dart' show CupertinoSwitch;
import 'tokens.dart';

part 'controls/actions.dart';
part 'controls/input.dart';
part 'controls/selection.dart';
part 'controls/overlays.dart';
part 'controls/content.dart';

// Compatibility-preserving controls for existing product forms. Material is
// an internal rendering primitive; callers consume Keelune roles and states.
KDesign _design(BuildContext context) {
  final theme = Theme.of(context);
  return theme.extension<KDesign>() ??
      KDesign(
        profile: KLayout.profileForWindow(context),
        brightness: theme.brightness,
        highContrast: MediaQuery.maybeOf(context)?.highContrast ?? false,
        typographyPlatform: theme.platform,
      );
}

Widget _surface(BuildContext context, Widget child) => Theme(
  data: _design(context).theme().copyWith(platform: Theme.of(context).platform),
  child: child,
);

ButtonStyle kActionStyle(BuildContext context, String role, ButtonStyle? custom) {
  final d = _design(context);
  final filled = role == 'KPrimaryAction';
  final tonal = role == 'KSecondaryAction';
  final baseForeground = custom?.foregroundColor;
  final style = ButtonStyle(
    visualDensity: VisualDensity.standard,
    tapTargetSize: MaterialTapTargetSize.shrinkWrap,
    minimumSize: WidgetStatePropertyAll(Size(role == 'KIconButton' ? d.metrics.target : 64, d.metrics.target)),
    padding: WidgetStatePropertyAll(role == 'KIconButton' ? const EdgeInsets.all(8) : d.metrics.buttonPadding),
    textStyle: WidgetStatePropertyAll(d.typography.control),
    backgroundColor: WidgetStatePropertyAll(filled ? d.actionFill : tonal ? d.secondaryContainer : Colors.transparent),
    foregroundColor: WidgetStatePropertyAll(filled ? d.onAccent : tonal ? d.onSecondaryContainer : d.accent),
    shape: WidgetStatePropertyAll(RoundedRectangleBorder(borderRadius: BorderRadius.circular(KRadius.control))),
  ).merge(custom);
  return style.copyWith(
    elevation: const WidgetStatePropertyAll(0),
    shadowColor: const WidgetStatePropertyAll(Colors.transparent),
    surfaceTintColor: const WidgetStatePropertyAll(Colors.transparent),
    splashFactory: NoSplash.splashFactory,
    overlayColor: const WidgetStatePropertyAll(Colors.transparent),
    foregroundColor: WidgetStateProperty.resolveWith((states) {
      var color = baseForeground?.resolve(states) ?? (filled ? d.onAccent : tonal ? d.onSecondaryContainer : role == 'KIconButton' ? d.secondary : d.accent);
      if (states.contains(WidgetState.disabled)) return d.disabled;
      if (states.contains(WidgetState.pressed)) color = color.withValues(alpha: .65);
      return color;
    }),
    side: WidgetStateProperty.resolveWith((states) => BorderSide(
      color: states.contains(WidgetState.focused) && FocusManager.instance.highlightMode == FocusHighlightMode.traditional ? d.focus : Colors.transparent,
      width: KStroke.focus)),
  );
}

