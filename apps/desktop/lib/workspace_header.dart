import 'package:flutter/material.dart';
import 'package:keeplune_ui/keeplune_ui.dart';

/// Keep the title and actions together when they fit, then wrap the actions.
class WorkspaceHeader extends StatelessWidget {
  const WorkspaceHeader({
    super.key,
    required this.leading,
    required this.title,
    required this.actions,
    this.selectableTitle = true,
  });

  final Widget leading, actions;
  final String title;
  final bool selectableTitle;

  @override
  Widget build(BuildContext context) {
    final style = KDesign.of(context).typography.title;
    return Wrap(
      alignment: WrapAlignment.spaceBetween,
      crossAxisAlignment: WrapCrossAlignment.center,
      spacing: KSpace.md,
      runSpacing: KSpace.md,
      children: [
        Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            leading,
            const SizedBox(width: KSpace.md),
            Flexible(
              child: selectableTitle
                  ? SelectableText(title, style: style)
                  : Text(title, style: style),
            ),
          ],
        ),
        actions,
      ],
    );
  }
}
