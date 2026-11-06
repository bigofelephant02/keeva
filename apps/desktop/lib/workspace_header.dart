import 'package:flutter/material.dart';
import 'package:keeplune_ui/keeplune_ui.dart';

/// Keep the title and actions together when they fit, then wrap the actions.
class WorkspaceHeader extends StatelessWidget {
  const WorkspaceHeader({
    super.key,
    required this.leading,
    required this.title,
    required this.actions,
    this.subtitle,
    this.selectableTitle = true,
  });

  final Widget leading, actions;
  final String title;
  final String? subtitle;
  final bool selectableTitle;

  @override
  Widget build(BuildContext context) {
    final design = KDesign.of(context);
    final style = design.typography.workspaceEntryHeading;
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
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  if (selectableTitle)
                    SelectableText(title, style: style)
                  else
                    Text(title, style: style),
                  if (subtitle case final text?) ...[
                    const SizedBox(height: KSpace.xs),
                    Text(
                      text,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: design.typography.workspaceFieldLabel.copyWith(
                        color: design.secondary,
                      ),
                    ),
                  ],
                ],
              ),
            ),
          ],
        ),
        actions,
      ],
    );
  }
}
