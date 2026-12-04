import 'package:material_ui/material_ui.dart';

import '../../theme/tokens.g.dart';
import 'k_context.dart';
import 'k_focus.dart';

/// 设置开关。整行提供唯一的命中区、键盘焦点和读屏操作。
class KSwitchRow extends StatelessWidget {
  const KSwitchRow({
    super.key,
    required this.title,
    required this.value,
    required this.onChanged,
    this.focusNode,
    this.subtitle,
    this.fill,
    this.padding,
    this.compact = false,
  });

  final FocusNode? focusNode;
  final String title;
  final String? subtitle;
  final Color? fill;
  final EdgeInsetsGeometry? padding;
  final bool compact;
  final bool value;
  final ValueChanged<bool>? onChanged;

  @override
  Widget build(BuildContext context) {
    final ui = KUi.of(context);
    return _SwitchAction(
      focusNode: focusNode,
      label: title,
      hint: subtitle,
      fill: fill ?? ui.colors.container,
      value: value,
      onChanged: onChanged,
      child: ConstrainedBox(
        constraints: BoxConstraints(
          minHeight: compact ? ui.metrics.target : ui.metrics.settingsRow,
        ),
        child: Padding(
          padding:
              padding ?? (compact ? EdgeInsets.zero : ui.settingsRowPadding),
          child: Row(
            spacing: KSpace.md,
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      title,
                      style: ui.style(
                        ui.type.rowTitle,
                        color: onChanged == null
                            ? ui.disabled
                            : ui.colors.onSurface,
                      ),
                    ),
                    if (subtitle != null) ...[
                      const SizedBox(height: KSpace.xs),
                      Text(
                        subtitle!,
                        style: ui.style(
                          ui.type.rowSubtitle,
                          color: onChanged == null
                              ? ui.disabled
                              : ui.colors.onSurfaceVariant,
                        ),
                      ),
                    ],
                  ],
                ),
              ),
              _SwitchTrack(value: value, enabled: onChanged != null),
            ],
          ),
        ),
      ),
    );
  }
}

/// 标题行开关。标签和滑轨共享焦点与命中区。
class KCompactSwitch extends StatelessWidget {
  const KCompactSwitch({
    super.key,
    required this.label,
    required this.value,
    required this.onChanged,
    this.semanticLabel,
  });

  final String label;
  final String? semanticLabel;
  final bool value;
  final ValueChanged<bool>? onChanged;

  @override
  Widget build(BuildContext context) {
    final ui = KUi.of(context);
    final ink = onChanged == null
        ? ui.disabled
        : value
        ? ui.colors.onSurface
        : ui.colors.onSurfaceVariant;
    return _SwitchAction(
      label: semanticLabel ?? label,
      compact: true,
      fill: Colors.transparent,
      value: value,
      onChanged: onChanged,
      child: ConstrainedBox(
        constraints: BoxConstraints(
          minHeight: ui.touch
              ? KControlShared.protectionCompactFace
              : KControlShared.protectionFace,
        ),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: KLiquid.switchPad),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            spacing: KControlShared.protectionGap,
            children: [
              Flexible(
                child: Text(
                  label,
                  style: ui
                      .style(KTypeTokens.protectionLabel, color: ink)
                      .copyWith(
                        fontWeight: value
                            ? KTypeTokens.semibold
                            : KTypeTokens.medium,
                      ),
                ),
              ),
              _SwitchTrack(
                value: value,
                enabled: onChanged != null,
                compact: true,
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _SwitchAction extends StatefulWidget {
  const _SwitchAction({
    this.focusNode,
    required this.label,
    this.hint,
    this.compact = false,
    required this.fill,
    required this.value,
    required this.onChanged,
    required this.child,
  });

  final String label;
  final FocusNode? focusNode;
  final String? hint;
  final bool compact;
  final Color fill;
  final bool value;
  final ValueChanged<bool>? onChanged;
  final Widget child;

  @override
  State<_SwitchAction> createState() => _SwitchActionState();
}

class _SwitchActionState extends State<_SwitchAction> {
  final _states = WidgetStatesController();
  bool _focused = false;

  @override
  void dispose() {
    _states.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final ui = KUi.of(context);
    final c = ui.colors;
    final enabled = widget.onChanged != null;
    final radius = BorderRadius.circular(
      widget.compact ? KRadius.pill : KRadius.row,
    );
    final showRing =
        KFocusVisibility.keyboardOf(context) && _focused && enabled;
    return Semantics(
      toggled: widget.value,
      enabled: enabled,
      label: widget.label,
      hint: widget.hint,
      child: Material(
        type: MaterialType.transparency,
        child: InkWell(
          focusNode: widget.focusNode,
          onTap: enabled ? () => widget.onChanged!(!widget.value) : null,
          onFocusChange: (focused) => setState(() => _focused = focused),
          statesController: _states,
          splashFactory: NoSplash.splashFactory,
          overlayColor: const WidgetStatePropertyAll(Colors.transparent),
          child: ValueListenableBuilder(
            valueListenable: _states,
            builder: (_, states, child) {
              final face = DecoratedBox(
                decoration: BoxDecoration(
                  color: ui.overlay(
                    enabled ? widget.fill : Colors.transparent,
                    c.onSurface,
                    hovered: enabled && states.contains(WidgetState.hovered),
                    pressed: enabled && states.contains(WidgetState.pressed),
                  ),
                  borderRadius: radius,
                  border: showRing
                      ? Border.all(color: c.primary, width: KStroke.focus)
                      : null,
                ),
                child: child,
              );
              if (!widget.compact) return face;
              return ConstrainedBox(
                constraints: BoxConstraints(minHeight: ui.metrics.target),
                child: Center(widthFactor: 1, heightFactor: 1, child: face),
              );
            },
            child: ExcludeSemantics(child: widget.child),
          ),
        ),
      ),
    );
  }
}

class _SwitchTrack extends StatelessWidget {
  const _SwitchTrack({
    required this.value,
    required this.enabled,
    this.compact = false,
  });

  final bool value, enabled, compact;

  @override
  Widget build(BuildContext context) {
    final ui = KUi.of(context);
    final c = ui.colors;
    final active = enabled ? c.primary : ui.disabled;
    final inactive = enabled ? c.onSurfaceVariant : ui.disabled;
    final liquid = ui.liquid;
    final compactGeometry = compact || liquid;
    // 桌面字段标题用 36×20 的滑轨，触屏用 38×22。
    final inset = compact && !ui.touch ? KLiquid.switchPad : 0.0;
    final trackHeight = compactGeometry
        ? KLiquid.switchTrackHeight - inset
        : KControlShared.switchTrackHeight;
    final trackWidth = compactGeometry
        ? KLiquid.switchTrackWidth - inset
        : KControlShared.switchTrackWidth;
    final thumb = compactGeometry
        ? KLiquid.switchThumb - inset
        : KControlShared.switchThumb;
    final pad = compactGeometry ? KLiquid.switchPad : KControlShared.switchPad;
    final offFill = liquid
        ? Color.lerp(c.containerHigh, c.onSurface, KStateOpacity.switchIdle)!
        : c.containerHigh;
    final gradient = liquid && enabled && value
        ? LinearGradient(
            begin: Alignment.topCenter,
            end: Alignment.bottomCenter,
            colors: [
              Color.lerp(active, c.onPrimary, KStateOpacity.switchTop)!,
              active,
            ],
          )
        : null;
    return Container(
      width: trackWidth,
      height: trackHeight,
      decoration: ShapeDecoration(
        color: gradient == null ? (value ? active : offFill) : null,
        gradient: gradient,
        shape: StadiumBorder(
          side: liquid
              ? BorderSide.none
              : BorderSide(
                  color: value ? active : inactive,
                  width: KStroke.border,
                ),
        ),
      ),
      padding: EdgeInsets.all(pad),
      child: AnimatedAlign(
        duration: MediaQuery.disableAnimationsOf(context)
            ? Duration.zero
            : KDurations.feedback,
        curve: Curves.ease,
        alignment: value
            ? AlignmentDirectional.centerEnd
            : AlignmentDirectional.centerStart,
        child: DecoratedBox(
          decoration: BoxDecoration(
            color: value || liquid ? c.onPrimary : inactive,
            boxShadow: liquid
                ? [
                    KShadow.switchThumb.resolve(
                      c.onSurface.withValues(
                        alpha: KStateOpacity.switchThumbShadow,
                      ),
                    ),
                  ]
                : null,
            shape: BoxShape.circle,
          ),
          child: SizedBox.square(dimension: thumb),
        ),
      ),
    );
  }
}
