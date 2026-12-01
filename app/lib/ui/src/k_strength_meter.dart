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
    final ui = KUi.of(context);
    final c = ui.colors;
    final level = empty ? '尚未输入' : _labels[score];
    return Semantics(
      container: true,
      liveRegion: true,
      label: '强度预览',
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
                '强度预览',
                style: ui.style(ui.type.caption, color: c.onSurfaceVariant),
              ),
              Text(level, style: ui.style(ui.type.caption)),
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
                        color: !empty && index <= score
                            ? c.primary
                            : c.containerHigh,
                        shape: const StadiumBorder(),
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
