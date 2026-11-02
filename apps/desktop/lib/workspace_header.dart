import 'package:flutter/material.dart';
import 'package:keeplune_ui/keeplune_ui.dart';

/// Keep title and actions together; compact detail panes wrap without clipping.
class WorkspaceHeader extends StatelessWidget {
  const WorkspaceHeader({super.key, required this.title, required this.actions});
  final Widget title, actions;
  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, constraints) {
      final roomy = constraints.maxWidth >= 520 &&
          MediaQuery.textScalerOf(context).scale(14) <= 20;
      if (roomy) {
        return Row(children: [
          Expanded(child: title),
          const SizedBox(width: KSpace.lg),
          ConstrainedBox(constraints: const BoxConstraints(maxWidth: 240), child: actions),
        ]);
      }
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          title,
          const SizedBox(height: KSpace.sm),
          Align(alignment: Alignment.centerLeft, child: actions),
        ],
      );
    },
  );
}
