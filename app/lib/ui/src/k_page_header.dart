import 'package:material_ui/material_ui.dart';

import '../../theme/theme.dart';
import 'k_context.dart';

/// 统一页头：紧凑宽度支持居中标题与等宽对称动作槽；桌面宽度左对齐标题。
class KPageHeader extends StatelessWidget {
  const KPageHeader({
    super.key,
    required this.title,
    this.titleKey,
    this.titleFocusNode,
    this.compact = false,
    this.leading,
    this.trailing,
  });

  final String title;
  final Key? titleKey;
  final FocusNode? titleFocusNode;
  final bool compact;
  final Widget? leading;
  final Widget? trailing;

  @override
  Widget build(BuildContext context) {
    final ui = KUi.of(context);
    final hasLeft = leading != null;
    final hasRight = trailing != null;
    final heading = Semantics(
      key: titleKey,
      header: true,
      child: Text(
        title,
        textAlign: compact ? TextAlign.center : TextAlign.start,
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: ui.style(KTypeTokens.settingsTitle),
      ),
    );
    return ConstrainedBox(
      constraints: BoxConstraints(minHeight: ui.actionExtent),
      child: Row(
        children: [
          if (leading != null) ...[
            leading!,
            const SizedBox(width: KSpace.sm),
          ] else if (compact && hasRight) ...[
            SizedBox(width: ui.actionExtent),
            const SizedBox(width: KSpace.sm),
          ],
          Expanded(
            child: titleFocusNode != null
                ? Focus(focusNode: titleFocusNode, child: heading)
                : heading,
          ),
          if (trailing != null) ...[
            const SizedBox(width: KSpace.sm),
            trailing!,
          ] else if (compact && hasLeft) ...[
            const SizedBox(width: KSpace.sm),
            SizedBox(width: ui.actionExtent),
          ],
        ],
      ),
    );
  }
}
