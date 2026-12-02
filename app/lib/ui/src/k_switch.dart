import 'package:material_ui/material_ui.dart';

import '../../theme/tokens.g.dart';
import 'k_context.dart';
import 'k_focus.dart';

/// 设置开关。整行提供唯一的命中区、键盘焦点和读屏操作。
class KSwitchRow extends StatefulWidget {
  const KSwitchRow({
    super.key,
    required this.title,
    required this.value,
    required this.onChanged,
    this.subtitle,
    this.fill,
    this.padding,
  });

  final String title;
  final String? subtitle;
  final Color? fill;
  final EdgeInsetsGeometry? padding;
  final bool value;
  final ValueChanged<bool>? onChanged;

  @override
  State<KSwitchRow> createState() => _KSwitchRowState();
}

class _KSwitchRowState extends State<KSwitchRow> {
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
    final fill = widget.fill ?? c.container;
    final enabled = widget.onChanged != null;
    final fg = enabled ? c.onSurface : ui.disabled;
    final radius = BorderRadius.circular(KRadius.row);
    final showRing =
        KFocusVisibility.keyboardOf(context) && _focused && enabled;
    return Semantics(
      toggled: widget.value,
      enabled: enabled,
      label: widget.title,
      hint: widget.subtitle,
      child: DecoratedBox(
        position: DecorationPosition.foreground,
        decoration: BoxDecoration(
          borderRadius: radius,
          border: showRing
              ? Border.all(color: c.primary, width: KStroke.focus)
              : null,
        ),
        child: Material(
          color: fill,
          borderRadius: radius,
          clipBehavior: Clip.antiAlias,
          child: InkWell(
            onTap: enabled ? () => widget.onChanged!(!widget.value) : null,
            onFocusChange: (focused) => setState(() => _focused = focused),
            statesController: _states,
            splashFactory: NoSplash.splashFactory,
            overlayColor: const WidgetStatePropertyAll(Colors.transparent),
            child: ValueListenableBuilder(
              valueListenable: _states,
              builder: (_, states, child) => ColoredBox(
                color: ui.overlay(
                  fill,
                  c.onSurface,
                  hovered: enabled && states.contains(WidgetState.hovered),
                  pressed: enabled && states.contains(WidgetState.pressed),
                ),
                child: child,
              ),
              child: ExcludeSemantics(
                child: ConstrainedBox(
                  constraints: BoxConstraints(
                    minHeight: ui.metrics.settingsRow,
                  ),
                  child: Padding(
                    padding: widget.padding ?? ui.settingsRowPadding,
                    child: Row(
                      spacing: KSpace.md,
                      children: [
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Text(
                                widget.title,
                                style: ui.style(ui.type.rowTitle, color: fg),
                              ),
                              if (widget.subtitle != null) ...[
                                const SizedBox(height: KSpace.xs),
                                Text(
                                  widget.subtitle!,
                                  style: ui.style(
                                    ui.type.rowSubtitle,
                                    color: enabled
                                        ? c.onSurfaceVariant
                                        : ui.disabled,
                                  ),
                                ),
                              ],
                            ],
                          ),
                        ),
                        _SwitchTrack(value: widget.value, enabled: enabled),
                      ],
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

class _SwitchTrack extends StatelessWidget {
  const _SwitchTrack({required this.value, required this.enabled});

  final bool value, enabled;

  @override
  Widget build(BuildContext context) {
    final ui = KUi.of(context);
    final c = ui.colors;
    final active = enabled ? c.primary : ui.disabled;
    final inactive = enabled ? c.onSurfaceVariant : ui.disabled;
    return Container(
      width: KControlShared.switchTrackWidth,
      height: KControlShared.switchTrackHeight,
      decoration: ShapeDecoration(
        color: value ? active : c.containerHigh,
        shape: StadiumBorder(
          side: BorderSide(
            color: value ? active : inactive,
            width: KStroke.border,
          ),
        ),
      ),
      padding: const EdgeInsets.all(KControlShared.switchPad),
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
            color: value ? c.onPrimary : inactive,
            shape: BoxShape.circle,
          ),
          child: const SizedBox.square(dimension: KControlShared.switchThumb),
        ),
      ),
    );
  }
}
