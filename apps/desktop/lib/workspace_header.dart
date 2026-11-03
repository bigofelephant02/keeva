import 'package:flutter/material.dart';
import 'package:keeplune_ui/keeplune_ui.dart';

/// Stable action toolbar above identity; never squeezes actions below the name.
class WorkspaceHeader extends StatelessWidget {
  const WorkspaceHeader({super.key, required this.title, required this.actions});
  final Widget title, actions;
  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      Align(alignment: Alignment.centerRight, child: actions),
      const SizedBox(height: KSpace.xl),
      title,
    ],
  );
}
