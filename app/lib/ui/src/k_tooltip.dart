import 'package:material_ui/material_ui.dart';

import '../../theme/theme.dart';
import 'k_context.dart';

/// 悬停提示：反色底、说明字号，等待时间来自 token。
class KTooltip extends StatelessWidget {
  const KTooltip({
    super.key,
    required this.message,
    required this.child,
    this.excludeFromSemantics = false,
  });

  final String message;
  final Widget child;
  final bool excludeFromSemantics;

  @override
  Widget build(BuildContext context) {
    final ui = KUi.of(context);
    return Tooltip(
      message: message,
      waitDuration: KDurations.tooltip,
      excludeFromSemantics: excludeFromSemantics,
      textStyle: ui.style(ui.type.caption, color: ui.colors.onInverse),
      padding: const EdgeInsets.symmetric(
        horizontal: KSpace.sm,
        vertical: KSpace.xs,
      ),
      decoration: BoxDecoration(
        color: ui.colors.inverse,
        borderRadius: BorderRadius.circular(KRadius.tooltip),
      ),
      child: child,
    );
  }
}
