import 'package:material_ui/material_ui.dart';

import '../../theme/tokens.g.dart';
import 'k_context.dart';

/// 仅展示 Rust 返回的强度分值。不接收密码，也不评估密码。
class KStrengthMeter extends StatelessWidget {
  const KStrengthMeter({super.key, required this.empty, required this.score})
    : assert(score >= 0 && score <= 4);

  final bool empty;
  final int score;

  static const _labels = ['很弱', '较弱', '一般', '较强', '强'];

  @override
  Widget build(BuildContext context) {
    if (empty) return const SizedBox.shrink();
    final ui = KUi.of(context);
    final c = ui.colors;
    final level = _labels[score];
    final activeColor = switch (score) {
      0 || 1 => c.error,
      2 => c.orange,
      3 => c.blue,
      _ => c.teal,
    };
    final levelColor = switch (score) {
      0 || 1 => c.error,
      4 => c.teal,
      _ => c.onSurface,
    };
    final trackFill = c.surface.withValues(alpha: KStateOpacity.subtleTop);
    return Semantics(
      container: true,
      liveRegion: true,
      label: '密码强度',
      value: level,
      excludeSemantics: true,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: KControlShared.strengthGap,
        children: [
          Wrap(
            alignment: WrapAlignment.spaceBetween,
            spacing: KSpace.sm,
            children: [
              Text(
                '密码强度',
                style: ui.style(ui.type.caption, color: c.onSurfaceVariant),
              ),
              Text(
                level,
                style: ui
                    .style(ui.type.caption, color: levelColor)
                    .copyWith(fontWeight: KTypeTokens.medium),
              ),
            ],
          ),
          SizedBox(
            height: KControlShared.strengthBarHeight,
            child: Row(
              spacing: KControlShared.strengthGap,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                for (var index = 0; index < _labels.length; index++)
                  Expanded(
                    child: DecoratedBox(
                      decoration: ShapeDecoration(
                        color: index <= score ? activeColor : trackFill,
                        shape: RoundedRectangleBorder(
                          side: index <= score
                              ? BorderSide.none
                              : BorderSide(
                                  color: c.outline,
                                  width: KStroke.border,
                                ),
                          borderRadius: BorderRadius.circular(
                            KRadius.strengthBar,
                          ),
                        ),
                      ),
                    ),
                  ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
