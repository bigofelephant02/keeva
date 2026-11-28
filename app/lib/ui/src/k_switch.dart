import 'package:material_ui/material_ui.dart';

import '../../theme/tokens.g.dart';
import 'k_context.dart';

/// 设置行：标题、说明与开关（docs/dev/ui.md 组件清单 KSwitchRow）。
/// 整行可点切换；onChanged 为 null 时整行不可用。尺寸、颜色来自 token，调用方不能覆盖。
class KSwitchRow extends StatelessWidget {
  const KSwitchRow({
    super.key,
    required this.title,
    required this.value,
    required this.onChanged,
    this.subtitle,
  });

  final String title;
  final String? subtitle;
  final bool value;
  final ValueChanged<bool>? onChanged;

  @override
  Widget build(BuildContext context) {
    final ui = KUi.of(context);
    final c = ui.colors;
    final enabled = onChanged != null;
    final fg = enabled ? c.onSurface : c.onSurfaceVariant;
    return Semantics(
      toggled: value,
      enabled: enabled,
      label: title,
      child: Material(
        color: c.container,
        borderRadius: BorderRadius.circular(KRadius.row),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: enabled ? () => onChanged!(!value) : null,
          hoverColor: c.hover,
          child: ConstrainedBox(
            constraints: BoxConstraints(minHeight: ui.metrics.settingsRow),
            child: Padding(
              padding: ui.settingsRowPadding,
              child: Row(
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text(
                          title,
                          style: ui.style(ui.type.rowTitle, color: fg),
                        ),
                        if (subtitle != null) ...[
                          const SizedBox(height: KSpace.xs),
                          Text(
                            subtitle!,
                            style: ui.style(
                              ui.type.rowSubtitle,
                              color: c.onSurfaceVariant,
                            ),
                          ),
                        ],
                      ],
                    ),
                  ),
                  const SizedBox(width: KSpace.md),
                  ExcludeSemantics(
                    child: ExcludeFocus(
                      child: SizedBox(
                        width: ui.metrics.switchWidth,
                        child: FittedBox(
                          child: Switch(
                            padding: EdgeInsets.zero,
                            value: value,
                            onChanged: onChanged,
                            activeTrackColor: c.primary,
                            activeThumbColor: c.onPrimary,
                            inactiveTrackColor: c.containerHigh,
                            trackOutlineColor: WidgetStateProperty.resolveWith(
                              (s) => s.contains(WidgetState.selected)
                                  ? null
                                  : c.outlineStrong,
                            ),
                          ),
                        ),
                      ),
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
