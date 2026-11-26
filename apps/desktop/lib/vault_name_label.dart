import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';
import 'package:keeplune_ui/keeplune_ui.dart';

String vaultFileLabel(String name) {
  final label = name.replaceFirst(RegExp(r'\.kdbx$', caseSensitive: false), '');
  return label.isEmpty ? '密码库' : label;
}

/// Size the entire action from the actual shaped text, then center that box.
class VaultNameLabel extends StatelessWidget {
  const VaultNameLabel(
    this.name, {
    super.key,
    this.enabled = true,
    this.measureContent = false,
  });
  final String name;
  final bool enabled;
  final bool measureContent;
  @override
  Widget build(BuildContext context) {
    final d = KDesign.of(context);
    final color = enabled ? d.secondary : d.disabled;
    final label = name;
    final style = d.typography.control.copyWith(color: color);
    if (!measureContent) {
      return Row(
        mainAxisSize: MainAxisSize.min,
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          Flexible(
            child: Text(
              label,
              maxLines: 1,
              softWrap: false,
              textWidthBasis: TextWidthBasis.longestLine,
              overflow: TextOverflow.ellipsis,
              style: style,
            ),
          ),
          const SizedBox(width: 6),
          Icon(Icons.expand_more, size: 18, color: color),
        ],
      );
    }
    final direction = Directionality.of(context);
    final scaler = MediaQuery.textScalerOf(context);
    final painter = TextPainter(
      text: TextSpan(text: label, style: style),
      textDirection: direction,
      textScaler: scaler,
      maxLines: 1,
    )..layout();
    final naturalWidth = painter.width.ceilToDouble();
    painter.dispose();
    return LayoutBuilder(
      builder: (context, bounds) {
        const accessoryWidth = 24.0;
        final limit = bounds.hasBoundedWidth
            ? bounds.maxWidth
            : naturalWidth + accessoryWidth;
        final width = math.min(naturalWidth + accessoryWidth, limit);
        return Align(
          alignment: Alignment.center,
          widthFactor: 1,
          heightFactor: 1,
          child: SizedBox(
            width: width,
            child: Row(
              mainAxisSize: MainAxisSize.max,
              children: [
                Expanded(
                  child: Text(
                    label,
                    maxLines: 1,
                    softWrap: false,
                    overflow: TextOverflow.ellipsis,
                    style: style,
                    textScaler: scaler,
                  ),
                ),
                const SizedBox(width: 6),
                Icon(Icons.expand_more, size: 18, color: color),
              ],
            ),
          ),
        );
      },
    );
  }
}
