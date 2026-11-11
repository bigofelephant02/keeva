import 'package:flutter/material.dart';
import 'package:material_color_utilities/material_color_utilities.dart' as mcu;

import 'tokens.dart';
import 'editor.dart';
import 'product_controls.dart' show KItem, kActionStyle;

enum KButtonKind { primary, accentTonal, secondary, tonal, quiet, danger }

/// A filled category marker. Keep commands and entry identity separate.
enum KIconTone { primary, secondary, tertiary }

class KCategoryIcon extends StatelessWidget {
  const KCategoryIcon({
    super.key,
    required this.icon,
    this.tone = KIconTone.primary,
    this.colors,
    this.size,
  });

  final IconData icon;
  final KIconTone tone;
  final (Color background, Color foreground)? colors;
  final double? size;

  static (Color, Color) colorsForSeed(
    KDesign design,
    int seed, {
    bool lightInk = true,
  }) {
    final palette = mcu.TonalPalette.fromHct(mcu.Hct.fromInt(seed));
    final strong = design.highContrast;
    if (design.dark || !lightInk) {
      return (
        Color(palette.get(strong ? 80 : 72)),
        Color(palette.get(strong ? 8 : 16)),
      );
    }
    return (Color(palette.get(strong ? 39 : 50)), Colors.white);
  }

  @override
  Widget build(BuildContext context) {
    final d = KDesign.of(context);
    final (background, foreground) = colors ?? switch (tone) {
      KIconTone.primary => (d.actionFill, d.onAccent),
      KIconTone.secondary => (
        d.palette[KColorRole.secondaryAccent],
        d.palette[KColorRole.onSecondaryAccent],
      ),
      KIconTone.tertiary => (
        d.palette[KColorRole.tertiaryAccent],
        d.palette[KColorRole.onTertiaryAccent],
      ),
    };
    final dimension = size ?? d.metrics.categoryIconSize;
    return ExcludeSemantics(
      child: SizedBox.square(
        dimension: dimension,
        child: DecoratedBox(
          decoration: BoxDecoration(color: background, shape: BoxShape.circle),
          child: Center(
            child: Icon(
              icon,
              color: foreground,
              size: dimension / 2,
            ),
          ),
        ),
      ),
    );
  }
}

enum KEntryGlyph {
  login(Icons.key_rounded, 0xff62666e),
  card(Icons.credit_card_rounded, 0xffae4e59),
  identity(Icons.badge_outlined, 0xff147584),
  network(Icons.wifi_rounded, 0xff2667aa),
  server(Icons.terminal_rounded, 0xff4d6082),
  note(Icons.description_outlined, 0xff89601c),
  license(Icons.confirmation_number_outlined, 0xff6554a6),
  generic(Icons.inventory_2_outlined, 0xff686970);

  const KEntryGlyph(this.icon, this.seed);
  final IconData icon;
  final int seed;
}

class KEntryIcon extends StatelessWidget {
  const KEntryIcon({super.key, required this.size, required this.glyph, this.image, this.identity});

  final double size;
  final KEntryGlyph glyph;
  final Widget? image;
  final String? identity;

  @override
  Widget build(BuildContext context) {
    final design = KDesign.of(context);
    const seeds = [0xffee438e, 0xff00ab98, 0xffef8723];
    var hash = 0;
    for (final unit in (identity ?? '').codeUnits) {
      hash = (hash * 31 + unit) & 0x7fffffff;
    }
    final seed = identity == null ? glyph.seed : seeds[hash % seeds.length];
    final tones = mcu.TonalPalette.fromHct(mcu.Hct.fromInt(seed));
    final ink = Color(tones.get(design.dark ? 88 : 34));
    final highlight = Color(tones.get(design.dark ? 48 : 73));
    final fill = image == null
        ? Color(tones.get(design.dark ? 24 : 93))
        : design.background;
    return ExcludeSemantics(
      child: Container(
        width: size,
        height: size,
        padding: image == null ? EdgeInsets.zero : EdgeInsets.all(size * .14),
        clipBehavior: Clip.antiAlias,
        decoration: ShapeDecoration(
          color: fill,
          shape: RoundedSuperellipseBorder(
            borderRadius: BorderRadius.circular(size * .24),
          ),
        ),
        alignment: Alignment.center,
        child: image ?? Stack(
          alignment: Alignment.center,
          children: [
            Positioned(
              left: size * .14,
              top: size * .14,
              child: SizedBox.square(
                dimension: size * .38,
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    color: highlight,
                  ),
                ),
              ),
            ),
            Icon(glyph.icon, size: size * .58, color: ink),
          ],
        ),
      ),
    );
  }
}

class KEntryListItem extends StatelessWidget {
  const KEntryListItem({
    super.key,
    required this.title,
    required this.leading,
    this.subtitle,
    this.trailing,
    this.selected = false,
    this.compact = false,
    this.maxLines = 1,
    this.onTap,
  });

  final String title;
  final String? subtitle;
  final Widget leading;
  final Widget? trailing;
  final bool selected, compact;
  final int maxLines;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final d = KDesign.of(context);
    final supportingText = subtitle;
    // Keep tile paint on this surface so it scrolls and clips with the row.
    return Material(
      type: MaterialType.transparency,
      child: KItem(
        minTileHeight: compact
            ? d.metrics.workspaceCompactRowHeight
            : d.metrics.workspaceRowHeight,
        minVerticalPadding: compact ? KSpace.xs : KSpace.sm,
        horizontalTitleGap: KSpace.md,
        contentPadding: const EdgeInsets.symmetric(horizontal: KSpace.md),
        selected: selected,
        selectedColor: d.onSelection,
        selectedTileColor: d.selection,
        leading: leading,
        trailing: trailing,
        title: Text(
          title,
          maxLines: maxLines,
          overflow: TextOverflow.ellipsis,
          style: d.typography.workspaceRowTitle(selected: selected),
        ),
        subtitle: supportingText == null || supportingText.isEmpty
            ? null
            : Text(
                supportingText,
                maxLines: maxLines,
                overflow: TextOverflow.ellipsis,
                style: d.typography.workspaceRowSubtitle.copyWith(
                  color: d.secondary,
                ),
              ),
        onTap: onTap,
      ),
    );
  }
}

/// Stable local identity for an entry without a user-provided image.
class KNameAvatar extends StatelessWidget {
  const KNameAvatar({super.key, required this.name, this.size = 40});

  final String name;
  final double size;

  @override
  Widget build(BuildContext context) {
    final d = KDesign.of(context);
    final initials = name.trim().characters.take(2).toString().toUpperCase();
    return ExcludeSemantics(
      child: SizedBox.square(
        dimension: size,
        child: DecoratedBox(
          decoration: ShapeDecoration(
            color: d.secondaryContainer,
            shape: RoundedSuperellipseBorder(
              borderRadius: BorderRadius.circular(size * .25),
            ),
          ),
          child: Center(
            child: initials.isEmpty
                ? Icon(Icons.inventory_2_rounded, size: size * .48, color: d.onSecondaryContainer)
                : Text(
                    initials,
                    style: d.typography.section.copyWith(
                      fontSize: size * .36,
                      height: 1,
                      color: d.onSecondaryContainer,
                    ),
                  ),
          ),
        ),
      ),
    );
  }
}

class KButton extends StatelessWidget {
  const KButton(
    this.label, {
    super.key,
    this.onPressed,
    this.kind = KButtonKind.secondary,
    this.icon,
    this.busy = false,
    this.autofocus = false,
    this.disabledFill,
    this.colors,
  });
  final String label;
  final VoidCallback? onPressed;
  final KButtonKind kind;
  final IconData? icon;
  final Color? disabledFill;
  final (Color background, Color foreground)? colors;
  final bool busy, autofocus;
  @override
  Widget build(BuildContext context) {
    final d = KDesign.of(context);
    final type = d.typography;
    final metrics = d.metrics;
    final filled = kind == KButtonKind.primary;
    final accentTonal = kind == KButtonKind.accentTonal;
    final secondary = kind == KButtonKind.tonal || kind == KButtonKind.secondary;
    final disabled = onPressed == null && !busy;
    final foreground = disabled
        ? d.disabled
        : colors != null
        ? colors!.$2
        : filled
        ? d.onAccent
        : accentTonal
        ? d.onPrimaryContainer
        : secondary
        ? d.onSecondaryContainer
        : kind == KButtonKind.danger
        ? d.danger
        : kind == KButtonKind.quiet
        ? (d.colorway == KColorway.keelune ? d.onNavigationSelection : d.accent)
        : d.text;
    final line =
        MediaQuery.textScalerOf(context).scale(type.control.fontSize!) *
        type.control.height!;
    final content = Row(
      mainAxisSize: MainAxisSize.min,
      mainAxisAlignment: MainAxisAlignment.center,
      children: [
        if (icon != null) ...[
          SizedBox(
            width: metrics.buttonIcon,
            height: line,
            child: Center(child: Icon(icon, size: metrics.buttonIcon)),
          ),
          const SizedBox(width: KSpace.iconLabel),
        ],
        Flexible(
          child: Text(
            label,
            textAlign: TextAlign.center,
            textHeightBehavior: const TextHeightBehavior(
              leadingDistribution: TextLeadingDistribution.even,
            ),
          ),
        ),
      ],
    );
    return TextButton(
      onPressed: busy ? null : onPressed,
      clipBehavior: Clip.antiAlias,
      autofocus: autofocus,
      style: kActionStyle(context, filled ? 'KPrimaryAction' : (accentTonal || secondary) ? 'KSecondaryAction' : 'KTextAction', ButtonStyle(
        // Own the geometry: Material's adaptive density must not shrink this box.
        visualDensity: VisualDensity.standard,
        tapTargetSize: MaterialTapTargetSize.shrinkWrap,
        alignment: Alignment.center,
        animationDuration: KMotion.resolve(context, KMotion.feedback),
        minimumSize: WidgetStatePropertyAll(
          Size(metrics.buttonMinWidth, metrics.target),
        ),
        padding: WidgetStatePropertyAll(metrics.buttonPadding),
        elevation: const WidgetStatePropertyAll(0),
        shadowColor: const WidgetStatePropertyAll(Colors.transparent),
        splashFactory: NoSplash.splashFactory,
        foregroundColor: WidgetStatePropertyAll(foreground),
        backgroundColor: WidgetStatePropertyAll(
          filled
              ? (disabled ? d.navigation : d.actionFill)
              : secondary
              ? (disabled ? d.navigation : d.secondaryContainer)
              : Colors.transparent,
        ),
        overlayColor: const WidgetStatePropertyAll(Colors.transparent),
        side: WidgetStateProperty.resolveWith(
          (s) => BorderSide(
            color: s.contains(WidgetState.focused) && FocusManager.instance.highlightMode == FocusHighlightMode.traditional
                ? d.focus
                : kind == KButtonKind.secondary
                ? d.separator
                : Colors.transparent,
            width: s.contains(WidgetState.focused) && FocusManager.instance.highlightMode == FocusHighlightMode.traditional
                ? KStroke.focus
                : KStroke.border,
          ),
        ),
        shape: WidgetStatePropertyAll(
          RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(KRadius.control),
          ),
        ),
        textStyle: WidgetStatePropertyAll(type.control),
      )).copyWith(
        backgroundColor: WidgetStatePropertyAll(
          disabled && disabledFill != null ? disabledFill!
          : disabled && (filled || secondary || accentTonal) ? d.navigation
          : colors != null ? colors!.$1
          : filled ? d.actionFill
          : accentTonal ? d.primaryContainer
          : secondary ? d.secondaryContainer
          : Colors.transparent,
        ),
      ),
      child: Semantics(
        label: busy ? '$label，正在处理' : null,
        child: Stack(
          alignment: Alignment.center,
          children: [
            // Keep the original label's size during loading, including wrapped labels.
            Visibility(
              visible: !busy,
              maintainSize: true,
              maintainAnimation: true,
              maintainState: true,
              child: ConstrainedBox(
                constraints: BoxConstraints(minHeight: line),
                child: content,
              ),
            ),
            if (busy)
              ExcludeSemantics(
                child: SizedBox.square(
                  dimension: metrics.buttonIcon,
                  child: CircularProgressIndicator(
                    strokeWidth: KStroke.progress,
                    color: foreground,
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }
}

class KIconAction extends StatelessWidget {
  const KIconAction({
    super.key,
    required this.icon,
    required this.label,
    this.onPressed,
    this.selected = false,
  });
  final IconData icon;
  final String label;
  final VoidCallback? onPressed;
  final bool selected;
  @override
  Widget build(BuildContext context) {
    final d = KDesign.of(context);
    final foreground = onPressed == null
        ? d.disabled
        : selected
        ? d.onSelection
        : d.secondary;
    return Tooltip(
      message: label,
      child: SizedBox.square(
        dimension: d.metrics.target,
        child: TextButton(
          onPressed: onPressed,
          style: kActionStyle(context, 'KIconButton', ButtonStyle(
            visualDensity: VisualDensity.standard,
            tapTargetSize: MaterialTapTargetSize.shrinkWrap,
            minimumSize: WidgetStatePropertyAll(Size.square(d.metrics.target)),
            padding: const WidgetStatePropertyAll(EdgeInsets.zero),
            elevation: const WidgetStatePropertyAll(0),
        shadowColor: const WidgetStatePropertyAll(Colors.transparent),
        splashFactory: NoSplash.splashFactory,
        foregroundColor: WidgetStatePropertyAll(foreground),
            backgroundColor: WidgetStatePropertyAll(
              selected ? d.selection : Colors.transparent,
            ),
            overlayColor: const WidgetStatePropertyAll(Colors.transparent),
            side: WidgetStateProperty.resolveWith(
              (states) => BorderSide(
                color: states.contains(WidgetState.focused) && FocusManager.instance.highlightMode == FocusHighlightMode.traditional && FocusManager.instance.highlightMode == FocusHighlightMode.traditional
                    ? d.focus
                    : Colors.transparent,
                width: KStroke.focus,
              ),
            ),
            shape: WidgetStatePropertyAll(
              RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(
                  KRadius.controlFor(d.profile),
                ),
              ),
            ),
            animationDuration: KMotion.resolve(context, KMotion.feedback),
          )),
          child: Icon(icon, size: d.metrics.icon, semanticLabel: label),
        ),
      ),
    );
  }
}

class KField extends StatelessWidget {
  const KField({
    super.key,
    required this.label,
    this.controller,
    this.hint,
    this.help,
    this.error,
    this.obscure = false,
    this.enabled = true,
    this.readOnly = false,
    this.trailing,
    this.lines = 1,
    this.onChanged,
    this.onSubmitted,
    this.keyboardType,
    this.inputAction,
    this.editor = false,
    this.style,
  });
  final String label;
  final TextEditingController? controller;
  final String? hint, help, error;
  final bool obscure, enabled, readOnly;
  final Widget? trailing;
  final int lines;
  final ValueChanged<String>? onChanged, onSubmitted;
  final TextInputType? keyboardType;
  final TextInputAction? inputAction;
  final bool editor;
  final TextStyle? style;
  @override
  Widget build(BuildContext context) {
    final d = KDesign.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (label.isNotEmpty) ...[
          Text(label, style: d.typography.control.copyWith(color: d.text)),
          const SizedBox(height: KSpace.labelField),
        ],
        ConstrainedBox(
          constraints: BoxConstraints(minHeight: d.metrics.fieldHeight),
          child: TextField(
            style: (style ?? d.typography.body).copyWith(color: d.text),
            controller: controller,
            obscureText: obscure,
            enabled: enabled,
            readOnly: readOnly,
            maxLines: obscure ? 1 : lines,
            keyboardType: keyboardType,
            textInputAction: inputAction,
            onChanged: onChanged,
            onSubmitted: onSubmitted,
            autofillHints: null,
            enableSuggestions: !obscure,
            autocorrect: false,
            enableIMEPersonalizedLearning: false,
            decoration: (editor
                ? KEditorFields.decoration(context)
                : InputDecoration(fillColor: d.input)).copyWith(
              hintText: hint,
              suffixIcon: trailing,
              fillColor: enabled ? null : d.navigation,
              focusedBorder: error == null
                  ? null
                  : OutlineInputBorder(
                      borderRadius: BorderRadius.circular(
                        KRadius.controlFor(d.profile),
                      ),
                      borderSide: BorderSide(
                        color: d.danger,
                        width: KStroke.focus,
                      ),
                    ),
              enabledBorder: error == null
                  ? null
                  : OutlineInputBorder(
                      borderRadius: BorderRadius.circular(
                        KRadius.controlFor(d.profile),
                      ),
                      borderSide: BorderSide(color: d.danger),
                    ),
            ),
          ),
        ),
        if (error != null || help != null) ...[
          const SizedBox(height: KSpace.labelField),
          Text(
            error ?? help!,
            style: Theme.of(context).textTheme.bodySmall
                ?.copyWith(color: error == null ? d.secondary : d.danger),
          ),
        ],
      ],
    );
  }
}

enum KNoticeKind { info, error, warning, success }

class KNotice extends StatelessWidget {
  const KNotice(
    this.message, {
    super.key,
    this.kind = KNoticeKind.info,
    this.action,
    this.iconColor,
  });
  final String message;
  final KNoticeKind kind;
  final Widget? action;
  final Color? iconColor;
  @override
  Widget build(BuildContext context) {
    final d = KDesign.of(context);
    final color = switch (kind) {
      KNoticeKind.info => d.accent,
      KNoticeKind.error => d.danger,
      KNoticeKind.warning => d.warning,
      KNoticeKind.success => d.success,
    };
    final (container, foreground) = switch (kind) {
      KNoticeKind.info => (d.primaryContainer, d.onPrimaryContainer),
      KNoticeKind.error => (d.dangerContainer, d.onDangerContainer),
      KNoticeKind.warning => (d.warningContainer, d.onWarningContainer),
      KNoticeKind.success => (d.successContainer, d.onSuccessContainer),
    };
    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: container,
        borderRadius: BorderRadius.circular(KRadius.notice),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Icon(
                switch (kind) {
                  KNoticeKind.info => Icons.info_outline,
                  KNoticeKind.error => Icons.error_outline,
                  KNoticeKind.warning => Icons.warning_amber_rounded,
                  KNoticeKind.success => Icons.check_circle_outline,
                },
                size: 18,
                color: iconColor ?? color,
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  message,
                  style: d.typography.body.copyWith(color: foreground),
                ),
              ),
            ],
          ),
          if (action != null)
            Align(
              alignment: Alignment.centerRight,
              child: Padding(
                padding: const EdgeInsets.only(top: 8),
                child: action!,
              ),
            ),
        ],
      ),
    );
  }
}

class KListRow extends StatelessWidget {
  const KListRow({
    super.key,
    required this.title,
    this.subtitle,
    this.icon = Icons.key_outlined,
    this.leading,
    this.selected = false,
    this.trailing,
    this.onTap,
  });
  final String title;
  final String? subtitle;
  final IconData icon;
  final Widget? leading;
  final bool selected;
  final Widget? trailing;
  final VoidCallback? onTap;
  @override
  Widget build(BuildContext context) {
    final d = KDesign.of(context);
    return Material(
      color: selected ? d.selection : Colors.transparent,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(KRadius.rowFor(d.profile)),
      ),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onTap,
        hoverColor: d.hoverOverlay(d.text),
        highlightColor: d.pressedOverlay(d.text),
        focusColor: d.selection,
        customBorder: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(KRadius.rowFor(d.profile)),
        ),
        child: ConstrainedBox(
          constraints: BoxConstraints(minHeight: d.metrics.rowHeight),
          child: Padding(
            padding: d.metrics.rowPadding,
            child: Row(
              children: [
                leading ?? Icon(
                  icon,
                  size: d.profile.iconSize,
                  color: selected ? d.onSelection : d.secondary,
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        title,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                          color: selected ? d.onSelection : d.text,
                        ),
                      ),
                      if (subtitle != null)
                        Text(
                          subtitle!,
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: Theme.of(context).textTheme.bodySmall
                              ?.copyWith(
                                color: selected ? d.onSelection : d.secondary,
                              ),
                        ),
                    ],
                  ),
                ),
                if (trailing != null) ...[const SizedBox(width: 8), trailing!],
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class KContentState extends StatelessWidget {
  const KContentState({
    super.key,
    required this.title,
    required this.description,
    this.loading = false,
    this.action,
  });
  final String title, description;
  final bool loading;
  final Widget? action;
  @override
  Widget build(BuildContext context) => Center(
    child: Padding(
      padding: const EdgeInsets.all(24),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (loading)
            const SizedBox(
              width: 22,
              height: 22,
              child: CircularProgressIndicator(strokeWidth: 2),
            )
          else
            Icon(Icons.inbox_outlined, color: KDesign.of(context).secondary),
          const SizedBox(height: 12),
          Text(
            title,
            style: Theme.of(context).textTheme.titleMedium,
            textAlign: TextAlign.center,
          ),
          const SizedBox(height: 8),
          Text(
            description,
            textAlign: TextAlign.center,
            style: Theme.of(context).textTheme.bodySmall,
          ),
          if (action != null)
            Padding(padding: const EdgeInsets.only(top: 16), child: action!),
        ],
      ),
    ),
  );
}

class KConfirmDialog extends StatelessWidget {
  const KConfirmDialog({
    super.key,
    required this.title,
    required this.message,
    required this.confirmLabel,
    this.danger = false,
  });
  final String title, message, confirmLabel;
  final bool danger;
  @override
  Widget build(BuildContext context) => Dialog(
    backgroundColor: KDesign.of(context).elevated,
    shape: RoundedRectangleBorder(
      borderRadius: BorderRadius.circular(KRadius.dialog),
    ),
    insetPadding: const EdgeInsets.all(24),
    child: ConstrainedBox(
      constraints: const BoxConstraints(maxWidth: KLayout.dialogMax),
      child: SingleChildScrollView(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(title, style: Theme.of(context).textTheme.titleLarge),
              const SizedBox(height: 12),
              Text(message),
              const SizedBox(height: 24),
              Wrap(
                alignment: WrapAlignment.end,
                spacing: 8,
                runSpacing: 8,
                children: [
                  KButton(
                    '取消',
                    autofocus: true,
                    onPressed: () => Navigator.pop(context, false),
                  ),
                  KButton(
                    confirmLabel,
                    kind: danger ? KButtonKind.danger : KButtonKind.primary,
                    onPressed: () => Navigator.pop(context, true),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    ),
  );
}

/// Border geometry for embedded editors. Child owns input, never outer sizing.
class KInputSurface extends StatelessWidget {
  const KInputSurface({
    super.key, required this.child, required this.focused,
    this.enabled = true, this.error, this.trailing, this.appearance,
  });
  final Widget child;
  final bool focused, enabled;
  final String? error;
  final Widget? trailing;
  final InputDecoration? appearance;

  @override
  Widget build(BuildContext context) {
    final d = KDesign.of(context);
    final line = MediaQuery.textScalerOf(context).scale(d.typography.body.fontSize!) *
        d.typography.body.height!;
    final height = (line + 18).clamp(d.metrics.fieldHeight, double.infinity);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        Container(
          height: height,
          decoration: ShapeDecoration(
            color: enabled ? appearance?.fillColor ?? d.input : d.navigation,
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(KRadius.controlFor(d.profile)),
              side: BorderSide(
                color: error != null
                    ? d.danger
                    : focused
                    ? appearance?.focusedBorder?.borderSide.color ?? d.focus
                    : enabled
                    ? appearance?.enabledBorder?.borderSide.color ?? d.border
                    : d.separator,
                width: focused || error != null || (enabled && d.highContrast)
                    ? KStroke.focus
                    : KStroke.border,
              ),
            ),
          ),
          padding: const EdgeInsets.symmetric(horizontal: 12),
          child: Row(children: [
            Expanded(child: Center(child: SizedBox(height: line, child: child))),
            if (trailing != null) trailing!,
          ]),
        ),
        if (error != null) ...[
          const SizedBox(height: KSpace.labelField),
          Text(error!, style: d.typography.caption.copyWith(color: d.danger)),
        ],
      ],
    );
  }
}
