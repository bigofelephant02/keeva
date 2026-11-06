import 'package:flutter/material.dart';

import 'metrics.dart';
import 'tokens.dart';

/// A quiet surface for one group of related fields.
class KEditorFields extends StatelessWidget {
  const KEditorFields({super.key, this.heading, required this.children});

  final String? heading;
  final List<Widget> children;
  static const inset = KSpace.lg;
  static const groupGap = KSpace.lg;

  static InputDecoration decoration(BuildContext context) {
    final d = KDesign.of(context);
    final shape = OutlineInputBorder(
      borderRadius: BorderRadius.circular(KRadius.controlFor(d.profile)),
    );
    return InputDecoration(
      fillColor: d.surface,
      enabledBorder: shape.copyWith(
        borderSide: BorderSide(color: d.highContrast ? d.border : d.separator),
      ),
      focusedBorder: shape.copyWith(
        borderSide: BorderSide(color: d.focus, width: KStroke.focus),
      ),
    );
  }

  @override
  Widget build(BuildContext context) => DecoratedBox(
    decoration: BoxDecoration(
      color: KDesign.of(context).navigation,
      borderRadius: BorderRadius.circular(KRadius.dialog),
    ),
    child: Padding(
      padding: const EdgeInsets.fromLTRB(inset, inset, inset, KSpace.xs),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (heading case final label?) ...[
            Semantics(
              header: true,
              child: Text(label, style: KDesign.of(context).typography.section),
            ),
            const SizedBox(height: KSpace.md),
          ],
          ...children,
        ],
      ),
    ),
  );
}
